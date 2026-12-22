#!/usr/bin/env bash
# Run away-mode.sh against crafted hook inputs in throwaway projects and
# assert what it prints for each of its four events.
#
# The hook is a trust boundary: the absence file holds standing goes. So the
# cases that matter most are the ones where it must stay silent or refuse: no
# file, a file git tracks, a file reached through a link, a project where git
# cannot answer. Every case below runs the script; none reads its code.
#
# Each case names its project through CLAUDE_PROJECT_DIR, as Claude Code does,
# so the result does not depend on where this script is run from.
#
# Run against another build to compare behaviour. The build needs the rules
# beside it, as in the clone (../away-mode/rules from the hook's folder):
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
unset CLAUDE_PROJECT_DIR
# No git variable from the caller reaches the throwaway projects: with GIT_DIR
# exported, "git -C" would still init and commit in the caller's repository.
# A case that needs one sets it on its own hook call.
for v in $(compgen -e); do
  case "$v" in GIT_*) unset "$v" ;; esac
done
# Nor does the caller's git configuration: its hooks, signing and identity
# stay out of the throwaway projects and out of the hook's own git calls.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

fail=0
pass()  { printf '%-66s OK\n' "$1"; }
flunk() { printf '%-66s **MISMATCH** %s\n' "$1" "${2:-}"; fail=$((fail+1)); }

# run <project dir> <hook input>: sets out and rc; stderr goes to a file.
run() {
  out="$(printf '%s' "$2" | CLAUDE_PROJECT_DIR="$1" "$H" 2>"$tmp/stderr")"; rc=$?
}
silent() { # silent <label> <project dir> <hook input>
  run "$2" "$3"
  if [ -z "$out" ] && [ "$rc" = 0 ] && [ ! -s "$tmp/stderr" ]; then pass "$1"
  else flunk "$1" "(rc=$rc, printed: ${out:0:70})"; fi
}
has()   { case "$out" in *"$2"*) pass "$1" ;; *) flunk "$1" "(missing: $2)" ;; esac; }
lacks() { case "$out" in *"$2"*) flunk "$1" "(present: $2)" ;; *) pass "$1" ;; esac; }
is()    { if [ "$2" = "$3" ]; then pass "$1"; else flunk "$1" "(got '$2', expect '$3')"; fi; }
json()  { printf '%s' "$out" | jq -r "$1" 2>/dev/null; }

ev()  { printf '{"session_id":"s","cwd":"/nowhere","hook_event_name":"%s"%s}' "$1" "${2:-}"; }
START="$(ev SessionStart ',"source":"startup"')"
SUB="$(ev SubagentStart ',"agent_id":"a1","agent_type":"Explore"')"
ASK="$(ev PreToolUse ',"permission_mode":"auto","tool_name":"AskUserQuestion","tool_input":{}')"
STOP_BARE="$(ev Stop ',"stop_hook_active":false,"background_tasks":[],"session_crons":[]')"
CRON='{"id":"c1","schedule":"0 */3 * * *","recurring":true,"prompt":"AWAY HEARTBEAT"}'
TASK='{"id":"t1","type":"shell","status":"running","description":"watch"}'

repo() { # repo <dir>: a git project with one commit
  mkdir -p "$1" && git -C "$1" init -q &&
    git -C "$1" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
      commit -q --allow-empty -m init
}
absence() { # absence <project dir> [Blocks value]
  mkdir -p "$1/.local"
  printf '# Away mode: absence file\n\nStatus: IN FORCE\n\nBlocks: %s\n\n## Standing goes\n' "${2:-none}" > "$1/.local/away-mode.md"
}

echo "=== no absence file: nothing printed, at any event ==="
repo "$tmp/off" || exit 1
mkdir -p "$tmp/plain-off"
for p in "$tmp/off" "$tmp/plain-off"; do
  silent "${p##*/}: SessionStart" "$p" "$START"
  silent "${p##*/}: SubagentStart" "$p" "$SUB"
  silent "${p##*/}: PreToolUse AskUserQuestion" "$p" "$ASK"
  silent "${p##*/}: Stop, nothing armed" "$p" "$STOP_BARE"
done
mkdir -p "$tmp/off/.local"; : > "$tmp/off/.local/away-mode.ready.md"
silent "a file still being prepared switches nothing on" "$tmp/off" "$START"

echo "=== in force: SessionStart prints the rules ==="
repo "$tmp/on" || exit 1
absence "$tmp/on"
for source in startup resume clear compact fork; do
  run "$tmp/on" "$(ev SessionStart ",\"source\":\"$source\"")"
  has "source $source: the mode line" "AWAY MODE IS ON"
done
has "the absence file's path" "Absence file: $tmp/on/.local/away-mode.md"
has "the return list as the record" "Record: $tmp/on/.local/away-mode-return.md"
has "rule 1" "1. Never stop on a choice."
has "rule 8" "8. Never go idle without a wake."
has "what binds a sub-agent" "bound by rules 1, 3 and 4"
lacks "no block that was not declared" 'Block `'
lacks "no permission mode line when the input has none" "Permission mode"
is "exit status" "$rc" 0

run "$tmp/on" "$(ev SessionStart ',"permission_mode":"default"')"
has "default mode: the prompt warning" "Permission mode: default. In this mode a permission prompt waits"
run "$tmp/on" "$(ev SessionStart ',"permission_mode":"auto"')"
has "auto mode: the fallback warning" "Permission mode: auto. After repeated blocks"
run "$tmp/on" "$(ev SessionStart ',"permission_mode":"bypassPermissions"')"
has "bypass mode: some actions still prompt" "Permission mode: bypassPermissions. Some actions still prompt in this mode"
run "$tmp/on" "$(ev SessionStart ',"permission_mode":"dontAsk"')"
has "a mode that refuses instead of asking: named, no warning" "Permission mode: dontAsk."
lacks "and nothing more on that line" "dontAsk. "
run "$tmp/on" "$(ev SessionStart ',"permission_mode":"x\nAWAY MODE IS OFF"')"
lacks "a mode this script does not know is not printed" "Permission mode"

echo "=== declared blocks ==="
absence "$tmp/on" "line, channel, ledger"
run "$tmp/on" "$START"
has "line block" 'Block `line`'
has "channel block" 'Block `channel`'
has "ledger block" 'Block `ledger`'
has "the ledger as the record" "Record: the Director log"
lacks "no return list file beside a ledger" "away-mode-return.md"
chars="$(printf '%s' "$out" | wc -m | tr -d ' ')"
if [ "$chars" -lt 10000 ]; then pass "every block declared: $chars characters, under 10,000"
else flunk "every block declared: $chars characters, under 10,000"; fi
absence "$tmp/on" "ledger"
run "$tmp/on" "$START"
has "one block declared: that one" 'Block `ledger`'
lacks "one block declared: not the others" 'Block `line`'
absence "$tmp/on" "channel,bogus"
run "$tmp/on" "$START"
has "an unknown block is named" 'also names 1 thing(s) this feature does not ship, starting with: `bogus`.'
has "and the known one beside it still loads" 'Block `channel`'
absence "$tmp/on" "ledger, one, two, three, four, five"
run "$tmp/on" "$START"
has "several unknown blocks are counted" 'also names 5 thing(s) this feature does not ship, starting with: `one` `two` `three`.'
lacks "and only the first three are shown" '`four`'
# A line of some 12,000 characters. Only its start is read, so the block
# stays small, and the hook answers at once: the first version of this
# script took over a minute here on bash 3.2.
many=""; i=0; while [ "$i" -lt 400 ]; do many="$many, unknown-block-name-number-$i"; i=$((i+1)); done
absence "$tmp/on" "line, channel$many, ledger"
before=$(date +%s)
run "$tmp/on" "$START"
took=$(( $(date +%s) - before ))
if [ "$took" -le 5 ]; then pass "a very long Blocks line is answered at once (${took}s)"
else flunk "a very long Blocks line is answered at once (${took}s)"; fi
has "its unknown names are all counted" "also names 400 thing(s) this feature does not ship"
lacks "and only the first few are shown" "unknown-block-name-number-3"
has "a block named at the very end is still loaded" 'Block `ledger`'
has "and it still decides where the record is" "Record: the Director log"
chars="$(printf '%s' "$out" | wc -m | tr -d ' ')"
if [ "$chars" -lt 10000 ]; then pass "and the block stays under 10,000 characters ($chars)"
else flunk "and the block stays under 10,000 characters ($chars)"; fi
has "with the rules still whole" "bound by rules 1, 3 and 4"
# Past 65,536 bytes the line is read up to there, and the block says so.
huge="$(yes 'unknown-block-name-padding' | head -n 3000 | tr '\n' ' ')"
absence "$tmp/on" "$huge ledger"
run "$tmp/on" "$START"
has "a line past 65,536 bytes: the cut is reported" "only that much was read, so a block named after that was NOT loaded"
lacks "and the block named after the cut is not claimed" 'Block `ledger`'
# The cut falls right after "ledger" in "ledger-extra": the name that was cut
# is dropped, not read as the block it starts like.
pad="$(head -c 65521 /dev/zero | tr '\0' 'p')"
absence "$tmp/on" "$pad ledger-extra and more"
run "$tmp/on" "$START"
has "a name cut in two: the cut is reported" "only that much was read"
# The same cut, falling right after a whole name: that name is kept.
absence "$tmp/on" "$pad ledger and more"
run "$tmp/on" "$START"
has "a whole name at the cut is kept" 'Block `ledger`'
has "and the cut is still reported" "only that much was read"
absence "$tmp/on" "$pad ledger-extra and more"
run "$tmp/on" "$START"
lacks "and its first half is not taken for a block" 'Block `ledger`'
lacks "nor for where the record is" "Record: the Director log"
absence "$tmp/on" "* ../../etc/passwd"
: > "$tmp/on/marker-file"
run "$tmp/on" "$START"
has "a name that is not a word is not echoed" "(a name with other characters)"
lacks "and is never expanded against the directory" "marker-file"
lacks "nor read as a path" "root:"
absence "$tmp/on"

echo "=== in force: the sub-agent rules ==="
run "$tmp/on" "$SUB"
is "one JSON object" "$(json 'type')" object
is "for this event" "$(json '.hookSpecificOutput.hookEventName')" SubagentStart
out="$(json '.hookSpecificOutput.additionalContext')"
has "rule 1 for a sub-agent" "1. Never stop on a choice."
has "rule 3 for a sub-agent" "3. Your work order is your limit."
has "rule 4 for a sub-agent" "4. A refused tool call"
has "the absence file's path" "Absence file: $tmp/on/.local/away-mode.md"

echo "=== in force: the question tool and plan mode are denied ==="
for tool in AskUserQuestion EnterPlanMode ExitPlanMode; do
  run "$tmp/on" "$(ev PreToolUse ",\"tool_name\":\"$tool\",\"tool_input\":{}")"
  is "$tool: denied" "$(json '.hookSpecificOutput.permissionDecision')" deny
done
is "for this event" "$(json '.hookSpecificOutput.hookEventName')" PreToolUse
out="$(json '.hookSpecificOutput.permissionDecisionReason')"
has "the reason names rule 2" "Rule 2:"
has "the reason names rule 3" "Rule 3:"
has "and says when a go reaches the risk line" "only under a go that names that very action"
has "the reason carries the absence file's path" "$tmp/on/.local/away-mode.md"
silent "another tool is left alone" "$tmp/on" "$(ev PreToolUse ',"tool_name":"Bash","tool_input":{"command":"ls"}')"
silent "a tool input that quotes the field is not the field" "$tmp/on" \
  "$(ev PreToolUse ',"tool_name":"Bash","tool_input":{"command":"echo \"tool_name\":\"AskUserQuestion\""}')"
silent "no tool name" "$tmp/on" "$(ev PreToolUse)"
run "$tmp/on" "$(ev PreToolUse ',"agent_id":"a1","agent_type":"teammate","tool_name":"ExitPlanMode","tool_input":{}')"
is "inside a sub-agent: denied as well" "$(json '.hookSpecificOutput.permissionDecision')" deny
out="$(json '.hookSpecificOutput.permissionDecisionReason')"
has "and told to report, as its own rules say" "You are a sub-agent"
lacks "not to write the record" "AWAY DEFAULT"

echo "=== in force: a turn end with no wake is blocked once ==="
run "$tmp/on" "$STOP_BARE"
is "nothing armed: blocked" "$(json '.decision')" block
out="$(json '.reason')"
has "the reason says so" "No wake is armed"
has "and does not lift a suspension" "arm the suspended heartbeat instead"
has "the reason carries the absence file's path" "$tmp/on/.local/away-mode.md"
silent "the second stop goes through" "$tmp/on" "$(ev Stop ',"stop_hook_active":true,"background_tasks":[],"session_crons":[]')"
silent "a scheduled task is a wake" "$tmp/on" "$(ev Stop ",\"stop_hook_active\":false,\"background_tasks\":[],\"session_crons\":[$CRON]")"
silent "a background task is a wake" "$tmp/on" "$(ev Stop ",\"stop_hook_active\":false,\"background_tasks\":[$TASK],\"session_crons\":[]")"
silent "both lists missing: no block" "$tmp/on" "$(ev Stop ',"stop_hook_active":false')"
silent "one list missing: no block" "$tmp/on" "$(ev Stop ',"stop_hook_active":false,"session_crons":[]')"
silent "a list that is null: no block" "$tmp/on" "$(ev Stop ',"stop_hook_active":false,"background_tasks":null,"session_crons":[]')"
silent "a last message that quotes empty lists is not the lists" "$tmp/on" \
  "$(ev Stop ",\"stop_hook_active\":false,\"last_assistant_message\":\"\\\"session_crons\\\": [], \\\"background_tasks\\\": []\",\"background_tasks\":[],\"session_crons\":[$CRON]")"

echo "=== in force: input this script does not act on ==="
silent "an event it is not registered for" "$tmp/on" "$(ev PostToolUse ',"tool_name":"AskUserQuestion"')"
silent "input that is not JSON" "$tmp/on" "not json at all"
silent "input that is not an object" "$tmp/on" '["SessionStart"]'
silent "no input" "$tmp/on" ""

echo "=== a file git tracks does not count ==="
repo "$tmp/tracked" || exit 1
absence "$tmp/tracked" "line, channel, ledger"
git -C "$tmp/tracked" add -f .local/away-mode.md
run "$tmp/tracked" "$START"
has "SessionStart: one warning" "does NOT count, because git tracks it"
is "and only that line" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1
lacks "no rules" "Never stop on a choice"
silent "SubagentStart: nothing" "$tmp/tracked" "$SUB"
silent "PreToolUse: nothing" "$tmp/tracked" "$ASK"
silent "Stop: nothing" "$tmp/tracked" "$STOP_BARE"

# The index entry differs from the file on disk only by case. On a file
# system that ignores case that is the same file, so it is refused on all.
repo "$tmp/case" || exit 1
absence "$tmp/case"
blob="$(git -C "$tmp/case" hash-object -w .local/away-mode.md)"
git -C "$tmp/case" update-index --add --cacheinfo "100644,$blob,.LOCAL/Away-Mode.md"
run "$tmp/case" "$START"
has "tracked under another case" "does NOT count, because git tracks it"
silent "tracked under another case: no deny" "$tmp/case" "$ASK"

# Git variables left in the environment must not point the check elsewhere.
: > "$tmp/empty-index"
out="$(printf '%s' "$START" | GIT_INDEX_FILE="$tmp/empty-index" CLAUDE_PROJECT_DIR="$tmp/tracked" "$H" 2>/dev/null)"
has "another index named in the environment changes nothing" "does NOT count, because git tracks it"
out="$(printf '%s' "$START" | GIT_DIR="$tmp/off/.git" GIT_WORK_TREE="$tmp/off" CLAUDE_PROJECT_DIR="$tmp/tracked" "$H" 2>/dev/null)"
has "nor does another repository named there" "does NOT count, because git tracks it"
out="$(printf '%s' "$START" | GIT_LITERAL_PATHSPECS=1 CLAUDE_PROJECT_DIR="$tmp/tracked" "$H" 2>/dev/null)"
has "nor does a variable that changes how git reads a path" "does NOT count, because git tracks it"

echo "=== the return list is judged at session start ==="
repo "$tmp/list" || exit 1
absence "$tmp/list"
printf 'AWAY DEFAULT ...\n' > "$tmp/list/.local/away-mode-return.md"
run "$tmp/list" "$START"
has "one that counts is the record" "Record: $tmp/list/.local/away-mode-return.md (the return list)"
lacks "and nothing is said against it" "away-mode hook:"
git -C "$tmp/list" add -f .local/away-mode-return.md
run "$tmp/list" "$START"
has "one that git tracks: said, with the reason" "away-mode hook: the return list at $tmp/list/.local/away-mode-return.md does NOT count, because git tracks it"
lacks "and it is not named as the record" "(the return list)"
has "every standing go is said to have ended" "take every standing go as ended"
has "the rules are still printed" "bound by rules 1, 3 and 4"
rm "$tmp/list/.local/away-mode-return.md"
run "$tmp/list" "$START"
has "its name still tracked, the file gone: said as well" "does NOT count, because no file is there, and git tracks that name"
absence "$tmp/list" "ledger"
run "$tmp/list" "$START"
has "with a ledger the record is the log" "Record: the Director log"
has "and the list is judged all the same" "the return list at $tmp/list/.local/away-mode-return.md does NOT count"
run "$tmp/list" "$ASK"
is "the guards hold" "$(json '.hookSpecificOutput.permissionDecision')" deny

echo "=== a .local folder that is a repository of its own does not count ==="
# What a submodule at .local looks like after a recursive clone: the outer
# index holds the folder as one entry, and the file is tracked inside it.
repo "$tmp/submodule" || exit 1
repo "$tmp/submodule/.local" || exit 1
printf 'Blocks: none\n' > "$tmp/submodule/.local/away-mode.md"
git -C "$tmp/submodule/.local" add away-mode.md
git -C "$tmp/submodule" add .local 2>/dev/null
run "$tmp/submodule" "$START"
has "a submodule's tracked file" "does NOT count, because its folder is not part of the project's own checkout"
silent "a submodule's tracked file: no deny" "$tmp/submodule" "$ASK"
repo "$tmp/nested" || exit 1
repo "$tmp/nested/.local" || exit 1
printf 'Blocks: none\n' > "$tmp/nested/.local/away-mode.md"
run "$tmp/nested" "$START"
has "a nested repository the project does not record" "does NOT count, because its folder is not part of the project's own checkout"

echo "=== outside git, a .local folder that is a clone does not count ==="
mkdir -p "$tmp/plainclone"
repo "$tmp/plainclone/.local" || exit 1
printf 'Blocks: none\n' > "$tmp/plainclone/.local/away-mode.md"
git -C "$tmp/plainclone/.local" add away-mode.md
run "$tmp/plainclone" "$START"
has "its tracked file" "does NOT count, because its folder is a git repository of its own"
silent "its tracked file: no deny" "$tmp/plainclone" "$ASK"

# Recorded as a submodule in the index, with no repository in the folder: a
# clone made without its submodules, where somebody then wrote a file.
repo "$tmp/gitlink" || exit 1
absence "$tmp/gitlink"
git -C "$tmp/gitlink" update-index --add --cacheinfo 160000,0123456789012345678901234567890123456789,.local
run "$tmp/gitlink" "$START"
has "a folder the index records as a submodule" "does NOT count, because its folder is not part of the project's own checkout"
# A .git entry git cannot use: git skips it and answers for the checkout
# around it. In the folder, the folder is not the project's own.
repo "$tmp/dl" || exit 1
absence "$tmp/dl"
ln -s /nowhere/at/all "$tmp/dl/.local/.git"
run "$tmp/dl" "$START"
has "a dangling .git link in the folder, inside a git project" "does NOT count, because its folder is not part of the project's own checkout"
# A bare repository in the folder has no .git entry to look for: git says
# the folder is not part of the checkout.
repo "$tmp/inbare" || exit 1
git init -q --bare "$tmp/inbare/.local"
printf 'Blocks: none\n' > "$tmp/inbare/.local/away-mode.md"
run "$tmp/inbare" "$START"
has "inside git, a bare repository at .local" "does NOT count, because its folder is not part of the project's own checkout"
# In a directory below the checkout, that directory is a broken project of
# its own, and the checkout's absence file is not its file.
repo "$tmp/outer" || exit 1
absence "$tmp/outer"
mkdir -p "$tmp/outer/sub" "$tmp/outer/inner/deep" "$tmp/outer/hollow/.git"
ln -s /nowhere/at/all "$tmp/outer/inner/.git"
run "$tmp/outer/sub" "$START"
has "a plain directory below the checkout sees the project's file" "AWAY MODE IS ON"
silent "a broken project below it does not" "$tmp/outer/inner" "$START"
silent "nor does a directory inside that broken project" "$tmp/outer/inner/deep" "$START"
silent "nor one whose .git is an empty folder" "$tmp/outer/hollow" "$START"
is "and --where names the problem" "$("$H" --where "$tmp/outer/inner" | awk -F'\t' '$1 == "dir_problem" { print $2 }')" "this is a git project and git could not be asked about it"
# A file nobody can read holds nothing that could be followed.
if [ "$(id -u)" != 0 ]; then
  mkdir -p "$tmp/closed/.local"
  chmod 000 "$tmp/closed/.local"
  is "a folder that cannot be read is named as a problem" "$("$H" --where "$tmp/closed" | awk -F'\t' '$1 == "dir_problem" { print $2 }')" "it cannot be read"
  chmod 755 "$tmp/closed/.local"
  # Entered but not listed: a file under a known name can still be reached,
  # and it does not count. What git says about such a folder comes first.
  repo "$tmp/exec" || exit 1
  absence "$tmp/exec"
  chmod 111 "$tmp/exec/.local"
  run "$tmp/exec" "$START"
  has "a file in a folder that cannot be listed" "does NOT count, because its folder cannot be read"
  chmod 755 "$tmp/exec/.local"
  repo "$tmp/execnest" || exit 1
  git init -q "$tmp/execnest/.local"
  printf 'Blocks: none\n' > "$tmp/execnest/.local/away-mode.md"
  chmod 111 "$tmp/execnest/.local"
  run "$tmp/execnest" "$START"
  has "a nested repository that cannot be listed is still one" "does NOT count, because its folder is not part of the project's own checkout"
  chmod 755 "$tmp/execnest/.local"
  repo "$tmp/unread" || exit 1
  absence "$tmp/unread"
  chmod 000 "$tmp/unread/.local/away-mode.md"
  run "$tmp/unread" "$START"
  has "an absence file that cannot be read" "does NOT count, because it cannot be read"
  chmod 644 "$tmp/unread/.local/away-mode.md"
fi
# A submodule recorded further down, under the folder, is another matter.
repo "$tmp/sub-below" || exit 1
absence "$tmp/sub-below"
git -C "$tmp/sub-below" update-index --add --cacheinfo 160000,0123456789012345678901234567890123456789,.local/vendor
run "$tmp/sub-below" "$START"
has "a submodule under the folder says nothing against the folder" "AWAY MODE IS ON"
# A bare repository has no .git entry and no work tree, and is one all the same.
mkdir -p "$tmp/plainbare"
git init -q --bare "$tmp/plainbare/.local"
printf 'Blocks: none\n' > "$tmp/plainbare/.local/away-mode.md"
run "$tmp/plainbare" "$START"
has "outside git, a bare repository at .local" "does NOT count, because its folder is a git repository of its own"
# The same with no git to ask: the folder's look says enough.
mkdir -p "$tmp/bin-nogit"
for tool in cat grep dirname basename readlink jq head sed tr wc cut; do ln -s "$(command -v "$tool")" "$tmp/bin-nogit/$tool"; done
out="$(printf '%s' "$START" | PATH="$tmp/bin-nogit" CLAUDE_PROJECT_DIR="$tmp/plainbare" "$H" 2>/dev/null)"
has "and without git on the path" "does NOT count, because its folder is a git repository of its own"

# The hook with the core rules beside it and no rules for sub-agents: the
# session is told, so that turning away mode on does not pass.
rules_src="$("$H" --where "$tmp" | awk -F'\t' '$1 == "rules" { print $2 }')"
mkdir -p "$tmp/nosub/hooks" "$tmp/nosub/away-mode/rules"
cp "$H" "$tmp/nosub/hooks/away-mode.sh"
cp "$rules_src/core.md" "$tmp/nosub/away-mode/rules/core.md"
repo "$tmp/rs" || exit 1
absence "$tmp/rs"
out="$(printf '%s' "$START" | CLAUDE_PROJECT_DIR="$tmp/rs" "$tmp/nosub/hooks/away-mode.sh" 2>/dev/null)"
has "sub-agent rules missing: session start says so" "away-mode hook: the rules for sub-agents were not found"
has "and still prints the session's rules" "AWAY MODE IS ON"
: > "$tmp/nosub/away-mode/rules/subagent.md"
out="$(printf '%s' "$START" | CLAUDE_PROJECT_DIR="$tmp/rs" "$tmp/nosub/hooks/away-mode.sh" 2>/dev/null)"
has "an empty file of sub-agent rules is no rules" "away-mode hook: the rules for sub-agents were not found"
rm "$tmp/nosub/away-mode/rules/subagent.md"
mkdir "$tmp/nosub/away-mode/rules/subagent.md"
out="$(printf '%s' "$START" | CLAUDE_PROJECT_DIR="$tmp/rs" "$tmp/nosub/hooks/away-mode.sh" 2>/dev/null)"
has "nor is a folder of that name" "away-mode hook: the rules for sub-agents were not found"
# A declared block whose rules file is empty is a block that is missing.
: > "$tmp/nosub/away-mode/rules/channel.md"
absence "$tmp/rs" "channel"
out="$(printf '%s' "$START" | CLAUDE_PROJECT_DIR="$tmp/rs" "$tmp/nosub/hooks/away-mode.sh" 2>/dev/null)"
has "a declared block with an empty rules file" 'away-mode hook: the `channel` block is declared and its rules file is missing.'

echo "=== a file reached through a link does not count ==="
repo "$tmp/linkdir" || exit 1
mkdir -p "$tmp/linkdir/docs"
printf 'Blocks: none\n' > "$tmp/linkdir/docs/away-mode.md"
ln -s docs "$tmp/linkdir/.local"
run "$tmp/linkdir" "$START"
has "a linked .local folder" "does NOT count, because its folder is a symbolic link"
silent "a linked .local folder: no deny" "$tmp/linkdir" "$ASK"
repo "$tmp/linkfile" || exit 1
mkdir -p "$tmp/linkfile/.local"
printf 'Blocks: none\n' > "$tmp/linkfile/elsewhere.md"
ln -s ../elsewhere.md "$tmp/linkfile/.local/away-mode.md"
run "$tmp/linkfile" "$START"
has "a linked file" "does NOT count, because it is not a regular file"
mkdir -p "$tmp/dirfile/.local/away-mode.md"
run "$tmp/dirfile" "$START"
has "a folder under the file's name" "does NOT count, because it is not a regular file"

echo "=== a git project where git cannot answer ==="
mkdir -p "$tmp/broken/sub"
printf 'not a git dir\n' > "$tmp/broken/.git"
absence "$tmp/broken"
run "$tmp/broken" "$START"
has "an unreadable .git: refused" "does NOT count, because this is a git project and git could not be asked"
mkdir -p "$tmp/broken/sub/.local"
cp "$tmp/broken/.local/away-mode.md" "$tmp/broken/sub/.local/away-mode.md"
run "$tmp/broken/sub" "$START"
has "and from a folder under it" "does NOT count"
silent "no deny there" "$tmp/broken" "$ASK"
mkdir -p "$tmp/dangling"
ln -s "$tmp/no-such-git-dir" "$tmp/dangling/.git"
absence "$tmp/dangling"
run "$tmp/dangling" "$START"
has "a .git link that leads nowhere: refused" "does NOT count, because this is a git project and git could not be asked"

echo "=== a path this feature cannot print whole ==="
tabbed="$tmp/ta"$'\t'"b"
mkdir -p "$tabbed"
is "--where refuses it before any file exists" "$("$H" --where "$tabbed" | awk -F'\t' '$1 == "state" { print $2 }')" refused
silent "no file there: nothing printed" "$tabbed" "$START"
absence "$tabbed"
silent "a file there switches nothing on" "$tabbed" "$START"
: > "$tabbed/.local/away-mode.ready.md"
is "nothing in it is reported as ready" "$("$H" --where "$tabbed" | awk -F'\t' '$1 == "ready" { print $2 }')" 0
is "nor is a usable path printed" "$("$H" --where "$tabbed" | awk -F'\t' '$1 == "file" { print $2 }')" ""
# The main checkout is the unsupported one, and the worktree's own name is
# clean: the project is refused, not given a file of its own in the worktree.
repo "$tmp/ma"$'\t'"in" || exit 1
git -C "$tmp/ma"$'\t'"in" worktree add -q "$tmp/wt-clean" -b wt 2>/dev/null
absence "$tmp/wt-clean"
is "a worktree of an unsupported main checkout is refused" "$("$H" --where "$tmp/wt-clean" | awk -F'\t' '$1 == "state" { print $2 }')" refused
silent "and its own file switches nothing on" "$tmp/wt-clean" "$START"
silent "and denies nothing" "$tmp/wt-clean" "$ASK"
silent "nor does the unsupported path itself" "$tabbed" "$ASK"
# A name that ends in a line break loses it in a command substitution, and
# the folder then named is the sibling without it.
trail="$tmp/trail"$'\n'
mkdir -p "$trail" "$tmp/trail"
absence "$trail"
is "a name that ends in a line break is refused too" "$("$H" --where "$trail" | awk -F'\t' '$1 == "state" { print $2 }')" refused
silent "and its file switches nothing on" "$trail" "$START"
# The same name reached through a link: the path given is clean, and what it
# leads to is not. The sibling without the line break has a file in force.
absence "$tmp/trail"
ln -s "$trail" "$tmp/alias"
is "a link to such a name is refused" "$("$H" --where "$tmp/alias" | awk -F'\t' '$1 == "state" { print $2 }')" refused
silent "and the sibling's file is not picked up through it" "$tmp/alias" "$START"
silent "nor does it deny anything" "$tmp/alias" "$ASK"

echo "=== where the file is looked for ==="
mkdir -p "$tmp/on/deep/er"
run "$tmp/on/deep/er" "$START"
has "from a subfolder: the project's file" "Absence file: $tmp/on/.local/away-mode.md"
git -C "$tmp/on" worktree add -q "$tmp/on-worktree" -b side 2>/dev/null
run "$tmp/on-worktree" "$START"
has "from a worktree: the main checkout's file" "Absence file: $tmp/on/.local/away-mode.md"
run "$tmp/on-worktree" "$ASK"
is "from a worktree: the deny holds" "$(json '.hookSpecificOutput.permissionDecision')" deny
mkdir -p "$tmp/on-worktree/.local"
cp "$tmp/on/.local/away-mode.md" "$tmp/on-worktree/.local/away-mode.md"
rm "$tmp/on/.local/away-mode.md"
silent "a file only in a worktree is not the project's" "$tmp/on-worktree" "$START"
absence "$tmp/on"
mkdir -p "$tmp/plain"
absence "$tmp/plain"
run "$tmp/plain" "$START"
has "outside git: the folder's own file" "Absence file: $tmp/plain/.local/away-mode.md"
out="$(printf '%s' "$START" | (cd "$tmp/plain" && "$H"))"
has "no CLAUDE_PROJECT_DIR: the hook's own directory" "Absence file: $tmp/plain/.local/away-mode.md"

echo "=== a path with quotes, spaces and a backslash stays inside the JSON ==="
odd="$tmp/od\"d dir\\x"
repo "$odd" || exit 1
absence "$odd"
run "$odd" "$ASK"
is "the deny still parses" "$(json '.hookSpecificOutput.permissionDecision')" deny
out="$(json '.hookSpecificOutput.permissionDecisionReason')"
has "and carries the path as it is" "$odd/.local/away-mode.md"
run "$odd" "$STOP_BARE"
is "the block still parses" "$(json '.decision')" block
run "$odd" "$SUB"
is "the sub-agent context still parses" "$(json '.hookSpecificOutput.hookEventName')" SubagentStart

echo "=== reached through a link, as bin/install leaves it ==="
mkdir -p "$tmp/home/hooks"
ln -s "$H" "$tmp/home/hooks/away-mode.sh"
out="$(printf '%s' "$START" | CLAUDE_PROJECT_DIR="$tmp/on" "$tmp/home/hooks/away-mode.sh")"
has "the rules are still found" "1. Never stop on a choice."

echo "=== without jq ==="
# A PATH with the few commands the script runs, and neither jq nor git: the
# project is one outside git, so the file is in force.
mkdir -p "$tmp/bin"
for tool in cat grep dirname basename readlink; do ln -s "$(command -v "$tool")" "$tmp/bin/$tool"; done
out="$(printf '%s' "$START" | PATH="$tmp/bin" CLAUDE_PROJECT_DIR="$tmp/plain" "$H" 2>/dev/null)"; rc=$?
has "in force: it says the rules were not loaded" "jq was not found, so the away rules were NOT loaded"
lacks "and prints none" "Never stop on a choice"
is "exit status" "$rc" 0
out="$(printf '%s' "$START" | PATH="$tmp/bin" CLAUDE_PROJECT_DIR="$tmp/plain-off" "$H" 2>/dev/null)"
is "no file: still nothing" "$out" ""

echo "=== --where ==="
where() { "$H" --where "$1" | awk -F'\t' -v k="$2" '$1 == k { print $2 }'; }
is "in force" "$(where "$tmp/on" state)" on
is "its file" "$(where "$tmp/on" file)" "$tmp/on/.local/away-mode.md"
is "from a worktree" "$(where "$tmp/on-worktree" file)" "$tmp/on/.local/away-mode.md"
is "not in force" "$(where "$tmp/off" state)" off
is "being prepared" "$(where "$tmp/off" ready)" 1
is "nothing being prepared" "$(where "$tmp/on" ready)" 0
is "tracked" "$(where "$tmp/tracked" state)" refused
is "tracked: why" "$(where "$tmp/tracked" reason)" "git tracks it, and a tracked file can arrive with a clone or a pull"
is "the return list" "$(where "$tmp/plain" return_list)" "$tmp/plain/.local/away-mode-return.md"
# The file being prepared and the return list are judged like the absence
# file: a tracked or linked one must not be renamed into force or read back.
repo "$tmp/prep" || exit 1
mkdir -p "$tmp/prep/.local"
printf 'Status: BEING PREPARED\n' > "$tmp/prep/.local/away-mode.ready.md"
is "a ready file that counts" "$(where "$tmp/prep" ready)" 1
is "no return list yet" "$(where "$tmp/prep" return_list_state)" none
printf 'AWAY DEFAULT ...\n' > "$tmp/prep/.local/away-mode-return.md"
is "a return list that counts" "$(where "$tmp/prep" return_list_state)" ok
git -C "$tmp/prep" add -f .local/away-mode.ready.md .local/away-mode-return.md
is "a tracked ready file is not ready" "$(where "$tmp/prep" ready)" 0
is "and says why" "$(where "$tmp/prep" ready_reason)" "git tracks it, and a tracked file can arrive with a clone or a pull"
is "a tracked return list is refused" "$(where "$tmp/prep" return_list_state)" refused
is "and says why" "$(where "$tmp/prep" return_list_reason)" "git tracks it, and a tracked file can arrive with a clone or a pull"
is "neither changes the absence file's own state" "$(where "$tmp/prep" state)" off
mkdir -p "$tmp/preplink/.local"
printf 'x\n' > "$tmp/preplink/elsewhere.md"
ln -s ../elsewhere.md "$tmp/preplink/.local/away-mode.ready.md"
is "a linked ready file is not ready" "$(where "$tmp/preplink" ready)" 0
# Known before a file is written there: prepare stops on it.
is "a folder that would do: no problem named" "$(where "$tmp/on" dir_problem)" ""
# Tracked names whose files are gone from disk: a file written there would
# be tracked, so prepare is told before it writes.
rm "$tmp/prep/.local/away-mode.ready.md" "$tmp/prep/.local/away-mode-return.md"
GONE="no file is there, and git tracks that name, so a file written under it would be tracked"
is "a ready name git still tracks, its file gone: not ready" "$(where "$tmp/prep" ready)" 0
is "and the reason is known before a file is written" "$(where "$tmp/prep" ready_reason)" "$GONE"
is "a return list name git still tracks, its file gone: refused" "$(where "$tmp/prep" return_list_state)" refused
is "and says why" "$(where "$tmp/prep" return_list_reason)" "$GONE"
is "neither is a problem with the folder" "$(where "$tmp/prep" dir_problem)" ""
is "nor with the absence file's own name" "$(where "$tmp/prep" state)" off
absence "$tmp/prep"
is "and a file in force there still counts, so that off can end it" "$(where "$tmp/prep" state)" on
# The absence file's own name tracked and its file gone: not a clean off,
# so a heartbeat does not take it for the human's word.
git -C "$tmp/prep" add -f .local/away-mode.md
rm "$tmp/prep/.local/away-mode.md"
is "the absence file's name still tracked, its file gone: refused" "$(where "$tmp/prep" state)" refused
is "and says why" "$(where "$tmp/prep" reason)" "$GONE"
silent "the events stay silent there: no file switches anything on" "$tmp/prep" "$START"
repo "$tmp/gonecase" || exit 1
blob="$(git -C "$tmp/gonecase" hash-object -w --stdin < /dev/null)"
git -C "$tmp/gonecase" update-index --add --cacheinfo "100644,$blob,.LOCAL/Away-Mode.Ready.md"
is "a tracked name in another case, its file gone" "$(where "$tmp/gonecase" ready_reason)" "$GONE"
repo "$tmp/badindex" || exit 1
printf 'not an index' > "$tmp/badindex/.git/index"
is "an index git cannot read: no name is known to be free" "$(where "$tmp/badindex" state)" refused
is "and says why" "$(where "$tmp/badindex" reason)" "no file is there, and git could not say whether it tracks that name"
is "and no archive name is offered" "$(where "$tmp/badindex" ended_file)" ""
# The names off renames to: chosen here, where git can be asked the same way.
repo "$tmp/arch" || exit 1
absence "$tmp/arch"
today="$(date +%Y-%m-%d)"
is "the ended file's name carries the date" "$(where "$tmp/arch" ended_file)" "$tmp/arch/.local/away-mode-ended-$today.md"
is "so does the return list's archive name" "$(where "$tmp/arch" return_archive)" "$tmp/arch/.local/away-mode-return-$today.md"
is "no ended file yet: none is named" "$(where "$tmp/arch" ended)" ""
: > "$tmp/arch/.local/away-mode-ended-$today.md"
is "the ended file an off left behind is named" "$(where "$tmp/arch" ended)" "$tmp/arch/.local/away-mode-ended-$today.md"
# One that git tracks is no evidence of an off, and each one that counts is
# named: which of them ends this absence is for the reader of their status.
repo "$tmp/ended" || exit 1
mkdir -p "$tmp/ended/.local"
printf 'Status: ENDED 2099-01-01 00:00. Not in force.\n' > "$tmp/ended/.local/away-mode-ended-2099-01-01.md"
git -C "$tmp/ended" add -f .local/away-mode-ended-2099-01-01.md
is "an ended file git tracks is not named" "$(where "$tmp/ended" ended)" ""
# A tracked name with brackets in it: git finds a file by its own name
# before it reads the name as a pattern, so this one is tracked like any.
printf 'Status: ENDED 2099-01-01 00:00. Not in force.\n' > "$tmp/ended/.local/away-mode-ended-[x].md"
git -C "$tmp/ended" add -f ".local/away-mode-ended-[x].md"
is "nor one whose name git reads as a pattern" "$(where "$tmp/ended" ended)" ""
: > "$tmp/ended/.local/away-mode-ended-2026-01-01.md"
: > "$tmp/ended/.local/away-mode-ended-2026-02-01.md"
is "every one that counts is named" "$(where "$tmp/ended" ended)" "$tmp/ended/.local/away-mode-ended-2026-01-01.md
$tmp/ended/.local/away-mode-ended-2026-02-01.md"
got="$(where "$tmp/arch" ended_file)"
case "$got" in
  "$tmp/arch/.local/away-mode-ended-$today-"[0-9][0-9][0-9][0-9][0-9][0-9].md) pass "a name that a file has is passed over" ;;
  *) flunk "a name that a file has is passed over" "(got '$got')" ;;
esac
# Tracked in the main checkout's index, its file gone, and asked about from
# a worktree on another branch: the folder's own checkout is the one asked.
: > "$tmp/arch/.local/away-mode-return-$today.md"
git -C "$tmp/arch" add -f ".local/away-mode-return-$today.md"
git -C "$tmp/arch" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
  commit -q -m "a tracked archive name"
git -C "$tmp/arch" worktree add -q "$tmp/arch-wt" -b arch-wt HEAD~1 2>/dev/null
rm "$tmp/arch/.local/away-mode-return-$today.md"
got="$(where "$tmp/arch-wt" return_archive)"
case "$got" in
  "$tmp/arch/.local/away-mode-return-$today-"[0-9][0-9][0-9][0-9][0-9][0-9].md) pass "a name git tracks is passed over, asked from a worktree" ;;
  *) flunk "a name git tracks is passed over, asked from a worktree" "(got '$got')" ;;
esac
# The index records .local as a submodule and the folder is not there yet.
repo "$tmp/gitlink-empty" || exit 1
git -C "$tmp/gitlink-empty" update-index --add --cacheinfo 160000,0123456789012345678901234567890123456789,.local
is "a folder still to be made, recorded as a submodule, is a problem" "$(where "$tmp/gitlink-empty" dir_problem)" "it is not part of the project's own checkout (a submodule or a nested repository)"
is "a linked folder is named as a problem" "$(where "$tmp/linkdir" dir_problem)" "it is a symbolic link"
is "and no archive name is offered in a folder with a problem" "$(where "$tmp/linkdir" ended_file)$(where "$tmp/linkdir" return_archive)" ""
is "so is a folder that is a repository of its own" "$(where "$tmp/nested" dir_problem)" "it is not part of the project's own checkout (a submodule or a nested repository)"
is "and a folder that is a clone, outside git" "$(where "$tmp/plainclone" dir_problem)" "it is a git repository of its own"
is "no directory given: the current one" "$(cd "$tmp/plain" && "$H" --where | awk -F'\t' '$1 == "state" { print $2 }')" on
# Whether git ignores what away mode writes in the folder, and the file that
# takes the line when it does not. Prepare acts on these two and asks git
# nothing itself.
repo "$tmp/ign" || exit 1
is "no folder yet: nothing is said" "[$(where "$tmp/ign" ignored)]" "[]"
absence "$tmp/ign"
is "git does not ignore the folder" "$(where "$tmp/ign" ignored)" no
is "the file for the line, as a whole path" "$(where "$tmp/ign" exclude_file)" "$tmp/ign/.git/info/exclude"
git -C "$tmp/ign" worktree add -q "$tmp/ign-wt" -b ign-wt 2>/dev/null
is "from a worktree: the same file" "$(where "$tmp/ign-wt" exclude_file)" "$tmp/ign/.git/info/exclude"
mkdir -p "$tmp/ign/.git/info"
printf '.local/\n' >> "$tmp/ign/.git/info/exclude"
is "with the line there it does" "$(where "$tmp/ign" ignored)" yes
is "from a worktree as well" "$(where "$tmp/ign-wt" ignored)" yes
: > "$tmp/ign/.local/notes.md"
git -C "$tmp/ign" add -f .local/notes.md
is "another file git tracks in the folder changes nothing" "$(where "$tmp/ign" ignored)" yes
out="$(GIT_DIR="$tmp/off/.git" GIT_WORK_TREE="$tmp/off" "$H" --where "$tmp/ign" 2>/dev/null)"
has "another repository named in the environment is not the one asked" "ignored"$'\t'"yes"
has "nor the one whose file is named" "exclude_file"$'\t'"$tmp/ign/.git/info/exclude"
printf '!.local/\n' > "$tmp/ign/.gitignore"
is "a rule of the project's own that outranks the line" "$(where "$tmp/ign" ignored)" no
# A rule for what is in the folder can let a name back in, which a commit
# could then pick up. The folder's own rule cannot, whatever comes after it:
# git itself is asked what it would add.
adds() { git -C "$1" add -An . | grep -c '\.local/'; }
repo "$tmp/ign-one" || exit 1
absence "$tmp/ign-one"
: > "$tmp/ign-one/.local/away-mode-ended-2026-01-01-101010.md"
printf '.local/*\n!.local/away-mode-ended-*.md\n' > "$tmp/ign-one/.gitignore"
is "a rule for what is in the folder is not one for the folder" "$(where "$tmp/ign-one" ignored)" no
is "and git would add the name it lets back in" "$(adds "$tmp/ign-one")" 1
mkdir -p "$tmp/ign-one/.git/info"
printf '.local/\n' >> "$tmp/ign-one/.git/info/exclude"
is "the line for the folder outweighs it" "$(where "$tmp/ign-one" ignored)" yes
is "and git would add nothing there" "$(adds "$tmp/ign-one")" 0
printf '.local/\n!.local/*.md\n' > "$tmp/ign-one/.gitignore"
is "nor does a later rule let a name back in under it" "$(where "$tmp/ign-one" ignored) $(adds "$tmp/ign-one")" "yes 0"
is "outside git there is nothing to ignore" "$(where "$tmp/plain" ignored)" outside
is "and no file for a line" "$(where "$tmp/plain" exclude_file)" ""
is "nothing is said of a folder with a problem" "$(where "$tmp/linkdir" ignored)$(where "$tmp/linkdir" exclude_file)" ""
# A git that fails on this question alone: not known is not ignored.
mkdir -p "$tmp/bin-shim"
printf '#!/bin/bash\ncase " $* " in *" check-ignore "*) exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$tmp/bin-shim/git"
chmod +x "$tmp/bin-shim/git"
out="$(PATH="$tmp/bin-shim:$PATH" "$H" --where "$tmp/ign" 2>/dev/null)"
is "git cannot say: neither yes nor no" "$(printf '%s\n' "$out" | awk -F'\t' '$1 == "ignored" { print "[" $2 "]" }')" "[]"
has "and the rest of the answer still comes" "rules"$'\t'"/"
# A git directory kept elsewhere, under a name that cannot be printed whole.
git init -q --separate-git-dir "$tmp/kept"$'\t'"apart" "$tmp/ign-apart"
mkdir -p "$tmp/ign-apart/.local"
is "an exclude file whose path cannot be printed whole is not named" "$(where "$tmp/ign-apart" ignored)[$(where "$tmp/ign-apart" exclude_file)]" "no[]"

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

echo
if [ "$fail" -gt 0 ]; then echo "$fail case(s) failed"; exit 1; fi
echo "all cases passed"
