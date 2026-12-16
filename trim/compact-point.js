#!/usr/bin/env node
// Where auto-compaction fires, worked out from the documented settings.
// statusline.js and bin/doctor both go through this file, so the two work the
// point out the same way. They can still report different points: the status
// line knows the session's model and its context size, and doctor does not.
//
// Only the user settings file is read (~/.claude/settings.json, or
// CLAUDE_CONFIG_DIR). Project and managed scopes, the --autocompact flag and
// a window saved by /autocompact elsewhere are not: a scope that outranks the
// user file can move the real point without this file knowing.

const fs = require('fs');
const path = require('path');
const os = require('os');

// The docs give no rule for where compaction fires inside the auto-compact
// window, only two examples: a 400K window compacts "at about 367K tokens"
// and a 1M window "at about 967K" (model-config, read 2026-12-16). Both sit
// about 33K under the window, so that is the estimate used here.
const HEADROOM_TOKENS = 33_000;

function settingsPath() {
  const dir = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
  return path.join(dir, 'settings.json');
}

function readUserSettings() {
  try {
    const s = JSON.parse(fs.readFileSync(settingsPath(), 'utf8'));
    return s && typeof s === 'object' ? s : {};
  } catch (e) {
    return {};
  }
}

// A token count: a number, or a string such as "750000", "750k" or "1M".
function tokens(v) {
  if (typeof v === 'number') return Number.isFinite(v) && v > 0 ? Math.round(v) : null;
  if (typeof v !== 'string') return null;
  const m = v.trim().match(/^(\d+(?:\.\d+)?)\s*([kKmM]?)$/);
  if (!m) return null;
  const mult = { '': 1, k: 1_000, m: 1_000_000 }[m[2].toLowerCase()];
  const n = Math.round(Number(m[1]) * mult);
  return n > 0 ? n : null;
}

// A variable from the process environment, else from the settings env block.
function envVar(name, settings, env) {
  const v = env[name];
  if (v != null && v !== '') return v;
  const s = settings.env && settings.env[name];
  return s != null && s !== '' ? String(s) : null;
}

function autoCompactOn(settings, env) {
  if (settings.autoCompactEnabled === false) return false;
  const off = envVar('DISABLE_AUTO_COMPACT', settings, env);
  return !(off && off !== '0' && off.toLowerCase() !== 'false');
}

// CLAUDE_AUTOCOMPACT_PCT_OVERRIDE: the percentage (1-100) of the auto-compact
// window at which compaction fires. Null when unset or out of range.
function pctOverride(settings, env) {
  const raw = envVar('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE', settings, env);
  if (raw == null) return null;
  const n = Number(raw);
  return Number.isFinite(n) && n >= 1 && n <= 100 ? n : null;
}

// Tokens at which compaction fires for a window: the default threshold, or
// the override's percentage of the window when that comes first. A higher
// override stops at the default threshold. Null for a window too small to
// leave a point above zero; the documented minimum window is 100000.
function pointFor(window, pct) {
  const base = window - HEADROOM_TOKENS;
  const point = pct == null ? base : Math.min(base, Math.round((window * pct) / 100));
  return point > 0 ? point : null;
}

// True when the user file registers pre-compact.sh under hooks.PreCompact.
function preCompactHookConfigured(settings) {
  const groups = settings.hooks && Array.isArray(settings.hooks.PreCompact) ? settings.hooks.PreCompact : [];
  return groups.some((g) => g && Array.isArray(g.hooks)
    && g.hooks.some((h) => h && typeof h.command === 'string' && h.command.includes('pre-compact.sh')));
}

// The configured window for one model: the env variable beats a per-model
// modelSettings line, which beats the top-level key in the same file.
function windowFor(modelId, settings, env) {
  const fromEnv = tokens(envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', settings, env));
  if (fromEnv) return { window: fromEnv, source: 'CLAUDE_CODE_AUTO_COMPACT_WINDOW' };
  const ms = settings.modelSettings || {};
  const id = modelId || '';
  // The status line can name a model with a suffix such as "[1m]".
  for (const key of [id, id.replace(/\[[^\]]*\]$/, '')]) {
    const w = key && ms[key] ? tokens(ms[key].autoCompactWindow) : null;
    if (w) return { window: w, source: `modelSettings.${key}` };
  }
  const top = tokens(settings.autoCompactWindow);
  return top ? { window: top, source: 'autoCompactWindow' } : { window: null, source: null };
}

// The point for one session. `point` is null when auto-compaction is disabled
// or no window is configured: the caller then measures against the full window.
// With no window configured Claude Code picks one itself, which this file does
// not know. A configured window larger than the model's context is taken to
// be bounded by it.
function compactPoint({ settings = readUserSettings(), env = process.env, modelId, contextWindow } = {}) {
  const enabled = autoCompactOn(settings, env);
  const pct = pctOverride(settings, env);
  let { window, source } = windowFor(modelId, settings, env);
  if (window && contextWindow) window = Math.min(window, contextWindow);
  const point = enabled && window ? pointFor(window, pct) : null;
  return { enabled, window, source, pct, point };
}

module.exports = { HEADROOM_TOKENS, settingsPath, readUserSettings, tokens, envVar, pctOverride, pointFor, compactPoint };

// `node compact-point.js --doctor` prints the facts bin/doctor reports, one
// `key<TAB>value` per line. With no session to ask, it reports the lowest
// point among the windows the user file configures, not bounded by any
// model's context: a session on a model smaller than its window compacts
// earlier than this says.
if (require.main === module && process.argv[2] === '--doctor') {
  const settings = readUserSettings();
  const env = process.env;
  const pct = pctOverride(settings, env);
  const fromEnv = tokens(envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', settings, env));
  const windows = [];
  if (fromEnv) {
    windows.push({ window: fromEnv, source: 'CLAUDE_CODE_AUTO_COMPACT_WINDOW' });
  } else {
    for (const [id, m] of Object.entries(settings.modelSettings || {})) {
      const w = m ? tokens(m.autoCompactWindow) : null;
      if (w) windows.push({ window: w, source: `modelSettings.${id}` });
    }
    const top = tokens(settings.autoCompactWindow);
    if (top) windows.push({ window: top, source: 'autoCompactWindow' });
  }
  const lowest = windows
    .map((w) => ({ ...w, point: pointFor(w.window, pct) }))
    .filter((w) => w.point != null)
    .sort((a, b) => a.point - b.point)[0];
  const pctRaw = envVar('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE', settings, env);
  const pctInEnv = env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE != null && env.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE !== '';
  const out = {
    settings: settingsPath(),
    enabled: autoCompactOn(settings, env) ? 1 : 0,
    precompact_hook: preCompactHookConfigured(settings) ? 1 : 0,
    pct_raw: pctRaw == null ? '' : pctRaw.replace(/[\t\n\r]/g, ' '),
    pct: pct == null ? '' : pct,
    pct_where: pctRaw == null ? '' : pctInEnv ? 'env' : 'settings',
    window: lowest ? lowest.window : '',
    source: lowest ? lowest.source : '',
    point: lowest ? lowest.point : '',
    nudge: tokens(envVar('DIRECTOR_HANDOFF_NUDGE_TOKENS', settings, env)) || '',
  };
  for (const [k, v] of Object.entries(out)) process.stdout.write(`${k}\t${v}\n`);
}
