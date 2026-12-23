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
function keepUsage(limits) {
  const dir = path.join(os.homedir(), '.away-mode');
  if (!limits || !fs.existsSync(dir)) return;
  const file = path.join(dir, 'usage');
  const kept = new Map();
  try {
    for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
      const [name, used, resets, read] = line.split('\t');
      if (read && [used, resets, read].every(n => /^\d+$/.test(n))) {
        kept.set(name, [Number(used), Number(resets), Number(read)]);
      }
    }
  } catch (e) {
    // No reading yet.
  }
  const now = Math.floor(Date.now() / 1000);
  let changed = false;
  for (const name of ['five_hour', 'seven_day']) {
    // Either window can be absent.
    const used = Math.round(limits[name]?.used_percentage ?? NaN);
    const resets = Math.round(limits[name]?.resets_at ?? NaN);
    if (!(used >= 0 && resets > 0)) continue;
    // Every session writes here, and an idle one redraws with the numbers of
    // its own last response. Usage only rises until the window resets, so the
    // older of two readings is the one with the earlier reset, or the lower.
    // Not so after another login or a reset ahead of time: a reading that
    // nothing has confirmed for an hour gives way to any.
    const had = kept.get(name);
    const older = had && (resets < had[1] || (resets === had[1] && used < had[0]));
    if (older && now - had[2] < 3600) continue;
    kept.set(name, [used, resets, now]);
    changed = true;
  }
  if (!changed) return;
  // By rename, so that a reader never sees half a file.
  const part = `${file}.${process.pid}`;
  fs.writeFileSync(part, [...kept].map(([name, v]) => [name, ...v].join('\t') + '\n').join(''), { mode: 0o600 });
  fs.renameSync(part, file);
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
    try { keepUsage(data.rate_limits); } catch (e) { /* best-effort, as the bridge file below */ }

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
    // What the display measures against. With auto-compaction on and a window
    // configured, that is the point where compaction fires; otherwise the
    // model's full window. The input carries no such point, so compact-point.js
    // works it out from this process's environment, which is the session's,
    // and the user settings file.
    const settings = readUserSettings();
    const cp = compactPoint({ settings, modelId: data.model?.id, contextWindow: windowSize });
    const limit = cp.point || windowSize;
    let model = data.model?.display_name || 'Claude';
    if (usedTokens > 0 && limit) {
      const ctxStr = `(${fmtK(usedTokens)} / ${fmtK(limit)} context)`;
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
      // on with no window configured, where the base is a window Claude Code
      // picked and the full window stands in for it.
      const pctBase = cp.point ? cp.window : win;
      const effTokens = limit && usedTokens > 0
        ? usedTokens
        : Math.round((pctBase * Math.max(0, Math.min(100, 100 - remaining))) / 100);
      const used = Math.max(0, Math.min(100, Math.round((100 * effTokens) / win)));

      // Write context metrics to a bridge file other hooks/tools can read.
      if (session) {
        try {
          const bridgePath = path.join(os.tmpdir(), `claude-ctx-${session}.json`);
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
            pct_override: cp.pct,
            context_window_full: data.context_window,
            timestamp: Math.floor(Date.now() / 1000)
          });
          fs.writeFileSync(bridgePath, bridgeData);

          // Append-only debug log: one line per statusline tick when used_percentage changes.
          // Used to compare where compaction actually fires with the point worked out above.
          const logPath = path.join(os.tmpdir(), `claude-ctx-${session}.log`);
          const usedPct = data.context_window?.used_percentage;
          const lastLine = fs.existsSync(logPath) ? (fs.readFileSync(logPath, 'utf8').trim().split('\n').pop() || '') : '';
          const lastUsedPct = lastLine ? Number((lastLine.match(/used_pct=(\d+)/) || [])[1]) : null;
          if (usedPct != null && usedPct !== lastUsedPct) {
            const line = `${new Date().toISOString()} used_pct=${usedPct} remaining=${remaining} used_tokens=${usedTokens} window=${windowSize} compact_point=${cp.point} override=${cp.pct}\n`;
            fs.appendFileSync(logPath, line);
          }
        } catch (e) {
          // Silent fail -- bridge is best-effort, don't break statusline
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
      //   it on and no window configured, Claude Code compacts at a point this
      //   script does not know, somewhere under the wall.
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
