#!/usr/bin/env bash
# Render statusline.js against crafted payloads and assert the colour band,
# what the bar is measured against, and the percentage it shows.
#
# The bands exist to warn before a cut, so the failure that matters is a wrong
# COLOUR on a right number: the percentage has always had a fallback for
# missing token counts, and when the colour did not, a 97% bar rendered green.
# Every case below is a rendered payload, not a reading of the arithmetic.
#
# The script reads the user settings file and six environment variables, so
# each case runs against a settings file written here, with those variables
# cleared: the result does not depend on the machine it runs on.
#
# Run against another build to compare behaviour (e.g. a control run proving a
# case actually fails before a fix). The build needs compact-point.js beside it:
#
#     mkdir /tmp/old && git show HEAD:trim/statusline.js > /tmp/old/statusline.js
#     git show HEAD:trim/compact-point.js > /tmp/old/compact-point.js
#     STATUSLINE=/tmp/old/statusline.js trim/statusline.test.sh
set -u

command -v node >/dev/null 2>&1 || { echo "statusline.test: node not found" >&2; exit 127; }

dir="$(CDPATH='' cd -P -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
S=${STATUSLINE:-$dir/statusline.js}
[ -r "$S" ] || { echo "statusline.test: cannot read $S" >&2; exit 66; }

cfg="$(mktemp -d "${TMPDIR:-/tmp}/statusline-test-XXXXXX")" || exit 1
trap 'rm -rf "$cfg"' EXIT
unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE CLAUDE_CODE_AUTO_COMPACT_WINDOW DISABLE_AUTO_COMPACT DISABLE_COMPACT DIRECTOR_HANDOFF_NUDGE_TOKENS DIRECTOR_DISABLE
export CLAUDE_CONFIG_DIR="$cfg"

render() { printf '%s' "$1" | node "$S" 2>/dev/null; }

# Match ONLY the escape code immediately preceding the bar glyphs; the shell
# prefix (branch, cwd) emits its own colours earlier in the line. The optional
# skull is part of the last band's segment.
band() {
  seg=$(printf '%s' "$1" | grep -oE $'\033\\[[0-9;]+m(\xf0\x9f\x92\x80 )?[█░]' | tail -1 | cat -v)
  case "$seg" in
    *'^[[5;31m'*)     echo "SKULL" ;;
    *'^[[1;31m'*)     echo "RED" ;;
    *'^[[38;5;208m'*) echo "ORANGE" ;;
    *'^[[33m'*)       echo "YELLOW" ;;
    *'^[[32m'*)       echo "GREEN" ;;
    *)                echo "NONE" ;;
  esac
}
pct() { printf '%s' "$1" | grep -oE '[0-9]+%' | tail -1; }
# The size in "(used / size context)": what the bar is measured against.
against() { printf '%s' "$1" | grep -oE '/ [0-9.]+[kM]? context' | grep -oE '[0-9.]+[kM]?' | head -1; }

fail=0
settings() { printf '%s' "$1" > "$cfg/settings.json"; }
t() { # label json expected-band [expected-size] [expected-percentage]
  out=$(render "$2"); g=$(band "$out"); p=$(pct "$out"); a=$(against "$out")
  st=OK
  [ "$g" = "$3" ] || st="**MISMATCH**"
  [ -z "${4:-}" ] || [ "$a" = "$4" ] || st="**MISMATCH** (against ${a:-none}, expect $4)"
  [ -z "${5:-}" ] || [ "$p" = "$5" ] || st="**MISMATCH** (bar ${p:-none}, expect $5)"
  [ "$st" = OK ] || fail=$((fail+1))
  printf '%-46s bar=%-5s expect=%-7s got=%-7s %s\n' "$1" "${p:-none}" "$3" "$g" "$st"
}

W200='"context_window_size":200000'
W1M='"context_window_size":1000000'
M='"model":{"id":"claude-test-1"}'
u() { echo "\"current_usage\":{\"input_tokens\":$1}"; }
p1m() { echo "{$M,\"context_window\":{\"remaining_percentage\":50,$W1M,$(u "$1")}}"; }
p200() { echo "{$M,\"context_window\":{\"remaining_percentage\":50,$W200,$(u "$1")}}"; }

# No session_id in any payload: keeps the bridge-file and debug-log writes off.

settings '{"autoCompactEnabled":false}'
echo "=== auto-compaction off: measured against the full window ==="
echo "--- token counts absent: colour must track the displayed percentage ---"
t "200k win, remaining 3%, no usage" "{\"context_window\":{\"remaining_percentage\":3,$W200}}" SKULL "" 97%
t "200k win, remaining 8%, no usage" "{\"context_window\":{\"remaining_percentage\":8,$W200}}" RED "" 92%
t "200k win, remaining 60%, no usage" "{\"context_window\":{\"remaining_percentage\":60,$W200}}" GREEN "" 40%
t "no window at all, remaining 3%" '{"context_window":{"remaining_percentage":3}}' SKULL "" 97%

echo "--- 1M window: 100k/200k/300k, skull at 500k ---"
t "1M, 50k tokens" "$(p1m 50000)" GREEN 1M
t "1M, 150k tokens" "$(p1m 150000)" YELLOW 1M
t "1M, 250k tokens" "$(p1m 250000)" ORANGE 1M
t "1M, 400k tokens" "$(p1m 400000)" RED 1M 40%
t "1M, 650k tokens" "$(p1m 650000)" SKULL 1M 65%
t "1M, 740k tokens" "$(p1m 740000)" SKULL 1M 74%

echo "--- 200k window: 100k/160k/180k, skull at 190k ---"
t "200k, 90k tokens" "$(p200 90000)" GREEN 200k
t "200k, 150k tokens" "$(p200 150000)" YELLOW 200k
t "200k, 170k tokens" "$(p200 170000)" ORANGE 200k
t "200k, 185k tokens" "$(p200 185000)" RED 200k
t "200k, 195k tokens" "$(p200 195000)" SKULL 200k

echo "--- exact thresholds: every band edge is exclusive-below ---"
t "1M, exactly warnAt 100k" "$(p1m 100000)" YELLOW
t "1M, exactly critAt 200k" "$(p1m 200000)" ORANGE
t "1M, exactly redAt 300k" "$(p1m 300000)" RED
t "1M, exactly skullAt 500k" "$(p1m 500000)" SKULL

# The nudge is exported, as a session has it: Claude Code writes the settings
# env block into the environment the status line runs in.
settings '{"autoCompactEnabled":true,"autoCompactWindow":750000}'
export DIRECTOR_HANDOFF_NUDGE_TOKENS=600000
echo "=== auto-compaction on, 750k window, nudge at 600k: measured against 717k ==="
t "100k tokens" "$(p1m 100000)" YELLOW 717k 14%
t "400k tokens" "$(p1m 400000)" RED 717k 56%
t "599999 tokens, just under the nudge" "$(p1m 599999)" RED 717k 84%
t "exactly the nudge, 600k" "$(p1m 600000)" SKULL 717k 84%
t "650k tokens" "$(p1m 650000)" SKULL 717k 91%
t "740k tokens, past the point" "$(p1m 740000)" SKULL 717k 100%
t "200k model: window clamps to it, 155k" "$(p200 155000)" RED 167k 93%
t "200k model, 160k: skull capped at 95%" "$(p200 160000)" SKULL 167k 96%
# The harness percentage is measured against the 750k window, the bar against
# the 717k point: 70% of the window is 525k, which is 73% of the point.
echo "--- token counts absent: the harness percentage is of the window ---"
t "remaining 30%, no usage: 525k" "{$M,\"context_window\":{\"remaining_percentage\":30,$W1M}}" RED "" 73%
t "remaining 20%, no usage: 600k, the nudge" "{$M,\"context_window\":{\"remaining_percentage\":20,$W1M}}" SKULL "" 84%
t "remaining 90%, no usage: 75k" "{$M,\"context_window\":{\"remaining_percentage\":90,$W1M}}" GREEN "" 10%

unset DIRECTOR_HANDOFF_NUDGE_TOKENS
settings '{"autoCompactWindow":750000}'
echo "=== on by default, no nudge: skull at 80% of the point (573.6k) ==="
t "570k tokens" "$(p1m 570000)" RED 717k
t "575k tokens" "$(p1m 575000)" SKULL 717k

echo "=== no nudge where Director would have none: skull back at 80% of the point ==="
export DIRECTOR_HANDOFF_NUDGE_TOKENS=600k
t "575k tokens, nudge written as 600k" "$(p1m 575000)" SKULL 717k 80%
export DIRECTOR_HANDOFF_NUDGE_TOKENS=600000 DIRECTOR_DISABLE=1
t "575k tokens, Director switched off" "$(p1m 575000)" SKULL 717k 80%
export DIRECTOR_DISABLE=0
t "575k tokens, DIRECTOR_DISABLE=0 is on" "$(p1m 575000)" RED 717k 80%
unset DIRECTOR_HANDOFF_NUDGE_TOKENS DIRECTOR_DISABLE
settings '{"autoCompactWindow":750000,"env":{"DIRECTOR_HANDOFF_NUDGE_TOKENS":"600000"}}'
t "575k tokens, nudge only in the settings file" "$(p1m 575000)" SKULL 717k 80%

settings '{"autoCompactWindow":50000}'
echo "=== a window under the documented 100k minimum is not a window ==="
t "1M, 400k tokens" "$(p1m 400000)" RED 1M 40%

settings '{}'
echo "=== on, no window configured: nothing to measure against but the full window ==="
t "1M, 400k tokens" "$(p1m 400000)" RED 1M
t "1M, 650k tokens" "$(p1m 650000)" SKULL 1M

settings '{"autoCompactWindow":500000,"modelSettings":{"claude-test-1":{"autoCompactWindow":750000}}}'
echo "=== which window wins ==="
t "per-model line beats the top-level key" "$(p1m 300000)" RED 717k
t "another model gets the top-level key" "{\"model\":{\"id\":\"claude-other\"},\"context_window\":{\"remaining_percentage\":50,$W1M,$(u 300000)}}" RED 467k
t "a model id suffix is ignored" "{\"model\":{\"id\":\"claude-test-1[1m]\"},\"context_window\":{\"remaining_percentage\":50,$W1M,$(u 300000)}}" RED 717k
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=400000
t "the env variable beats both" "$(p1m 250000)" ORANGE 367k
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=50000
t "an env count under 100k reads as 100k" "$(p1m 50000)" YELLOW 67k 75%
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=0
t "an env count of 0 reads as 100k too" "$(p1m 50000)" YELLOW 67k 75%
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=lots
t "an unusable env value is ignored" "$(p1m 300000)" RED 717k
unset CLAUDE_CODE_AUTO_COMPACT_WINDOW
settings '{"autoCompactWindow":750000,"modelSettings":{"claude-test-1":{"autoCompactWindow":50000}}}'
t "an unusable per-model value: unknown, no fallback" "$(p1m 300000)" RED 1M 30%
settings '{"autoCompactWindow":"750k"}'
t "a settings window is a number, not 750k" "$(p1m 300000)" RED 1M 30%
settings '{"autoCompactWindow":99999.5}'
t "a settings window is a whole number" "$(p1m 300000)" RED 1M 30%
settings '{"autoCompactWindow":750000,"modelSettings":{"claude-test-1":{"autoCompactWindow":"auto"}}}'
t "per-model auto beats the top-level key: unknown" "$(p1m 300000)" RED 1M 30%
t "another model still gets the top-level key" "{\"model\":{\"id\":\"claude-other\"},\"context_window\":{\"remaining_percentage\":50,$W1M,$(u 300000)}}" RED 717k
settings '{"autoCompactWindow":500000,"modelSettings":{"claude-test-1":{"autoCompactWindow":750000}}}'
export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50
t "PCT_OVERRIDE 50: half the window" "$(p1m 250000)" ORANGE 375k
export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=99
t "PCT_OVERRIDE 99 stops at the default point" "$(p1m 250000)" ORANGE 717k
unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
export DISABLE_AUTO_COMPACT=1
t "DISABLE_AUTO_COMPACT: the full window" "$(p1m 250000)" ORANGE 1M
export DISABLE_AUTO_COMPACT=0
t "DISABLE_AUTO_COMPACT=0 disables nothing" "$(p1m 250000)" ORANGE 717k
unset DISABLE_AUTO_COMPACT
export DISABLE_COMPACT=true
t "DISABLE_COMPACT: the full window" "$(p1m 250000)" ORANGE 1M
unset DISABLE_COMPACT
mid() { echo "{\"model\":{\"id\":\"$1\"},\"context_window\":{\"remaining_percentage\":50,$W1M,$(u 300000)}}"; }
t "a dated id matches its canonical entry" "$(mid claude-test-1-20261101)" RED 717k
t "so does a provider-specific id" "$(mid us.anthropic.claude-test-1-20261101-v1:0)" RED 717k
t "and a prefixed, @-dated one" "$(mid anthropic/claude-test-1@20261101)" RED 717k
settings '{"autoCompactWindow":500000,"modelSettings":{"claude-test-1":{"autoCompactWindow":750000},"claude-test-1-20261101":{"autoCompactWindow":300000}}}'
t "an exact key wins over the canonical one" "$(mid claude-test-1-20261101)" SKULL 267k
settings '{"modelSettings":{"claude-test-1":{"autoCompactWindow":300000},"us.anthropic.claude-test-1-v1:0":{"autoCompactWindow":750000}}}'
t "a half-stripped key does not: canonical" "$(mid 'us.anthropic.claude-test-1-v1:0[1m]')" SKULL 267k
settings '{"autoCompactWindow":500000,"modelSettings":{"claude-test-1":{"autoCompactWindow":750000}}}'

# The ordering check restates the formula rather than importing it (statusline.js
# is a stdin script, not a module), so it would keep passing against a source that
# had moved on. Pin the two together: change the thresholds, change this too.
echo "--- threshold formula matches the source ---"
want='Math.min(100_000, 0.70 * win) Math.min(200_000, 0.80 * win) Math.min(300_000, 0.90 * win) Math.min(500_000, 0.95 * win) '
got=$(grep -oE 'Math\.min\([0-9_]+, 0\.[0-9]+ \* win\)' "$S" | tr '\n' ' ')
want_skull='Math.max(redAt, Math.min(nudge || 0.80 * win, 0.95 * win))'
if [ "$got" = "$want" ] && grep -qF "$want_skull" "$S"; then
  echo "  thresholds in $(basename "$S") match the ordering check  OK"
else
  echo "  **MISMATCH** source has: $got"
  echo "               check has: $want"
  echo "               and the compaction-point skull: $want_skull"
  fail=$((fail+1))
fi

# Property the caps have to preserve: the bands stay in order for every limit,
# whether the skull sits at 500k, at a nudge, or at 80% of a compaction point.
echo "--- threshold ordering across limits ---"
node -e '
let bad = 0;
for (let w = 10_000; w <= 2_000_000; w += 10_000) {
  const warn = Math.min(100_000, 0.70 * w);
  const crit = Math.min(200_000, 0.80 * w);
  const red = Math.min(300_000, 0.90 * w);
  const skulls = [Math.min(500_000, 0.95 * w)];
  for (const nudge of [0, 50_000, 600_000]) skulls.push(Math.max(red, Math.min(nudge || 0.80 * w, 0.95 * w)));
  for (const skull of skulls) {
    if (!(warn <= crit && crit <= red && red <= skull && skull <= w)) { bad++; console.log("  ORDER VIOLATION at", w, warn, crit, red, skull); }
  }
}
console.log(bad === 0 ? "  warnAt <= critAt <= redAt <= skullAt <= limit for all limits 10k..2M  OK" : `  ${bad} violations`);
process.exit(bad === 0 ? 0 : 1);
' || fail=$((fail+1))

echo "--- the usage reading kept for away mode ---"
# A home of its own: the reading goes under it, and none of this machine's is
# seen or touched.
home="$cfg/home"; mkdir "$home"; U="$home/.away-mode/usage"
now=$(date +%s); soon=$((now + 7200)); later=$((now + 500000))
seen() { printf '%s' "$1" | HOME="$home" node "$S" >/dev/null 2>&1; }
week() { seen "{\"rate_limits\":{\"seven_day\":{\"used_percentage\":$1,\"resets_at\":$2}}}"; }
# kept: the file without its last column, the time read, which is checked apart.
kept() { [ -f "$U" ] && cut -f1-3 "$U" | tr '\t\n' ' ;'; }
k() { # label expected
  g="$(kept)"
  if [ "$g" = "$2" ]; then printf '%-62s OK\n' "$1"
  else printf '%-62s **MISMATCH** (got "%s", expect "%s")\n' "$1" "$g" "$2"; fail=$((fail+1)); fi
}
week 12 "$later"
k "no away-mode folder: nothing is written" ""
[ ! -e "$home/.away-mode" ] || { echo "**MISMATCH** the folder was made"; fail=$((fail+1)); }
mkdir "$home/.away-mode"
seen '{"rate_limits":null}'
k "no usage in the input: nothing is written" ""
week 12 "$later"
k "one window alone" "seven_day 12 $later;"
at=$(cut -f4 "$U" 2>/dev/null)
if [ "${at:-0}" -ge "$now" ] && [ "$at" -le "$(date +%s)" ]; then echo "the time read is now                                           OK"
else echo "**MISMATCH** time read: ${at:-none}"; fail=$((fail+1)); fi
seen "{\"rate_limits\":{\"five_hour\":{\"used_percentage\":40.4,\"resets_at\":$soon}}}"
k "the other window joins it, and a fraction is rounded" "seven_day 12 $later;five_hour 40 $soon;"
rm -f "$U"; week 55 "$later"; week 40 "$later"
k "an idle session's lower number does not replace a newer one" "seven_day 55 $later;"
week 90 "$soon"
k "nor does a number for a window that reset earlier" "seven_day 55 $later;"
week 60 "$later"
k "a higher number does" "seven_day 60 $later;"
week 3 "$((later + 604800))"
k "a later reset does, whatever its number" "seven_day 3 $((later + 604800));"
printf 'seven_day\t95\t%s\t%s\n' "$later" "$((now - 3700))" > "$U"; week 5 "$later"
k "a reading an hour old gives way to a lower one" "seven_day 5 $later;"
printf 'seven_day\t95\t%s\t%s\n' "$later" "$((now - 3000))" > "$U"; week 5 "$later"
k "one that is not does not" "seven_day 95 $later;"
printf 'seven_day\tx\t%s\t%s\nfoo\nother\t1\n' "$later" "$now" > "$U"; week 7 "$later"
k "what is no reading is dropped" "seven_day 7 $later;"
rm -f "$U"
seen '{"rate_limits":{"seven_day":{"used_percentage":"a\tb","resets_at":1},"five_hour":{"used_percentage":5}}}'
k "neither text nor half a window is written" ""
for n in 21 22 23 24 25 26 27 28; do week $n "$later" & done; wait
case "$(kept)" in "seven_day 2"[1-8]" $later;") echo "eight at once: one whole reading                               OK" ;;
  *) echo "**MISMATCH** eight at once: $(kept)"; fail=$((fail+1)) ;; esac
if [ "$(ls -A "$home/.away-mode")" = usage ]; then echo "and nothing else is left in the folder                         OK"
else echo "**MISMATCH** left behind: $(ls -A "$home/.away-mode")"; fail=$((fail+1)); fi
rm -f "$U"; mkdir "$U"
if [ -n "$(printf '%s' "{$M,\"rate_limits\":{\"seven_day\":{\"used_percentage\":1,\"resets_at\":$later}}}" | HOME="$home" node "$S" 2>/dev/null)" ]; then
  echo "a reading that cannot be written leaves the status line alone  OK"
else echo "**MISMATCH** no status line when the reading cannot be written"; fail=$((fail+1)); fi

echo
if [ "$fail" -eq 0 ]; then
  echo "PASS: all cases"
else
  echo "FAIL: $fail case(s)"
fi
exit $((fail > 0))
