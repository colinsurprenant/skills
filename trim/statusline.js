#!/usr/bin/env node
// Claude Code Statusline
// Originally based on GSD's gsd-statusline.js (v1.26.0), kept after GSD removal.
// Shows: shell prefix (venv, user@host, git branch, cwd) | model + context tokens | current task | context usage bar

const fs = require('fs');
const path = require('path');
const os = require('os');
const { readUserSettings, compactPoint, nudgeTokens } = require('./compact-point.js');

// Keep the account's usage where `away-mode.sh status` reads it: one line per
// rate-limit window, tab-separated: name, percent used, reset time, time read
// (both in epoch seconds). Only for a machine that uses away mode, which is
// one that has its folder.
//
// Every session writes the one file and the last to write wins, so a session
// writes only after a response of its own. A redraw can come at any time, with
// the numbers of a response that is long past. What tells them apart is the
// time spent on the API: it rises with a response and not with a redraw, and
// the session's bridge file holds what it was. Without that file one redraw
// can pass for a response, until the next response of any session.
function keepUsage(limits) {
  const dir = path.join(os.homedir(), '.away-mode');
  if (!limits || !fs.existsSync(dir)) return;
  const lines = [];
  for (const name of ['five_hour', 'seven_day']) {
    // Either window can be absent.
    const { used_percentage: used, resets_at: resets } = limits[name] || {};
    if (!Number.isFinite(used) || !Number.isFinite(resets)) continue;
    lines.push([name, Math.round(used * 10) / 10, Math.round(resets), Math.floor(Date.now() / 1000)].join('\t') + '\n');
  }
  if (!lines.length) return;
  // By rename, so that a reader never sees half a file.
  const part = path.join(dir, `usage.${process.pid}`);
  try {
    fs.writeFileSync(part, lines.join(''), { mode: 0o600 });
    fs.renameSync(part, path.join(dir, 'usage'));
  } finally {
    fs.rmSync(part, { force: true });
  }
}

// Read JSON from stdin
let input = '';
// Timeout guard: if stdin doesn't close within 3s (e.g. pipe issues on
// Windows/Git Bash), exit silently instead of hanging. See #775.
const stdinTimeout = setTimeout(() => process.exit(0), 3000);
process.stdin.setEncoding('utf8');
process.stdin.on('data', chunk => input += chunk);
process.stdin.on('end', () => {
  clearTimeout(stdinTimeout);
  try {
    const data = JSON.parse(input);
    const dir = data.workspace?.current_dir || process.cwd();
    const session = data.session_id || '';
    const remaining = data.context_window?.remaining_percentage;

    const fmtK = (n) => {
      if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1).replace(/\.0$/, '')}M`;
      if (n >= 1_000) return `${Math.round(n / 1_000)}k`;
      return String(n);
    };
    const u = data.context_window?.current_usage;
    const usedTokens = u
      ? (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.cache_read_input_tokens || 0)
      : 0;
    const windowSize = data.context_window?.context_window_size;
    // What the display measures against. With auto-compaction on and its
    // window known, that is the point where compaction fires; otherwise the
    // model's full window. The input names neither, so compact-point.js works
    // the window out from this process's environment, which is the session's,
    // and the user settings file, and checks it against the input's own
    // percentage. When the two disagree it goes by the percentage, which is
    // good to a few percent only, and the size is shown with a "~".
    const settings = readUserSettings();
    const reading = {
      tokens: data.context_window?.total_input_tokens,
      used: data.context_window?.used_percentage,
      version: data.version,
    };
    const cp = compactPoint({ settings, modelId: data.model?.id, contextWindow: windowSize, reading });
    const limit = cp.point || windowSize;
    const about = cp.point && cp.approximate ? '~' : '';
    let model = data.model?.display_name || 'Claude';
    if (usedTokens > 0 && limit) {
      const ctxStr = `(${fmtK(usedTokens)} / ${about}${fmtK(limit)} context)`;
      model = /\([^)]*context\)/.test(model)
        ? model.replace(/\([^)]*context\)/, ctxStr)
        : `${model} ${ctxStr}`;
    }
    if (data.effort?.level) model += ` ${data.effort.level}`;
    let ctx = '';
    if (remaining != null) {
      const win = limit || 200_000;
      // The bar and its colour are both worked out from one token count, so
      // they always describe the same quantity. When token counts are absent
      // all there is to go on is the harness percentage, and keying the colour
      // on usedTokens alone would render a nearly full bar green. That
      // percentage is measured against the auto-compact window when
      // auto-compaction is on (Claude Code 2.1.336 and later) and against the
      // full window otherwise, so it is turned back into tokens on that base.
      // Two cases stay approximate: an older Claude Code, and auto-compaction
      // on with no window known, where the base is a window Claude Code picked
      // and the full window stands in for it.
      const pctBase = cp.point ? cp.window : win;
      const effTokens = limit && usedTokens > 0
        ? usedTokens
        : Math.round((pctBase * Math.max(0, Math.min(100, 100 - remaining))) / 100);
      const used = Math.max(0, Math.min(100, Math.round((100 * effTokens) / win)));

      // Write context metrics to a bridge file other hooks/tools can read.
      if (session) {
        try {
          const bridgePath = path.join(os.tmpdir(), `claude-ctx-${session}.json`);
          const apiMs = data.cost?.total_api_duration_ms;
          let apiMsBefore;
          try { apiMsBefore = JSON.parse(fs.readFileSync(bridgePath, 'utf8')).api_ms; } catch (e) { /* the first time */ }
          const bridgeData = JSON.stringify({
            session_id: session,
            remaining_percentage: remaining,
            used_pct: used,
            used_tokens: usedTokens,
            window_size: windowSize,
            raw_used_pct: windowSize ? +(100 * usedTokens / windowSize).toFixed(2) : null,
            auto_compact: cp.enabled,
            auto_compact_window: cp.window,
            compact_point: cp.point,
            compact_point_approximate: cp.approximate,
            pct_override: cp.pct,
            context_window_full: data.context_window,
            api_ms: apiMs,
            timestamp: Math.floor(Date.now() / 1000)
          });
          fs.writeFileSync(bridgePath, bridgeData);
          // Only once the bridge file is written: without it every redraw from
          // here on would pass for a response. And before the log below, which
          // can fail for reasons of its own.
          if (apiMs !== apiMsBefore) keepUsage(data.rate_limits);

          // Append-only debug log: one line per statusline tick when used_percentage changes.
          // Used to compare where compaction actually fires with the point worked out above.
          const logPath = path.join(os.tmpdir(), `claude-ctx-${session}.log`);
          const usedPct = data.context_window?.used_percentage;
          const lastLine = fs.existsSync(logPath) ? (fs.readFileSync(logPath, 'utf8').trim().split('\n').pop() || '') : '';
          const lastUsedPct = lastLine ? Number((lastLine.match(/used_pct=(\d+)/) || [])[1]) : null;
          if (usedPct != null && usedPct !== lastUsedPct) {
            const line = `${new Date().toISOString()} used_pct=${usedPct} remaining=${remaining} used_tokens=${usedTokens} window=${windowSize} compact_point=${cp.point} approximate=${cp.approximate} override=${cp.pct}\n`;
            fs.appendFileSync(logPath, line);
          }
        } catch (e) {
          // Silent fail -- bridge and usage are best-effort, don't break statusline
        }
      }

      // Build progress bar (10 segments)
      const filled = Math.floor(used / 10);
      const bar = '█'.repeat(filled) + '░'.repeat(10 - filled);

      // Color on absolute tokens (100k/200k/300k): they express cost, which is
      // the same wherever the limit sits. Each is capped so no threshold sits
      // past 70%/80%/90% of a smaller limit — on a 200k limit that lands at
      // 100k/160k/180k — because a small one has to warn on proximity, not on
      // load. The blinking skull is its own last band, not put on the 300k red,
      // where it would cover most of a large window and read as ambient.
      // - Limit is a compaction point: the skull means "handoff due, compaction
      //   is next". It sits at the handoff nudge (DIRECTOR_HANDOFF_NUDGE_TOKENS),
      //   or at 80% of the point when no nudge is set, and in both cases never
      //   below the red threshold and never above 95% of the point.
      // - Limit is the full window: the skull sits at 500k, or at 95% of a
      //   smaller window. With auto-compaction off that wall is terminal. With
      //   it on and no window known (none configured, and no usable reading
      //   yet), Claude Code compacts at a point this script does not know,
      //   somewhere under the wall.
      const warnAt = Math.min(100_000, 0.70 * win);
      const critAt = Math.min(200_000, 0.80 * win);
      const redAt = Math.min(300_000, 0.90 * win);
      const nudge = nudgeTokens(process.env);
      const skullAt = cp.point
        ? Math.max(redAt, Math.min(nudge || 0.80 * win, 0.95 * win))
        : Math.min(500_000, 0.95 * win);
      if (effTokens < warnAt) {
        ctx = ` \x1b[32m${bar} ${used}%\x1b[0m`;
      } else if (effTokens < critAt) {
        ctx = ` \x1b[33m${bar} ${used}%\x1b[0m`;
      } else if (effTokens < redAt) {
        ctx = ` \x1b[38;5;208m${bar} ${used}%\x1b[0m`;
      } else if (effTokens < skullAt) {
        ctx = ` \x1b[1;31m${bar} ${used}%\x1b[0m`;
      } else {
        ctx = ` \x1b[5;31m💀 ${bar} ${used}%\x1b[0m`;
      }
    }

    // Current task from todos
    let task = '';
    const homeDir = os.homedir();
    // Respect CLAUDE_CONFIG_DIR for custom config directory setups (#870)
    const claudeDir = process.env.CLAUDE_CONFIG_DIR || path.join(homeDir, '.claude');
    const todosDir = path.join(claudeDir, 'todos');
    if (session && fs.existsSync(todosDir)) {
      try {
        const files = fs.readdirSync(todosDir)
          .filter(f => f.startsWith(session) && f.includes('-agent-') && f.endsWith('.json'))
          .map(f => ({ name: f, mtime: fs.statSync(path.join(todosDir, f)).mtime }))
          .sort((a, b) => b.mtime - a.mtime);

        if (files.length > 0) {
          try {
            const todos = JSON.parse(fs.readFileSync(path.join(todosDir, files[0].name), 'utf8'));
            const inProgress = todos.find(t => t.status === 'in_progress');
            if (inProgress) task = inProgress.activeForm || '';
          } catch (e) {}
        }
      } catch (e) {
        // Silently fail on file system errors - don't break statusline
      }
    }

    // PS1-style shell prefix: venv, user@host, git branch (color-coded), cwd
    const { spawnSync } = require('child_process');

    // Helper: run a command safely with an argument array (no shell injection)
    function run(cmd, args) {
      try {
        const r = spawnSync(cmd, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
        return (r.status === 0 && r.stdout) ? r.stdout.trim() : '';
      } catch (e) { return ''; }
    }

    let shellPrefix = '';
    try {
      // Virtual env
      const venv = process.env.VIRTUAL_ENV ? `\x1b[32m(${path.basename(process.env.VIRTUAL_ENV)}) \x1b[0m` : '';

      // user@host
      const user = run('whoami', []);
      const host = run('hostname', ['-s']);
      const userHost = `\x1b[2;37m${user}@${host}\x1b[0m`;

      // Git branch with dirty/staged state detection (read-only ops, no lock needed)
      let gitPart = '';
      const branch = run('git', ['-C', dir, 'symbolic-ref', '--short', 'HEAD'])
                  || run('git', ['-C', dir, 'rev-parse', '--short', 'HEAD']);
      if (branch) {
        const statusOut = run('git', ['-C', dir, 'status', '--porcelain']);
        const hasDirty = /^\s*[MADRCU?][MADRCU? ]/m.test(statusOut);  // unstaged / untracked
        const hasStaged = /^[MADRCU]/m.test(statusOut);                 // staged changes
        let branchColor;
        if (hasDirty) {
          branchColor = '\x1b[33m';   // yellow  — dirty  (mirrors \* in __git_ps1)
        } else if (hasStaged) {
          branchColor = '\x1b[35m';   // magenta — staged (mirrors \+ in __git_ps1)
        } else {
          branchColor = '\x1b[36m';   // cyan    — clean
        }
        gitPart = ` ${branchColor}(${branch})\x1b[0m`;
      }

      // Working directory (full path, ~ for home)
      const cwdDisplay = dir.startsWith(os.homedir()) ? '~' + dir.slice(os.homedir().length) : dir;

      shellPrefix = `${venv}${userHost}${gitPart} \x1b[2;37m${cwdDisplay}\x1b[0m \x1b[32m│\x1b[0m `;
    } catch (e) {
      // Silent fail — shell prefix is best-effort
    }

    // Output
    if (task) {
      process.stdout.write(`${shellPrefix}\x1b[2m${model}\x1b[0m │ \x1b[1m${task}\x1b[0m${ctx}`);
    } else {
      process.stdout.write(`${shellPrefix}\x1b[2m${model}\x1b[0m${ctx}`);
    }
  } catch (e) {
    // Silent fail - don't break statusline on parse errors
  }
});
