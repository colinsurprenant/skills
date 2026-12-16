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
// The documented minimum for an auto-compact window (settings-reference).
const MIN_WINDOW_TOKENS = 100_000;

function settingsPath() {
  const dir = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
  return path.join(dir, 'settings.json');
}

// The user settings file and how the read went: 'ok', 'missing', or
// 'unreadable' (there, but not a JSON object). The status line carries on with
// defaults either way; doctor reports the difference.
function loadUserSettings() {
  let text;
  try {
    text = fs.readFileSync(settingsPath(), 'utf8');
  } catch (e) {
    return { settings: {}, state: e && e.code === 'ENOENT' ? 'missing' : 'unreadable' };
  }
  try {
    const s = JSON.parse(text);
    if (s && typeof s === 'object' && !Array.isArray(s)) return { settings: s, state: 'ok' };
  } catch (e) {
    // falls through
  }
  return { settings: {}, state: 'unreadable' };
}

function readUserSettings() {
  return loadUserSettings().settings;
}

// An auto-compact window from a settings key: a whole number of tokens at or
// above the documented minimum. The docs do not say what Claude Code does
// with any other value, so the window is then not known, and doctor flags it.
function windowTokens(v) {
  return Number.isSafeInteger(v) && v >= MIN_WINDOW_TOKENS ? v : null;
}

// The window from CLAUDE_CODE_AUTO_COMPACT_WINDOW: a count such as "750000",
// "750k" or "1M". Claude Code reads a count under the minimum as the minimum,
// and ignores a value that is not a usable size (model-config, "Values and
// warnings"): null then, and the settings apply.
function envWindowTokens(settings, env) {
  const raw = envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', settings, env);
  const m = raw == null ? null : raw.trim().match(/^(\d+(?:\.\d+)?)\s*([kKmM]?)$/);
  if (!m) return null;
  const n = Math.round(Number(m[1]) * { '': 1, k: 1_000, m: 1_000_000 }[m[2].toLowerCase()]);
  return Number.isSafeInteger(n) ? Math.max(n, MIN_WINDOW_TOKENS) : null;
}

// A variable from the process environment, else from the settings env block.
function envVar(name, settings, env) {
  const v = env[name];
  if (v != null && v !== '') return v;
  const s = settings.env && settings.env[name];
  return s != null && s !== '' ? String(s) : null;
}

// The handoff nudge, read the way Director reads it: a whole number of
// tokens, digits only. Director ignores any other value, so "600k" is no nudge.
function nudgeTokens(settings, env) {
  const raw = envVar('DIRECTOR_HANDOFF_NUDGE_TOKENS', settings, env);
  if (raw == null || !/^\d+$/.test(raw.trim())) return null;
  const n = Number(raw.trim());
  return Number.isSafeInteger(n) && n > 0 ? n : null;
}

// A switch variable is on for 1, true, yes or on, in any casing (env-vars).
function switchedOn(name, settings, env) {
  return /^(1|true|yes|on)$/i.test((envVar(name, settings, env) || '').trim());
}

// DISABLE_AUTO_COMPACT turns auto-compaction off, DISABLE_COMPACT all
// compaction, and neither setting can turn back on what the other turned off.
function autoCompactOn(settings, env) {
  if (settings.autoCompactEnabled === false) return false;
  return !switchedOn('DISABLE_AUTO_COMPACT', settings, env) && !switchedOn('DISABLE_COMPACT', settings, env);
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
// override stops at the default threshold.
function pointFor(window, pct) {
  const base = window - HEADROOM_TOKENS;
  const point = pct == null ? base : Math.min(base, Math.round((window * pct) / 100));
  return point > 0 ? point : null;
}

// True when the user file has a hooks.PreCompact command that ends in the
// hook's file name. It reads the command as text, not as shell: enough to
// tell a registered hook from none, or from one under another event.
function preCompactHookConfigured(settings) {
  const groups = settings.hooks && Array.isArray(settings.hooks.PreCompact) ? settings.hooks.PreCompact : [];
  return groups.some((g) => g && Array.isArray(g.hooks) && g.hooks.some((h) => h
    && (h.type == null || h.type === 'command')
    && typeof h.command === 'string'
    && /(^|[/\s])pre-compact\.sh$/.test(h.command.replace(/["']/g, '').trim())));
}

// The modelSettings keys a session's model id can match, the exact id first.
// Claude Code keys each entry by the model's canonical name and matches its
// date-suffixed, "[1m]" and recognized provider-specific ids to it
// (settings-reference). This strips the forms the docs show: a "[1m]"
// suffix, a provider prefix such as "anthropic/" or "us.anthropic.", a
// "-v1:0" version and a "-20250929" or "@20250929" date. An alias, or a
// provider form unlike those, is not resolved.
function modelKeys(id) {
  const bare = id.replace(/\[[^\]]*\]$/, '');
  const canonical = bare
    .replace(/^.*[/.](?=claude-)/, '')
    .replace(/-v\d+(:\d+)?$/, '')
    .replace(/[-@]\d{8}$/, '');
  return [...new Set([id, bare, canonical])].filter(Boolean);
}

// The configured window for one model: the env variable beats a per-model
// modelSettings line, which beats the top-level key in the same file. A
// per-model "auto" also beats the top-level key: it hands the choice back to
// Claude Code, so the window is then not known here. Nor is it known when the
// key that applies holds anything but a usable size: the lookup stops there
// and does not guess that Claude Code falls back to the next key.
function windowFor(modelId, settings, env) {
  const fromEnv = envWindowTokens(settings, env);
  if (fromEnv) return { window: fromEnv, source: 'CLAUDE_CODE_AUTO_COMPACT_WINDOW' };
  const ms = settings.modelSettings || {};
  const id = modelId || '';
  for (const key of modelKeys(id)) {
    const raw = ms[key] ? ms[key].autoCompactWindow : null;
    if (raw != null) return { window: windowTokens(raw), source: `modelSettings.${key}` };
  }
  const top = windowTokens(settings.autoCompactWindow);
  return top ? { window: top, source: 'autoCompactWindow' } : { window: null, source: null };
}

// The point for one session. `point` is null when auto-compaction is disabled
// or no window size applies (none configured, a per-model "auto", or a value
// that is not a usable size): the caller then measures against the full
// window. Claude Code then picks a window itself, which this file does not
// know. Claude Code caps a configured window at the model's context window
// (model-config), and so does this.
function compactPoint({ settings = readUserSettings(), env = process.env, modelId, contextWindow } = {}) {
  const enabled = autoCompactOn(settings, env);
  const pct = pctOverride(settings, env);
  let { window, source } = windowFor(modelId, settings, env);
  if (window && contextWindow) window = Math.min(window, contextWindow);
  const point = enabled && window ? pointFor(window, pct) : null;
  return { enabled, window, source, pct, point };
}

module.exports = { HEADROOM_TOKENS, MIN_WINDOW_TOKENS, settingsPath, readUserSettings, nudgeTokens, pctOverride, pointFor, compactPoint };

// `node compact-point.js --doctor` prints the facts bin/doctor reports, one
// `key<TAB>value` per line. With no session to ask, it reports the lowest
// point among the windows the user file configures, not bounded by any
// model's context: a session on a model smaller than its window can compact
// earlier than this says.
if (require.main === module && process.argv[2] === '--doctor') {
  const { settings, state } = loadUserSettings();
  // Doctor runs in a shell, not in a session. A session started from that
  // shell gets each settings env entry written over the shell's value
  // (env-vars, Precedence), so the same order applies here. The status line
  // needs none of this: its environment is the session's, already resolved.
  const fromSettings = {};
  for (const [k, v] of Object.entries(settings.env || {})) if (v != null) fromSettings[k] = String(v);
  const env = { ...process.env, ...fromSettings };
  const pct = pctOverride(settings, env);

  // Every window the configuration names, with the value as written. A usable
  // env variable beats the rest, so it then stands alone. "auto" on a
  // per-model line is a documented value that leaves the choice to Claude Code.
  const named = [];
  const envRaw = envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', settings, env);
  const envWindow = envWindowTokens(settings, env);
  if (envRaw != null) named.push({ source: 'CLAUDE_CODE_AUTO_COMPACT_WINDOW', raw: envRaw, window: envWindow });
  const autoModels = [];
  for (const [id, m] of Object.entries(settings.modelSettings || {})) {
    if (!m || m.autoCompactWindow == null) continue;
    if (m.autoCompactWindow === 'auto') autoModels.push(id);
    else named.push({ source: `modelSettings.${id}`, raw: m.autoCompactWindow });
  }
  if (settings.autoCompactWindow != null) named.push({ source: 'autoCompactWindow', raw: settings.autoCompactWindow });
  const sized = named.map((w) => ('window' in w ? w : { ...w, window: windowTokens(w.raw) }));
  let valid = sized.filter((w) => w.window);
  const bad = sized.filter((w) => !w.window);
  if (envWindow) valid = [valid[0]];
  const lowest = valid
    .map((w) => ({ ...w, point: pointFor(w.window, pct) }))
    .filter((w) => w.point != null)
    .sort((a, b) => a.point - b.point)[0];

  const pctRaw = envVar('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE', settings, env);
  const pctInSettings = fromSettings.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE != null && fromSettings.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE !== '';
  const nudge = nudgeTokens(settings, env);
  const out = {
    settings: settingsPath(),
    settings_state: state,
    enabled: autoCompactOn(settings, env) ? 1 : 0,
    precompact_hook: preCompactHookConfigured(settings) ? 1 : 0,
    pct_raw: pctRaw == null ? '' : pctRaw,
    pct: pct == null ? '' : pct,
    pct_where: pctRaw == null ? '' : pctInSettings ? 'settings' : 'env',
    window: lowest ? lowest.window : '',
    source: lowest ? lowest.source : '',
    point: lowest ? lowest.point : '',
    window_bad: bad.length ? `${bad[0].source} = ${JSON.stringify(bad[0].raw)}` : '',
    auto_models: envWindow ? '' : autoModels.join(', '),
    nudge: nudge == null ? '' : nudge,
    nudge_raw: envVar('DIRECTOR_HANDOFF_NUDGE_TOKENS', settings, env) || '',
  };
  // One record per line: a value never carries a tab or a line break.
  for (const [k, v] of Object.entries(out)) process.stdout.write(`${k}\t${String(v).replace(/[\t\n\r]/g, ' ')}\n`);
}
