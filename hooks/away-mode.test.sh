#!/usr/bin/env bash
# Run away-mode.sh in throwaway projects: its commands, and the hook against
# crafted input for each of its four events. Every case runs the script; none
# reads its code.
#
# HOME is a throwaway one too, so an absence in force on this machine is
# neither seen nor touched.
#
# Run against another build to compare behaviour. The build needs the skill's
# folder beside it, as in the clone (../away-mode from the hook's folder):
#
#     HOOK=/path/to/other/hooks/away-mode.sh hooks/away-mode.test.sh
set -u

for need in jq git; do
  command -v "$need" >/dev/null 2>&1 || { echo "away-mode.test: $need not found" >&2; exit 127; }
done

dir="$(CDPATH='' cd -P -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
H=${HOOK:-$dir/away-mode.sh}
[ -x "$H" ] || { echo "away-mode.test: cannot run $H" >&2; exit 66; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/away-mode-test-XXXXXX")" || exit 1
tmp="$(CDPATH='' cd -P -- "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
unset CLAUDE_PROJECT_DIR CLAUDE_CODE_ENTRYPOINT
mkdir "$tmp/home"
export HOME="$tmp/home"
STATE="$HOME/.away-mode"
# Neither the caller's git variables nor its git configuration reach the
# throwaway projects. A case that needs one sets it on its own call.
for v in $(compgen -e); do
  case "$v" in GIT_*) unset "$v" ;; esac
done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# Twelve hours off UTC, so that a local time given out as UTC is found out.
export TZ=Etc/GMT-12
began="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# in_run <time>: whether that UTC time falls between the start and now.
in_run() {
  local t="$1" n; n="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ "$t" < "$began" || "$t" > "$n" ]]; then echo "no ($t)"; else echo yes; fi
}

fail=0
pass()  { printf '%-66s OK\n' "$1"; }
flunk() { printf '%-66s **MISMATCH** %s\n' "$1" "${2:-}"; fail=$((fail+1)); }
has()   { case "$out" in *"$2"*) pass "$1" ;; *) flunk "$1" "(missing: $2)" ;; esac; }
lacks() { case "$out" in *"$2"*) flunk "$1" "(present: $2)" ;; *) pass "$1" ;; esac; }
is()    { if [ "$2" = "$3" ]; then pass "$1"; else flunk "$1" "(got '$2', expect '$3')"; fi; }
json()  { printf '%s' "$out" | jq -r "$1" 2>/dev/null; }

# aw <project dir> <command...>: runs a command there. Sets out and rc.
aw() { local d="$1"; shift; out="$(cd "$d" && "$H" "$@" 2>&1 </dev/null)"; rc=$?; }
val() { printf '%s\n' "$out" | awk -F'\t' -v k="$1" '$1 == k { print $2 }'; }
# run <project dir> <hook input>: sets out and rc; stderr goes to a file.
run() {
  out="$(printf '%s' "$2" | CLAUDE_PROJECT_DIR="$1" "$H" 2>"$tmp/stderr")"; rc=$?
}
silent() { # silent <label> <project dir> <hook input>
  run "$2" "$3"
  if [ -z "$out" ] && [ "$rc" = 0 ] && [ ! -s "$tmp/stderr" ]; then pass "$1"
  else flunk "$1" "(rc=$rc, printed: ${out:0:70})"; fi
}

# ev <event> <session id> [more fields]
ev() { printf '{"session_id":"%s","cwd":"/nowhere","hook_event_name":"%s"%s}' "$2" "$1" "${3:-}"; }
START() { ev SessionStart "$1" ',"source":"startup"'; }
ASK="$(ev PreToolUse s1 ',"permission_mode":"auto","tool_name":"AskUserQuestion","tool_input":{}')"
SUB="$(ev SubagentStart s1 ',"agent_id":"a1","agent_type":"Explore"')"
# beat <key>: that project's heartbeat. BEAT is this one's, once K is known.
beat() { printf '{"id":"c1","schedule":"7 */3 * * *","recurring":true,"prompt":"AWAY HEARTBEAT %s, armed 2026-12-22. Run"}' "$1"; }
OTHER='{"id":"c2","schedule":"0 9 * * *","recurring":true,"prompt":"check the AWAY HEARTBEAT"}'
TASK='{"id":"t1","type":"shell","status":"running","description":"parley listener"}'
# STOP <session id> <crons> [stop_hook_active] [background tasks]
STOP() { ev Stop "$1" ",\"stop_hook_active\":${3:-false},\"background_tasks\":[${4:-}],\"session_crons\":[$2]"; }

repo() { # repo <dir>: a git project with one commit
  mkdir -p "$1" && git -C "$1" init -q &&
    git -C "$1" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
      commit -q --allow-empty -m init
}
fill() { printf '# Away mode: absence file\n\nBlocks: %s\n\n## Standing goes\n\nA go.\n' "${2:-none}" > "$STATE/$1/ready/away-mode.md"; }
# away <project dir> [Blocks value]: prepares, fills and turns on. Sets K.
away() { aw "$1" prepare; K="$(val key)"; fill "$K" "${2:-none}"; aw "$1" on "$K"; }

echo "=== off: nothing printed at any event, and nothing made ==="
repo "$tmp/p" || exit 1
silent "SessionStart" "$tmp/p" "$(START s1)"
silent "SubagentStart" "$tmp/p" "$SUB"
silent "PreToolUse AskUserQuestion" "$tmp/p" "$ASK"
silent "Stop, no heartbeat" "$tmp/p" "$(STOP s1 "")"
aw "$tmp/p" status
is "status: off" "$(val state)" off
is "status names the project" "$(val project)" "$tmp/p"
is "looking makes no state folder" "$([ -e "$STATE" ] && echo made)" ""

echo "=== prepare ==="
aw "$tmp/p" prepare
K="$(val key)"; R="$(val ready)"
is "the file to fill is there" "$([ -s "$R" ] && echo yes)" yes
is "outside the project" "$(git -C "$tmp/p" status --porcelain)$(ls -A "$tmp/p")" ".git"
is "nobody else can read it" "$(ls -ld "$STATE/$K" | cut -c1-10)" "drwx------"
silent "a file being prepared switches nothing on" "$tmp/p" "$(START s1)"
echo "- my own line" >> "$R"
aw "$tmp/p" prepare
is "prepare again keeps what was filled in" "$(tail -1 "$R")" "- my own line"
aw "$tmp/p" on "$K"
is "a file with the template's instructions in it does not go on" "$rc" 1
has "and says where the first one is" "instructions of the template, starting with line"
aw "$tmp/p" status
is "it is still off" "$(val state)" off
is "and named as ready" "$(val ready)" "$R"
sed -i.bak 's/these named branches only/this one branch only/' "$R"
grep -F 'this one branch only' "$R" > "$R.one"; mv "$R.one" "$R"; rm "$R.bak"
aw "$tmp/p" on "$K"
is "nor does one with half an instruction worked in" "$rc $(grep -c '\[list\]' "$R")" "1 1"
printf '# Away\n\nBlocks: none\n\n- [ ] a box, a [link](x) and [notes]\n' > "$R"
aw "$tmp/p" on "$K"
is "brackets of the human's own are no obstacle" "$rc" 0

echo "=== on ==="
aw "$tmp/p" status "$K"
is "status: on" "$(val state)" on
is "the absence file's path" "$(val file)" "$STATE/$K/current/away-mode.md"
is "the return list's path" "$(val return_list)" "$STATE/$K/current/return-list.md"
has "and the absence file itself" "a [link](x)"
is "since when, in UTC" "$(in_run "$(val since)")" yes
# The file goes away after it was found and before it is read: a cat that
# fails stands in for that moment.
mkdir -p "$tmp/nocat"; printf '#!/bin/bash\nexit 1\n' > "$tmp/nocat/cat"; chmod +x "$tmp/nocat/cat"
out="$(PATH="$tmp/nocat:$PATH" "$H" status "$K" 2>/dev/null </dev/null)"; rc=$?
is "a file that cannot be read is no answer, not an on" "$rc[$out]" "1[]"
aw / status "$K"
out="$(cat "$STATE/$K/current/return-list.md")"
has "the return list starts with the time it went on" "] ON"
aw "$tmp/p" on "$K"
is "on a second time is refused" "$rc" 1
aw "$tmp/p" prepare
is "and so is preparing another absence meanwhile" "$rc" 1
mkdir "$STATE/$K/ready"; printf 'Blocks: none\n' > "$STATE/$K/ready/away-mode.md"
aw "$tmp/p" on "$K"
is "a second prepared absence stays out of the one in force" "$rc $(ls "$STATE/$K/current" | grep -c ready)" "1 0"
rm -r "$STATE/$K/ready"
aw / status "$K"
is "a key answers from any directory" "$(val state)" on
mkdir -p "$STATE/empty-1/current"
aw / status empty-1
is "a folder with no absence file in it is off" "$(val state)" off
aw / status no-such-project-1
is "a folder that is gone is off" "$(val state) $rc" "off 0"
for bad in "../p" "a b" "-x" ".."; do
  aw / off "$bad"
  is "'$bad' is not a key" "$rc" 1
done
aw / bogus "$K"
is "nor is there any other command" "$rc" 1

echo "=== which project a directory is in ==="
key() { aw "$1" status; val key; }
mkdir -p "$tmp/p/deep/er"
is "a folder below it: the same project" "$(key "$tmp/p/deep/er")" "$K"
git -C "$tmp/p" worktree add -q "$tmp/p-wt" -b side 2>/dev/null
is "a worktree of it: the same project" "$(key "$tmp/p-wt")" "$K"
# A git from before 2.31 prints an option it does not know, and goes on.
mkdir -p "$tmp/oldgit"
printf '#!/bin/bash\na=(); for v in "$@"; do case "$v" in --path-format=*) echo "$v" ;; *) a+=("$v") ;; esac; done\nexec "%s" "${a[@]}"\n' "$(command -v git)" > "$tmp/oldgit/git"
chmod +x "$tmp/oldgit/git"
old() { (cd "$1" && PATH="$tmp/oldgit:$PATH" "$H" status </dev/null) | awk -F'\t' '$1 == "key" { print $2 }'; }
is "so with an older git, a folder below and a worktree" "$(old "$tmp/p/deep/er") $(old "$tmp/p-wt")" "$K $K"
git clone -q "$tmp/p" "$tmp/clone/p" 2>/dev/null
is "a clone of it: another project" "$([ "$(key "$tmp/clone/p")" != "$K" ] && echo other)" other
git clone -q --bare "$tmp/p" "$tmp/bare.git" 2>/dev/null
git -C "$tmp/bare.git" worktree add -q "$tmp/b1" -b b1 2>/dev/null
git -C "$tmp/bare.git" worktree add -q "$tmp/b2" -b b2 2>/dev/null
is "two worktrees of a bare repository: one project" "$([ -d "$tmp/b1" ] && key "$tmp/b1")" "$(key "$tmp/b2")"
out="$(cd "$tmp/clone/p" && GIT_DIR="$tmp/p/.git" GIT_WORK_TREE="$tmp/p" "$H" status </dev/null)"
is "a git variable in the environment changes nothing" "$(val state)" off
mkdir -p "$tmp/plain/sub" "$tmp/other/plain"
is "outside git the directory is the project" "$([ "$(key "$tmp/plain")" != "$(key "$tmp/plain/sub")" ] && echo own)" own
is "two of one name have two keys" "$([ "$(key "$tmp/plain")" != "$(key "$tmp/other/plain")" ] && echo own)" own
odd="$tmp/-it's \$HOME \`x\` \"d\" é"
mkdir -p "$odd"
away "$odd"
case "$K" in ''|-*|*[!A-Za-z0-9_-]*) flunk "a hostile name still gives a plain key" "($K)" ;; *) pass "a hostile name still gives a plain key" ;; esac
aw / status "$K"
is "that works as one" "$(val state)" on
echo /somewhere/else > "$STATE/$K/project"
silent "a folder that says it is another project's is not this one's" "$odd" "$(START s1)"
aw "$odd" prepare
is "nor is anything prepared in it" "$rc" 1
printf '%s\n' "$odd" > "$STATE/$K/project"
C="$(key "$tmp/clone/p")"
mkdir -p "$tmp/elsewhere/$C/current/joined"; printf 'Blocks: none\n' > "$tmp/elsewhere/$C/current/away-mode.md"
out="$(printf '%s' "$(START s1)" | AWAY_MODE_DIR="$tmp/elsewhere" CLAUDE_PROJECT_DIR="$tmp/clone/p" "$H")"
is "no variable moves the state folder" "$out" ""
run "$odd" "$ASK"
is "and in the hook" "$(json '.hookSpecificOutput.permissionDecision')" deny
# A file the repository brings, under any name, switches nothing on.
mkdir -p "$tmp/clone/p/.away-mode/current" "$tmp/clone/p/.local"
printf 'Blocks: none\n' | tee "$tmp/clone/p/.away-mode/current/away-mode.md" > "$tmp/clone/p/.local/away-mode.md"
silent "a file inside the project switches nothing on" "$tmp/clone/p" "$(START s1)"

echo "=== SessionStart prints the rules ==="
aw "$tmp/p" status; K="$(val key)"; BEAT="$(beat "$K")"
for source in startup resume clear compact fork; do
  run "$tmp/p" "$(ev SessionStart s1 ",\"source\":\"$source\"")"
  has "source $source" "AWAY MODE IS ON"
done
has "the absence file's path" "Absence file: $STATE/$K/current/away-mode.md"
has "how to ask" "~/.claude/hooks/away-mode.sh status $K"
has "where the record is and how to write it" "return-list.md, written with: ~/.claude/hooks/away-mode.sh note $K"
has "rule 1" "1. Never stop on a choice."
has "rule 9" "9. After a compaction or a restart"
has "what binds a sub-agent" "bound by rules 1, 3 and 4"
lacks "no block that was not declared" 'Block `'
lacks "and nothing went wrong" "away-mode hook:"
run "$tmp/p-wt" "$(START s2)"
has "in a worktree as well" "Absence file: $STATE/$K/current/away-mode.md"
run "$tmp/p/gone/since/then" "$(START s1)"
has "from a folder that a checkout has removed since" "Absence file: $STATE/$K/current/away-mode.md"
out="$(printf '%s' "$(START s1)" | (cd "$tmp/p" && "$H"))"
has "with no CLAUDE_PROJECT_DIR, the hook's own directory" "AWAY MODE IS ON"

echo "=== declared blocks ==="
B="$STATE/$K/current/away-mode.md"
blocks() { printf 'Blocks: %s\n' "$1" > "$B"; run "$tmp/p" "$(START s1)"; }
blocks "line, channel, ledger"
has "line" 'Block `line`'
has "channel" 'Block `channel`'
has "ledger" 'Block `ledger`'
has "the ledger is the record" "Record: the Director log"
lacks "and not the return list" "return-list.md"
chars="$(printf '%s' "$out" | wc -m | tr -d ' ')"
if [ "$chars" -lt 10000 ]; then pass "every block declared: $chars characters, under 10,000"
else flunk "every block declared: $chars characters, under 10,000"; fi
blocks "ledger"
lacks "one declared: not the others" 'Block `line`'
blocks "channel,bogus"
has "a name that is none of them is reported" "names something other than line, channel and ledger"
has "and the known one beside it still loads" 'Block `channel`'
blocks "* ../../etc/passwd"
lacks "a name is never read as a path" "root:"
lacks "nor expanded" "deep"
blocks "$(yes 'line, channel, ledger,' | head -n 2000 | tr '\n' ' ')"
if [ "${#out}" -lt 10000 ]; then pass "a block named again and again is printed once"; else flunk "a block named again and again is printed once" "(${#out})"; fi
lacks "and is no unknown name" "names something other"
blocks "none"

echo "=== several sessions, one absence ==="
aw / rules "$K"
has "a session can ask for the rules before its first turn ends" "9. After a compaction or a restart"
run "$tmp/p" "$(STOP late "$BEAT" false "$TASK")"
is "a session already running gets the rules at its turn end" "$(json '.decision')" block
out="$(json '.reason')"
has "all of them" "9. After a compaction or a restart"
lacks "one that has its heartbeat is not asked for another" "Arm the heartbeat"
silent "once: its next turn ends as usual" "$tmp/p" "$(STOP late "$BEAT")"
run "$tmp/p" "$(STOP late2 "" true)"
is "another stop hook having blocked first does not skip it" "$(json '.decision')" block
has "one that has none is told to arm it, with the key" "It has to start with: AWAY HEARTBEAT $K, armed"
silent "and that ends there" "$tmp/p" "$(STOP late2 "" true)"
silent "a session that started with the rules is not told again" "$tmp/p" "$(STOP s1 "$BEAT")"
run "$tmp/p-wt" "$(STOP late3 "$BEAT")"
is "a session in a worktree joins the same way" "$(json '.decision')" block
is "each one leaves its mark in the absence" "$(ls "$STATE/$K/current/joined" | tr '\n' ' ')" "late late2 late3 s1 s2 "
mv "$STATE/$K/current/joined" "$tmp/marks"
silent "with nowhere to leave a mark nothing is said" "$tmp/p" "$(STOP late5 "")"
is "and no folder is made for it" "$([ -e "$STATE/$K/current/joined" ] && echo made)" ""
mv "$tmp/marks" "$STATE/$K/current/joined"
run "$tmp/p" "$(STOP '../../x' "")"
is "a session id of another form makes no file" "$(find "$STATE" "$tmp/p" -name x | wc -l | tr -d ' ')" 0

echo "=== a turn end with no heartbeat is held once ==="
run "$tmp/p" "$(STOP s1 "")"
is "none: blocked" "$(json '.decision')" block
has "and says why" "this session has no heartbeat"
silent "the second stop goes through" "$tmp/p" "$(STOP s1 "" true)"
run "$tmp/p" "$(STOP s1 "$OTHER" false "$TASK")"
is "another timer and a background task are no heartbeat" "$(json '.decision')" block
run "$tmp/p" "$(STOP s1 "$(printf '%s' "$BEAT" | sed 's/"recurring":true/"recurring":false/')")"
is "nor is a one-shot timer with the heartbeat's prompt" "$(json '.decision')" block
run "$tmp/p" "$(STOP s1 "$(beat other-1)")"
is "nor is another project's heartbeat, or one with a wrong key" "$(json '.decision')" block
run "$tmp/p" "$(STOP s1 "$(beat "${K}0")")"
is "or with one that only starts the same" "$(json '.decision')" block
silent "a heartbeat among other timers is one" "$tmp/p" "$(STOP s1 "$OTHER,$BEAT")"
silent "no list of timers: no block" "$tmp/p" "$(ev Stop s1 ',"stop_hook_active":false')"
silent "a list that is null: no block" "$tmp/p" "$(ev Stop s1 ',"stop_hook_active":false,"session_crons":null')"

echo "=== a headless run is asked for no heartbeat ==="
export CLAUDE_CODE_ENTRYPOINT=sdk-cli
run "$tmp/p" "$(START p1)"
has "it gets the rules" "1. Never stop on a choice."
has "and is told that the heartbeat is not for it" "This is a headless run (claude -p)"
silent "its turn ends without one" "$tmp/p" "$(STOP p1 "")"
run "$tmp/p" "$(ev PreToolUse p1 ',"tool_name":"AskUserQuestion"')"
is "the question tool is denied to it all the same" "$(json '.hookSpecificOutput.permissionDecision')" deny
run "$tmp/p" "$(STOP p2 "")"
is "one already running when away mode went on gets the rules" "$(json '.decision')" block
out="$(json '.reason')"
has "with the same word on the heartbeat" "This is a headless run (claude -p)"
lacks "and is not told to arm one" "Arm the heartbeat"
silent "once" "$tmp/p" "$(STOP p2 "")"
blocks "line, channel, ledger"
if [ "${#out}" -lt 10000 ]; then pass "every block and that word: ${#out} characters, under 10,000"
else flunk "every block and that word: ${#out} characters, under 10,000"; fi
blocks "none"
# cli is a session at a terminal or in the background, sdk-ts an app's.
for entry in cli sdk-ts sdk-cli-x ""; do
  export CLAUDE_CODE_ENTRYPOINT="$entry"
  run "$tmp/p" "$(STOP s1 "")"
  is "entry point '$entry': asked for a heartbeat" "$(json '.decision')" block
  run "$tmp/p" "$(START s1)"
  lacks "entry point '$entry': no word on headless runs" "headless"
done
unset CLAUDE_CODE_ENTRYPOINT

echo "=== the question tool and plan mode are denied ==="
for tool in AskUserQuestion EnterPlanMode ExitPlanMode; do
  run "$tmp/p" "$(ev PreToolUse s1 ",\"tool_name\":\"$tool\",\"tool_input\":{}")"
  is "$tool" "$(json '.hookSpecificOutput.permissionDecision')" deny
done
out="$(json '.hookSpecificOutput.permissionDecisionReason')"
has "the reason names rule 2" "Rule 2:"
has "and rule 3" "Rule 3:"
has "and says when a go reaches the risk line" "only under a go that names that very action"
silent "another tool is left alone" "$tmp/p" "$(ev PreToolUse s1 ',"tool_name":"Bash","tool_input":{"command":"echo \"tool_name\":\"AskUserQuestion\""}')"
run "$tmp/p" "$(ev PreToolUse s1 ',"agent_id":"a1","tool_name":"ExitPlanMode","tool_input":{}')"
out="$(json '.hookSpecificOutput.permissionDecisionReason')"
has "a sub-agent is told to report" "You are a sub-agent"
lacks "and not to write the record" "AWAY DEFAULT"
run "$tmp/p" "$SUB"
is "the sub-agent rules come as context" "$(json '.hookSpecificOutput.hookEventName')" SubagentStart
out="$(json '.hookSpecificOutput.additionalContext')"
has "its rule 3" "3. Your work order is your limit."

echo "=== input this script does not act on ==="
silent "another event" "$tmp/p" "$(ev PostToolUse s1 ',"tool_name":"AskUserQuestion"')"
silent "not JSON" "$tmp/p" "not json at all"
silent "not an object" "$tmp/p" '["SessionStart"]'
silent "nothing" "$tmp/p" ""

echo "=== note ==="
note() { out="$(printf '%s' "$2" | "$H" note "$1" 2>&1)"; rc=$?; }
L="$STATE/$K/current/return-list.md"
note "$K" "AWAY DEFAULT (hub): took \$5 and \`x\`, it's \"fine\". Undo: none."
is "an entry is added" "$rc" 0
name="$(printf '%s' "$out" | sed 's/^added \[\(.*\)\] to .*$/\1/')"
is "under the name it printed, word for word" "$(grep -c -F "[$name] AWAY DEFAULT (hub): took \$5 and \`x\`, it's \"fine\". Undo: none." "$L")" 1
note "$K" ""
is "an empty entry is refused" "$rc" 1
long="$(head -c 29000 /dev/zero | tr '\0' 'z')"
for round in 1 2 3 4; do
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do printf 'FOR THE RETURN (s%s): %s' "$i" "$long" | "$H" note "$K" >/dev/null 2>&1 & done
  wait
done
is "twelve sessions writing at once, four times: all entries whole" "$(sed -n 's/^\[[^]]*\] FOR THE RETURN (s[0-9]*): \(z*\)$/\1/p' "$L" | awk 'length($0) == 29000' | wc -l | tr -d ' ')" 48
is "each under a name of its own" "$(grep -o '^\[[^]]*#[0-9]*\]' "$L" | sort | uniq -d | wc -l | tr -d ' ')" 0
note "$K" "$long$long"
is "an entry too long to go in whole is refused" "$rc" 1
is "and nothing else is left in the folder" "$(ls "$STATE/$K/current" | tr '\n' ' ')" "away-mode.md joined return-list.md "

echo "=== off ==="
aw / off "$K"
is "off" "$rc" 0
E="$(printf '%s' "$out" | sed 's/^.*kept in //')"
is "the absence is kept whole" "$([ -s "$E/away-mode.md" ] && grep -c 'AWAY DEFAULT' "$E/return-list.md")" 1
is "with the time it ended" "$(grep -c '\] OFF$' "$E/return-list.md")" 1
named="$(basename "$E" | sed -E 's/^ended-(.*T..)(..)(..Z)-[0-9]+$/\1:\2:\3/')"
is "in a folder named by the time in UTC, which sorts" "$(in_run "$named")" yes
aw "$tmp/p" status
is "status: off" "$(val state)" off
is "the return list is still named" "$(val return_list)" "$E/return-list.md"
silent "the hook is silent again" "$tmp/p" "$(STOP late4 "")"
aw / rules "$K"
is "there are no rules to ask for" "$out" "away mode is off for this project"
silent "for the question tool too" "$tmp/p" "$ASK"
aw / off "$K"
is "off a second time does no harm" "$rc $(ls -d "$STATE/$K"/ended-* | wc -l | tr -d ' ')" "0 1"
note "$K" "VERDICT on $name: keep."
is "a verdict after the off goes to that absence" "$(grep -c '\] VERDICT on' "$E/return-list.md")" 1
away "$tmp/p"
is "another absence starts with a list of its own" "$(grep -c -E 'AWAY DEFAULT|VERDICT' "$L")" 0
is "and with no session joined" "$(ls "$STATE/$K/current/joined" 2>/dev/null | wc -l | tr -d ' ')" 0
note "$K" "AWAY DEFAULT: second."
is "entries go to the one in force" "$(grep -c second "$L") $(grep -c second "$E/return-list.md")" "1 0"
aw / note no-absence-1
is "no absence at all: no entry" "$rc" 1

# Several sessions told at once: one absence, one end. Eight rounds, since
# this is about what falls between two steps.
got=""
for round in 1 2 3 4 5 6 7 8; do
  aw / off "$K"; aw "$tmp/p" prepare; fill "$K"
  for i in 1 2 3 4 5 6; do "$H" on "$K" >/dev/null 2>&1 </dev/null & done; wait
  got="$got$("$H" status "$K" </dev/null | head -1 | cut -f2)$(grep -c '\] ON ' "$L")$(ls "$STATE/$K" | grep -c ready)$(ls "$STATE/$K/current" | grep -c ready) "
done
is "six at once: it is on, once" "$got" "on100 on100 on100 on100 on100 on100 on100 on100 "
# Entries that are being written while an off renames the folder.
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do printf 'AWAY DEFAULT (s%s): %s' "$i" "$long" | "$H" note "$K" >/dev/null 2>&1 & done
"$H" off "$K" >/dev/null 2>&1 </dev/null; wait
is "an off among twelve entries: none is lost" "$(cat "$STATE/$K"/ended-*/return-list.md | grep -c 'AWAY DEFAULT (s') $(ls "$STATE/$K"/ended-*/ | grep -c '^part')" "12 0"
away "$tmp/p"
n="$(ls -d "$STATE/$K"/ended-* | wc -l | tr -d ' ')"
for i in 1 2 3 4 5 6; do "$H" off "$K" >/dev/null 2>&1 </dev/null & done; wait
is "six at once: it is off, once" "$("$H" status "$K" </dev/null | head -1) $(( $(ls -d "$STATE/$K"/ended-* | wc -l) - n ))" "state"$'\t'"off 1"

echo "=== something is missing ==="
away "$tmp/p"
mkdir -p "$tmp/bin"
for tool in cat grep dirname basename readlink git cksum tr cut date head tail sed awk; do ln -s "$(command -v "$tool")" "$tmp/bin/$tool"; done
out="$(printf '%s' "$(START s9)" | PATH="$tmp/bin" CLAUDE_PROJECT_DIR="$tmp/p" "$H" 2>/dev/null)"; rc=$?
has "without jq it says that nothing is guarded" "jq was not found, so the away rules were NOT loaded"
is "and does not fail the session" "$rc" 0
mkdir -p "$tmp/alone/hooks" "$tmp/alone/away-mode/rules"
cp "$H" "$tmp/alone/hooks/away-mode.sh"
out="$(printf '%s' "$(START s9)" | CLAUDE_PROJECT_DIR="$tmp/p" "$tmp/alone/hooks/away-mode.sh" 2>/dev/null)"
has "without its rules it says so" "away-mode hook: the rules were not found"
for f in core subagent; do printf 'x\n' > "$tmp/alone/away-mode/rules/$f.md"; done
: > "$tmp/alone/away-mode/rules/line.md"
printf 'Blocks: line\n' > "$STATE/$K/current/away-mode.md"
out="$(printf '%s' "$(START s9)" | CLAUDE_PROJECT_DIR="$tmp/p" "$tmp/alone/hooks/away-mode.sh" 2>/dev/null)"
has "and so it does for a declared block" 'the rules file of the `line` block is missing'
out="$(cd "$tmp/plain" && "$tmp/alone/hooks/away-mode.sh" prepare 2>&1 </dev/null)"
has "without the template there is no preparing" "the template was not found"
(cd "$tmp/plain" && "$H" prepare </dev/null >/dev/null)
out="$("$tmp/alone/hooks/away-mode.sh" on "$(key "$tmp/plain")" 2>&1 </dev/null)"
has "nor any turning on, since nothing could be checked" "the template was not found"
mkdir -p "$tmp/home/hooks"
ln -s "$H" "$tmp/home/hooks/away-mode.sh"
printf 'Blocks: none\n' > "$STATE/$K/current/away-mode.md"
out="$(printf '%s' "$(START s9)" | CLAUDE_PROJECT_DIR="$tmp/p" "$tmp/home/hooks/away-mode.sh")"
has "reached through a link, as bin/install leaves it" "1. Never stop on a choice."

echo "=== the settings entries bin/doctor reports ==="
# bin/doctor reads the user settings file through trim/compact-point.js. An
# entry counts only when its matcher lets through all the hook is there for.
CP="$dir/../trim/compact-point.js"
if command -v node >/dev/null 2>&1 && [ -r "$CP" ]; then
  mkdir -p "$tmp/cfg"
  fact() { CLAUDE_CONFIG_DIR="$tmp/cfg" node "$CP" --doctor | awk -F'\t' -v k="$1" '$1 == k { print $2 }'; }
  cfg() { printf '%s' "$1" > "$tmp/cfg/settings.json"; }
  E='"hooks":[{"type":"command","command":"'\''/Users/you/.claude/hooks/away-mode.sh'\''"}]'
  cfg "{\"hooks\":{\"SessionStart\":[{$E}],\"SubagentStart\":[{$E}],\"PreToolUse\":[{\"matcher\":\"AskUserQuestion|EnterPlanMode|ExitPlanMode\",$E}],\"Stop\":[{$E}]}}"
  is "the four entries as SETUP gives them" "$(fact away_hooks)" "SessionStart, SubagentStart, PreToolUse, Stop"
  is "nothing missing" "$(fact away_missing)$(fact away_gaps)" ""
  is "the permission key, unset" "$(fact deny_prompting)" 0
  cfg '{"permissions":{"denyInsteadOfPrompting":true}}'
  is "no entry at all" "$(fact away_missing)" "SessionStart, SubagentStart, PreToolUse, Stop"
  is "the permission key, on" "$(fact deny_prompting)" 1
  cfg "{\"hooks\":{\"SessionStart\":[{\"matcher\":\"startup|resume\",$E}],\"PreToolUse\":[{\"matcher\":\"AskUserQuestion\",$E}],\"Stop\":[{$E}]}}"
  is "a matcher that leaves a source or a tool out is a gap" "$(fact away_gaps)" \
    "the SessionStart matcher leaves out clear, compact, fork; the PreToolUse matcher leaves out EnterPlanMode, ExitPlanMode"
  is "and such an entry does not count as in place" "$(fact away_hooks)" "Stop"
  is "an entry that is not there is missing" "$(fact away_missing)" "SubagentStart"
  cfg "{\"hooks\":{\"SubagentStart\":[{\"matcher\":\"Explore\",$E}],\"PreToolUse\":[{\"matcher\":\"^(AskUserQuestion|E.*PlanMode)\$\",$E}],\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"/x/not-away-mode.sh\"}]}]}}"
  is "a regular expression that covers the three tools" "$(fact away_hooks)" "PreToolUse"
  is "a sub-agent matcher that names one agent type is a gap" "$(fact away_gaps)" "the SubagentStart entry has a matcher, and this check cannot show that it lets every sub-agent through"
  is "another file with a longer name is not the hook" "$(fact away_missing)" "SessionStart, Stop"
  FOUR="\"SessionStart\":[{$E}],\"SubagentStart\":[{\"matcher\":\".*\",$E}],\"PreToolUse\":[{\"matcher\":\"AskUserQuestion|EnterPlanMode|ExitPlanMode\",$E}],\"Stop\":[{$E}]"
  cfg "{\"hooks\":{$FOUR}}"
  is "a sub-agent matcher that lets every type through counts" "$(fact away_hooks)" "SessionStart, SubagentStart, PreToolUse, Stop"
  cfg "{\"disableAllHooks\":true,\"hooks\":{$FOUR}}"
  is "with every hook switched off, the switch is a gap" "$(fact away_gaps)" "disableAllHooks is on in this file, which turns hooks off unless a setting that takes precedence says otherwise"
  A='"hooks":[{"type":"command","async":true,"command":"/Users/you/.claude/hooks/away-mode.sh"}]'
  I='"hooks":[{"type":"command","if":"Bash","command":"/Users/you/.claude/hooks/away-mode.sh"}]'
  N='"hooks":[{"command":"/Users/you/.claude/hooks/away-mode.sh"}]'
  cfg "{\"hooks\":{\"SessionStart\":[{$N}],\"PreToolUse\":[{\"matcher\":\"AskUserQuestion|EnterPlanMode|ExitPlanMode\",$I}],\"Stop\":[{$A}]}}"
  is "an async handler, one with a condition, one with no type: none guards" "$(fact away_hooks)" ""
  is "each is a gap, not a missing entry" "$(fact away_missing)" "SubagentStart"
  case "$(fact away_gaps)" in
    *"the SessionStart entry names the hook in a handler"*"the PreToolUse entry names the hook"*"the Stop entry names the hook"*) pass "and each is named" ;;
    *) flunk "and each is named" "($(fact away_gaps))" ;;
  esac
  P=/Users/you/.claude/hooks/away-mode.sh
  stop() { cfg "{\"hooks\":{\"Stop\":[{\"hooks\":[$1]}]}}"; }
  stop "{\"type\":\"command\",\"asyncRewake\":true,\"command\":\"$P\"}"
  is "a handler that runs in the background does not guard" "$(fact away_hooks)" ""
  stop "{\"type\":\"command\",\"someNewField\":1,\"command\":\"$P\"}"
  is "nor one with a field this check does not know" "$(fact away_hooks)" ""
  stop "{\"type\":\"command\",\"once\":true,\"async\":false,\"asyncRewake\":false,\"command\":\"$P\"}"
  is "once, and the background fields set to false, change nothing" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"timeout\":30,\"statusMessage\":\"x\",\"command\":\"$P\"}"
  is "a timeout and a status message leave it a guard" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"\\\"/Users/Some One/.claude/hooks/away-mode.sh\\\"\"}"
  is "a quoted path with a space in it names the hook" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"/bin/bash\",\"args\":[\"-c\",\"$P\"]}"
  is "so does the exec form through bash -c" "$(fact away_hooks)" "Stop"
  cfg '{"hooks":{"Stop":[{"hooks":[null, 7, {"type":"command"}]}],"PreCompact":[{"hooks":[null]}]}}'
  is "handlers that are not handlers do not stop the reader" "$(fact away_missing)" "SessionStart, SubagentStart, PreToolUse, Stop"
  is "and the other facts still come out" "$(fact precompact_hook)" 0
  stop "{\"type\":\"command\",\"command\":\"tee -a /x/in | $P | tee -a /x/out\"}"
  is "the hook in a pipe counts" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"$P|tee -a /x/out\"}"
  is "so does the hook right before a pipe, with no space" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"$P;\"}"
  is "and right before a semicolon" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"$P>/dev/null\"}"
  is "and right before a redirection" "$(fact away_hooks)" "Stop"
  cfg '{"hooks":{"PreCompact":[{"hooks":[{"type":"command","command":"/Users/you/.claude/hooks/pre-compact.sh>/dev/null"}]}]}}'
  is "the PreCompact row reads a name the same way" "$(fact precompact_hook)" 1
  stop "{\"type\":\"command\",\"command\":\"/bin/bash\",\"args\":[\"$P\"]}"
  is "the exec form with a shell in front counts" "$(fact away_hooks)" "Stop"
  stop "{\"type\":\"command\",\"command\":\"$P\",\"args\":[]}"
  is "the exec form with the hook as the command counts" "$(fact away_hooks)" "Stop"
  cfg "{\"hooks\":{\"SubagentStart\":[{\"matcher\":\"general-purpose|Explore|Plan\",$E}]}}"
  is "a list of agent types is not every sub-agent" "$(fact away_hooks)" ""
  cfg "{\"hooks\":{\"SubagentStart\":[{\"matcher\":\"^(?!foo\$).*\",$E}]}}"
  is "nor is a pattern with an exception" "$(fact away_hooks)" ""
else
  echo "(skipped: needs node and trim/compact-point.js beside the hooks folder)"
fi

echo "=== the usage reading ==="
U="$STATE/usage"; t="$(date +%s)"
usage() { printf "$1" > "$U"; aw "$tmp/meter" status; }
mkdir "$tmp/meter"; rm -f "$U"; aw "$tmp/meter" status
is "no reading: not known, and no error" "$(printf '%s\n' "$out" | cut -f1 | tr '\n' ' ')$(val usage)" "state key project usage not known"
usage "seven_day\t12\t$((t + 500000))\t$((t - 250))\n"
is "a window, its reset and the reading's age" "$(val usage)" "seven_day: 12% used, resets in 5 days, read 4 min ago"
usage "five_hour\t80.4\t$((t + 7300))\t$((t - 7300))\nseven_day\t9\t$((t + 100000))\t$t\n"
is "both windows, one line each" "$(val usage)" "five_hour: 80.4% used, resets in 2 h, read 2 h ago
seven_day: 9% used, resets in 27 h, read 0 min ago"
usage "seven_day\t97\t$((t - 600))\t$((t - 9000))\n"
is "a window that has reset gives no number" "$(val usage)" "seven_day: reset 10 min ago, not read since"
usage "seven_day\t12\t$((t + 500000))\t$((t + 900))\n"
is "a time read that lies ahead has no age" "$(val usage)" "seven_day: 12% used, resets in 5 days, read 0 min ago"
usage "seven_day\t12 or so\t$((t + 500000))\t$t\nother\t5\t$((t + 500000))\t$t\nstate\ton\nseven_day\t1\t99999999999999999999\t$t\nseven_day\t1\ta[\$(touch $tmp/ran)]\t$t\n"
is "a line that is no reading is not printed" "$(val usage)$(val state)" "not knownoff"
is "nor run" "$(ls "$tmp/ran" 2>/dev/null)" ""
aw "$tmp/meter" prepare; M="$(val key)"; aw "$tmp/meter" status
is "a preparation shows it too" "$(val usage)" "not known"
echo "Blocks: none" > "$STATE/$M/ready/away-mode.md"; aw / on "$M"; aw / status "$M"
is "while on, it comes before the absence file" "$(printf '%s\n' "$out" | sed '/^$/,$d' | cut -f1 | tail -1)" usage
aw / off "$M"
run "$tmp/meter" "$(START s1)"
is "the file is no absence: the hook stays silent" "$rc$out" 0
if command -v node >/dev/null 2>&1 && [ -r "$dir/../trim/statusline.js" ]; then
  rm -f "$U"
  printf '{"session_id":"s1","context_window":{"remaining_percentage":50},"cost":{"total_api_duration_ms":9},"rate_limits":{"seven_day":{"used_percentage":33,"resets_at":%s}}}' "$((t + 500000))" | TMPDIR="$tmp" node "$dir/../trim/statusline.js" >/dev/null 2>&1
  aw "$tmp/meter" status
  is "what the status line writes, status reads" "$(val usage)" "seven_day: 33% used, resets in 5 days, read 0 min ago"
else
  echo "(skipped: needs node and trim/statusline.js beside the hooks folder)"
fi
rm -f "$U"

echo
if [ "$fail" -gt 0 ]; then echo "$fail case(s) failed"; exit 1; fi
echo "all cases passed"
