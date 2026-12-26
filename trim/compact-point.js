#!/usr/bin/env node
// Where auto-compaction fires, worked out from the documented settings and,
// for a running session, checked against what Claude Code itself measures.
// statusline.js and bin/doctor both go through this file, so the two work the
// point out the same way. They can still report different points: the status
// line knows the session's model, its context size and its usage reading, and
// doctor does not.
//
// Only the user settings file is read (~/.claude/settings.json, or
// CLAUDE_CONFIG_DIR). Project and managed scopes, the --autocompact flag and
// a window saved by /autocompact elsewhere are not: a scope that outranks the
// user file can move the real point. A session's reading shows that when it
// moves the window (see readingWindow); doctor has no reading to go by.
//
// Being doctor's one reader of that file, --doctor also reports which hook
// entries it holds for this repository's two hooks, and one permission key.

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
function envWindowTokens(env) {
  const raw = envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', env);
  const m = raw == null ? null : raw.trim().match(/^(\d+(?:\.\d+)?)\s*([kKmM]?)$/);
  if (!m) return null;
  const n = Math.round(Number(m[1]) * { '': 1, k: 1_000, m: 1_000_000 }[m[2].toLowerCase()]);
  return Number.isSafeInteger(n) ? Math.max(n, MIN_WINDOW_TOKENS) : null;
}

// A variable from the environment given, an empty value being unset. A
// session's environment is already resolved: Claude Code has written each
// settings env entry over the shell's value, and a higher scope may have
// cleared one. So nothing here reads the settings env block behind it.
function envVar(name, env) {
  const v = env[name];
  return v != null && v !== '' ? String(v) : null;
}

// DIRECTOR_DISABLE by Director's own rule: only 1 and true, in any case and
// with space around them ignored, switch its hooks off.
function directorOff(env) {
  return /^(1|true)$/i.test((envVar('DIRECTOR_DISABLE', env) || '').trim());
}

// The handoff nudge, read the way Director reads it: a whole number of
// tokens, digits only. Director ignores any other value, so "600k" is no
// nudge, and there is none at all while Director is switched off.
function nudgeTokens(env) {
  const raw = envVar('DIRECTOR_HANDOFF_NUDGE_TOKENS', env);
  if (directorOff(env) || raw == null || !/^\d+$/.test(raw.trim())) return null;
  const n = Number(raw.trim());
  return Number.isSafeInteger(n) && n > 0 ? n : null;
}

// A switch variable is on for 1, true, yes or on, in any casing (env-vars).
function switchedOn(name, env) {
  return /^(1|true|yes|on)$/i.test((envVar(name, env) || '').trim());
}

// DISABLE_AUTO_COMPACT turns auto-compaction off, DISABLE_COMPACT all
// compaction, and neither setting can turn back on what the other turned off.
function autoCompactOn(settings, env) {
  if (settings.autoCompactEnabled === false) return false;
  return !switchedOn('DISABLE_AUTO_COMPACT', env) && !switchedOn('DISABLE_COMPACT', env);
}

// CLAUDE_AUTOCOMPACT_PCT_OVERRIDE: the percentage (1-100) of the auto-compact
// window at which compaction fires. Null when unset or out of range.
function pctOverride(env) {
  const raw = envVar('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE', env);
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

// The groups under hooks.<event> in the user file that hold a command with a
// word ending in the hook's file name. It reads the command as text, not as
// shell: enough to tell a registered hook from none, from one under another
// event, or from a file with a longer name.
function hookGroups(settings, event, file) {
  const groups = settings.hooks && Array.isArray(settings.hooks[event]) ? settings.hooks[event] : [];
  const word = new RegExp(`(^|[/\\s])${file.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(\\s|$|[;|&)<>])`);
  return groups.filter((g) => g && Array.isArray(g.hooks) && g.hooks.some((h) => h
    && (h.type == null || h.type === 'command')
    && typeof h.command === 'string'
    && word.test(h.command.replace(/["']/g, ''))));
}

function preCompactHookConfigured(settings) {
  return hookGroups(settings, 'PreCompact', 'pre-compact.sh').length > 0;
}

// Whether a group's matcher lets a value through, by the documented rule
// (hooks, Matcher patterns): none, "" or "*" matches everything; a string of
// letters, digits, _, -, spaces, "," and "|" is a list of exact names; any
// other string is a regular expression.
function matcherCovers(matcher, value) {
  if (matcher == null || matcher === '' || matcher === '*') return true;
  if (typeof matcher !== 'string') return false;
  if (/^[A-Za-z0-9_\- ,|]+$/.test(matcher)) return matcher.split(/[|,]/).map((s) => s.trim()).includes(value);
  try {
    return new RegExp(matcher).test(value);
  } catch (e) {
    return false;
  }
}

// The away-mode hook serves four events, and each needs its own entry. An
// entry counts when its matcher lets through everything the hook is there
// for: every way a session starts, and the three tools it denies. Stop takes
// no matcher. For SubagentStart only a matcher that plainly lets every agent
// type through counts: agent types are open-ended, so no list of them can
// show that another matcher is complete.
const AWAY_NEEDS = {
  SessionStart: ['startup', 'resume', 'clear', 'compact', 'fork'],
  SubagentStart: null,
  PreToolUse: ['AskUserQuestion', 'EnterPlanMode', 'ExitPlanMode'],
  Stop: [],
};
const EVERY_AGENT = new Set(['', '*', '.*', '^.*$', '(.*)']);

// What this file knows about a handler's fields (hooks, handler fields). A
// handler that runs in the background or only on a condition cannot guard,
// and neither can one with a field this file does not know. `once` is
// honored only in skill frontmatter, so it changes nothing here.
const HANDLER_FIELDS = new Set(['type', 'command', 'args', 'timeout', 'statusMessage', 'shell', 'onFailure', 'once', 'async', 'asyncRewake', 'if']);
const isHandler = (h) => h != null && typeof h === 'object' && typeof h.command === 'string';
const waitsAndRuns = (h) => h.type === 'command' && h.async !== true && h.asyncRewake !== true && h.if == null
  && Object.keys(h).every((k) => HANDLER_FIELDS.has(k));

// Whether a handler's command line names the hook: its command, and the
// argument list of the exec form. Like the PreCompact reader above, this
// reads text. It tells an entry that names the hook from one that does not,
// and says nothing about whether the command works.
const AWAY_NAMED = /(^|[/\s])away-mode\.sh(\s|$|[;|&)<>])/;
function namesAway(h) {
  const args = Array.isArray(h.args) ? h.args.filter((a) => typeof a === 'string') : [];
  return AWAY_NAMED.test([h.command, ...args].join(' ').replace(/["']/g, ''));
}
const awayGroups = (settings, event, test) => (settings.hooks && Array.isArray(settings.hooks[event]) ? settings.hooks[event] : [])
  .filter((g) => g && Array.isArray(g.hooks) && g.hooks.some((h) => isHandler(h) && namesAway(h) && test(h)));

function awayHooks(settings) {
  const present = [];
  const missing = [];
  const gaps = [];
  for (const [event, needs] of Object.entries(AWAY_NEEDS)) {
    const groups = awayGroups(settings, event, waitsAndRuns);
    if (!groups.length) {
      if (awayGroups(settings, event, () => true).length) {
        gaps.push(`the ${event} entry names the hook in a handler that runs in the background, on a condition, or in a way this check does not know`);
      } else {
        missing.push(event);
      }
    } else if (needs === null) {
      if (groups.some((g) => g.matcher == null || EVERY_AGENT.has(g.matcher))) present.push(event);
      else gaps.push(`the ${event} entry has a matcher, and this check cannot show that it lets every sub-agent through`);
    } else {
      const left = needs.filter((v) => !groups.some((g) => matcherCovers(g.matcher, v)));
      if (left.length) gaps.push(`the ${event} matcher leaves out ${left.join(', ')}`);
      else present.push(event);
    }
  }
  // One switch turns hooks off whatever the entries say. Which settings file
  // wins is Claude Code's to decide, and this file is the only one read here.
  if (settings.disableAllHooks === true) {
    gaps.unshift('disableAllHooks is on in this file, which turns hooks off unless a setting that takes precedence says otherwise');
  }
  return { present, missing, gaps };
}

// The modelSettings keys a session's model id can match: the exact id, then
// the canonical name, and nothing in between.
// Claude Code keys each entry by the model's canonical name and matches its
// date-suffixed, "[1m]" and recognized provider-specific ids to it
// (settings-reference). This strips the forms the docs show: a "[1m]"
// suffix, a provider prefix such as "anthropic/" or "us.anthropic.", a
// "-v1:0" version and a "-20250929" or "@20250929" date. An alias, or a
// provider form unlike those, is not resolved.
function modelKeys(id) {
  const canonical = id
    .replace(/\[[^\]]*\]$/, '')
    .replace(/^.*[/.](?=claude-)/, '')
    .replace(/-v\d+(:\d+)?$/, '')
    .replace(/[-@]\d{8}$/, '');
  return [...new Set([id, canonical])].filter(Boolean);
}

// The configured window for one model: the env variable beats a per-model
// modelSettings line, which beats the top-level key in the same file. A
// per-model "auto" also beats the top-level key: it hands the choice back to
// Claude Code, so the window is then not known here. Nor is it known when the
// key that applies holds anything but a usable size: the lookup stops there
// and does not guess that Claude Code falls back to the next key.
function windowFor(modelId, settings, env) {
  const fromEnv = envWindowTokens(env);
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

// A status line reading is { tokens, used, version }: total_input_tokens,
// used_percentage, and the Claude Code that sent them. With auto-compaction on,
// the percentage is the tokens' share of the auto-compact window, whichever
// setting, flag or default that window came from (statusline, "Context window
// fields"). Before 2.1.336 it was their share of the full window, and says
// nothing about the other.
const READING_SINCE = [2, 1, 336];
// The percentage is a whole number, so the window it gives is good to half a
// point in `used`: 5% at 10, 1% at 50. Under 10 it is too coarse to show.
const READING_MIN_USED = 10;

function readingUsable({ tokens, used, version }) {
  const v = String(version || '').match(/^(\d+)\.(\d+)\.(\d+)/);
  if (!v) return false;
  const at = READING_SINCE.findIndex((n, i) => Number(v[i + 1]) !== n);
  if (at !== -1 && Number(v[at + 1]) < READING_SINCE[at]) return false;
  return Number.isFinite(tokens) && tokens > 0 && Number.isFinite(used) && used >= READING_MIN_USED;
}

// Whether a reading can have been measured against this window: the share it
// makes of it rounds to the percentage. The docs name no rounding; to the
// nearest is what 2.1.358 does. An exact half passes either way. Nor do they
// say whether a larger share is cut off at 100, so 100 fits every window that
// is full or more than full.
function readingFits(window, { tokens, used }) {
  const share = (100 * tokens) / window;
  if (used === 100 && share > 100) return true;
  return Math.abs(share - used) <= 0.5 + 1e-9;
}

// The window a usable reading was measured against, within its rounding, or at
// 100 the largest it can be. The model's full window is taken as it is when it
// fits, which is what a model without a smaller default shows, and it keeps
// the number from moving with every response. Claude Code applies no window
// under the documented minimum: a result under it is that minimum when the
// minimum fits, and otherwise null, the reading being of something else.
function readingWindow(contextWindow, reading) {
  if (contextWindow && readingFits(contextWindow, reading)) return contextWindow;
  const window = Math.round((100 * reading.tokens) / reading.used);
  if (window < MIN_WINDOW_TOKENS) return readingFits(MIN_WINDOW_TOKENS, reading) ? MIN_WINDOW_TOKENS : null;
  return contextWindow ? Math.min(window, contextWindow) : window;
}

// The point for one session. `point` is null when auto-compaction is disabled
// or no window size is known: the caller then measures against the full
// window. Claude Code caps a configured window at the model's context window
// (model-config), and so does this.
//
// With a usable reading, the configured window stands when the reading fits
// it. When it does not fit, or no window size applies (none configured, a
// per-model "auto", or a value that is not a usable size), the window comes
// from the reading and `approximate` is true. Without one, or with one that
// gives no possible window, the configured window is all there is, and may be
// none.
function compactPoint({ settings = readUserSettings(), env = process.env, modelId, contextWindow, reading } = {}) {
  const enabled = autoCompactOn(settings, env);
  const pct = pctOverride(env);
  let { window, source } = windowFor(modelId, settings, env);
  if (window && contextWindow) window = Math.min(window, contextWindow);
  let approximate = false;
  if (enabled && reading && readingUsable(reading) && !(window && readingFits(window, reading))) {
    const read = readingWindow(contextWindow, reading);
    if (read) {
      window = read;
      source = 'used_percentage';
      approximate = true;
    }
  }
  const point = enabled && window ? pointFor(window, pct) : null;
  return { enabled, window, source, pct, point, approximate };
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
  const pct = pctOverride(env);

  // Every window the configuration names, with the value as written. A usable
  // env variable beats the rest, so it then stands alone. "auto" on a
  // per-model line is a documented value that leaves the choice to Claude Code.
  const named = [];
  const envRaw = envVar('CLAUDE_CODE_AUTO_COMPACT_WINDOW', env);
  const envWindow = envWindowTokens(env);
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

  const pctRaw = envVar('CLAUDE_AUTOCOMPACT_PCT_OVERRIDE', env);
  const pctInSettings = fromSettings.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE != null && fromSettings.CLAUDE_AUTOCOMPACT_PCT_OVERRIDE !== '';
  const nudge = nudgeTokens(env);
  const away = awayHooks(settings);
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
    window_bad: bad.map((w) => `${w.source} = ${JSON.stringify(w.raw)}`).join('; '),
    auto_models: envWindow ? '' : autoModels.join(', '),
    nudge: nudge == null ? '' : nudge,
    nudge_raw: envVar('DIRECTOR_HANDOFF_NUDGE_TOKENS', env) || '',
    director_off: directorOff(env) ? 1 : 0,
    away_hooks: away.present.join(', '),
    away_missing: away.missing.join(', '),
    away_gaps: away.gaps.join('; '),
    deny_prompting: settings.permissions && settings.permissions.denyInsteadOfPrompting === true ? 1 : 0,
  };
  // One record per line: a value never carries a tab or a line break.
  for (const [k, v] of Object.entries(out)) process.stdout.write(`${k}\t${String(v).replace(/[\t\n\r]/g, ' ')}\n`);
}
