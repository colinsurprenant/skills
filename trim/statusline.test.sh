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
# The size in "(used / size context)": what the bar is measured against, with
# the "~" of one that is approximate.
against() { printf '%s' "$1" | grep -oE '/ ~?[0-9.]+[kM]? context' | grep -oE '~?[0-9.]+[kM]?' | head -1; }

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

# From here on the payload carries what Claude Code sends: its version, the
# total and its own percentage, which it measures against the auto-compact
# window it applies.
V=2.1.358
r() { # tokens used-percentage [context size] [model id]
  echo "{\"model\":{\"id\":\"${4:-claude-test-1}\"},\"version\":\"$V\",\"context_window\":{\"total_input_tokens\":$1,\"used_percentage\":$2,\"remaining_percentage\":$((100 - $2)),\"context_window_size\":${3:-1000000},$(u "$1")}}"
}
settings '{"autoCompactWindow":750000}'
echo "=== the harness percentage fits the configured window: that window, exact ==="
t "351958 at 47%, a live reading" "$(r 351958 47)" RED 717k 49%
t "341211 at 45%, just under the half" "$(r 341211 45)" RED 717k 48%
t "86509 at 12%, just over it" "$(r 86509 12)" GREEN 717k 12%
t "an exact half, rounded up" "$(r 348750 47)" RED 717k 49%
t "an exact half, rounded down" "$(r 348750 46)" RED 717k 49%
t "one point further off does not fit" "$(r 351958 48)" RED '~700k' 50%
t "200k model: the window clamped to it fits" "$(r 91000 46 200000)" GREEN 167k 54%
t "past the window, cut off at 100%" "$(r 800000 100)" SKULL 717k 100%
t "past the window, not cut off" "$(r 800000 107)" SKULL 717k 100%

echo "=== it does not fit: the window it was measured against, approximate ==="
t "400k window from a scope not read here" "$(r 200000 50)" ORANGE '~367k' 54%
t "the same at 10%, the lowest used" "$(r 40000 10)" GREEN '~367k' 11%
t "a larger window than the one configured" "$(r 450000 50)" RED '~867k' 52%
t "1M: the full window, not 1.01M" "$(r 101000 10)" YELLOW '~967k' 10%
t "never more than the model's context" "$(r 500000 40)" RED '~967k' 52%
t "at 100%: no larger than the tokens in it" "$(r 398000 100)" SKULL '~365k' 100%
t "within rounding of the 100k minimum: that" "$(r 9600 10)" GREEN '~67k' 14%
export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=60
t "PCT_OVERRIDE applies to it: 60% of 400k" "$(r 200000 50)" ORANGE '~240k' 83%
unset CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
t "current usage absent: the percentage is of it" "$(r 200000 50 | sed 's/"current_usage":{[^}]*}/"current_usage":null/')" ORANGE "" 54%

echo "=== no window configured: the one Claude Code picked, approximate ==="
settings '{}'
t "1M model, 400k default" "$(r 200000 50)" ORANGE '~367k' 54%
t "200k model: its full window" "$(r 90000 45 200000)" GREEN '~167k' 54%
t "and the number does not move with the rounding" "$(r 91000 46 200000)" GREEN '~167k' 54%
settings '{"autoCompactWindow":750000,"modelSettings":{"claude-test-1":{"autoCompactWindow":"auto"}}}'
t "per-model auto" "$(r 200000 50)" ORANGE '~367k' 54%
t "another model has the configured one" "$(r 375000 50 1000000 claude-other)" RED 717k 52%
settings '{}'
t "at 100% the bar stays full, with the skull" "$(r 398000 100)" SKULL '~365k' 100%

echo "=== nothing to derive from: as configured ==="
settings '{"autoCompactWindow":750000}'
t "under 10%" "$(r 36000 9)" GREEN 717k 5%
t "a window no session can have" "$(r 3000 10)" GREEN 717k 0%
t "no tokens yet" "$(r 0 0)" GREEN "" 0%
t "no percentage" "$(r 200000 50 | sed 's/"used_percentage":50/"used_percentage":null/')" ORANGE 717k 28%
t "no total" "$(r 200000 50 | sed 's/"total_input_tokens":200000,//')" ORANGE 717k 28%
t "no version" "$(r 200000 50 | sed "s/\"version\":\"$V\",//")" ORANGE 717k 28%
V=2.1.335; t "2.1.335: a share of the full window" "$(r 200000 20)" ORANGE 717k 28%
V=2.0.999; t "2.0.999: older still" "$(r 200000 20)" ORANGE 717k 28%
V=2.1.336; t "2.1.336: the first to derive from" "$(r 200000 50)" ORANGE '~367k' 54%
V=2.2.0; t "2.2.0 is newer" "$(r 200000 50)" ORANGE '~367k' 54%
V=3.0.0; t "and so is 3.0.0" "$(r 200000 50)" ORANGE '~367k' 54%
V=2.1.358
settings '{}'
t "under 10% and none configured: the full window" "$(r 36000 9)" GREEN 1M 4%
settings '{"autoCompactEnabled":false,"autoCompactWindow":750000}'
t "auto-compaction off: the full window" "$(r 200000 20)" ORANGE 1M 20%
t "off, whatever the percentage says" "$(r 200000 50)" ORANGE 1M 20%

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
home="$cfg/home"; mkdir "$home" "$cfg/tmp"; U="$home/.away-mode/usage"
now=$(date +%s); soon=$((now + 7200)); later=$((now + 500000))
# seen <session> <API time so far> <rate_limits>: one run of the status line.
seen() {
  printf '{"session_id":"%s","context_window":{"remaining_percentage":50},"cost":{"total_api_duration_ms":%s},"rate_limits":%s}' "$1" "$2" "$3" |
    HOME="$home" TMPDIR="$cfg/tmp" node "$S" 2>/dev/null
}
w() { printf '{"used_percentage":%s,"resets_at":%s}' "$1" "$2"; }
week() { seen "$1" "$2" "{\"seven_day\":$(w "$3" "$later")}" >/dev/null; }
# kept: the file without its last column, the time read, which is checked apart.
kept() { [ -f "$U" ] && cut -f1-3 "$U" | tr '\t\n' ' ;'; }
k() { # label got expected
  if [ "$2" = "$3" ]; then printf '%-62s OK\n' "$1"
  else printf '%-62s **MISMATCH** (got "%s", expect "%s")\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
week a 100 12
k "no away-mode folder: none is made" "$(ls -A "$home")" ""
mkdir "$home/.away-mode"
seen b 0 null >/dev/null; seen b 100 null >/dev/null
k "no usage in the input: nothing is written" "$(kept)" ""
week b 200 12
k "a response: its number is kept" "$(kept)" "seven_day 12 $later;"
at=$(cut -f4 "$U" 2>/dev/null)
k "and the time is now" "$([ "${at:-0}" -ge "$now" ] && [ "$at" -le "$(date +%s)" ] && echo yes)" yes
seen b 300 "{\"five_hour\":$(w 40.44 "$soon"),\"seven_day\":$(w 79.6 "$later")}" >/dev/null
k "both windows, with one decimal" "$(kept)" "five_hour 40.4 $soon;seven_day 79.6 $later;"
week c 500 90; week b 300 40
k "an idle session's redraw does not replace a newer number" "$(kept)" "seven_day 90 $later;"
printf 'seven_day\t90\t%s\t%s\n' "$later" "$((now - 9000))" > "$U"; week c 500 90
k "nor does a redraw with the same number make it look new" "$(cut -f4 "$U")" "$((now - 9000))"
week c 600 90
k "a response with the same number does" "$([ "$(cut -f4 "$U")" -ge "$now" ] && echo yes)" yes
week b 400 5
k "a response with a lower number counts at once" "$(kept)" "seven_day 5 $later;"
seen b 500 "{\"seven_day\":$(w 8 "$soon")}" >/dev/null
k "and so does one with an earlier reset" "$(kept)" "seven_day 8 $soon;"
seen b 600 '{"seven_day":{"used_percentage":"a\tb","resets_at":1},"five_hour":{"used_percentage":5}}' >/dev/null
k "neither text nor half a window is written" "$(kept)" "seven_day 8 $soon;"
mkdir "$cfg/tmp/claude-ctx-d.json"; week d 100 50
k "nor what a session with no bridge file to write would repeat" "$(kept)" "seven_day 8 $soon;"
mkdir "$cfg/tmp/claude-ctx-e.log"; week e 100 51
k "a debug log that cannot be read does not stop the reading" "$(kept)" "seven_day 51 $later;"
for n in 1 2 3 4 5 6 7 8; do week "many$n" 100 "2$n" & done; wait
k "eight at once: one whole reading" "$(kept | sed 's/ 2[1-8] / N /')" "seven_day N $later;"
rm -f "$U"; mkdir "$U"
k "one that cannot be written leaves the status line alone" "$(seen b 700 "{\"seven_day\":$(w 9 "$later")}" | grep -c Claude)" 1
k "and the session's own bridge file is written all the same" "$(grep -o '"api_ms":[0-9]*' "$cfg/tmp/claude-ctx-b.json")" '"api_ms":700'
k "and nothing beside the reading is left in the folder" "$(ls -A "$home/.away-mode" "$U" | tr '\n' ' ')" "$home/.away-mode: usage  $U: "

echo
if [ "$fail" -eq 0 ]; then
  echo "PASS: all cases"
else
  echo "FAIL: $fail case(s)"
fi
exit $((fail > 0))
