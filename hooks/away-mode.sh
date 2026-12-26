#!/bin/bash
# Away mode for Claude Code. This script holds the whole state and is the only
# thing that changes it. A project has one folder, outside every checkout:
#
#   ~/.away-mode/<key>/ready/          an absence being prepared
#   ~/.away-mode/<key>/current/        away mode is on
#   ~/.away-mode/<key>/ended-<time>/   an absence that is over
#
# There is no other state. On and off are one rename each, so neither can stop
# halfway, and every session of the project sees the same answer. A repository
# cannot bring an absence file with it, since nothing in one is ever read.
#
# Beside the projects, ~/.away-mode/usage holds the account's last usage
# reading. trim/statusline.js writes it, and `status` prints it.
#
# Commands, for the away-mode skill and bin/doctor:
#
#   away-mode.sh status [key]   on or off, and the usage reading; when on, the
#                               absence file as well
#   away-mode.sh rules <key>    the rules, as the hook gives them
#   away-mode.sh prepare        make ready/ for the project of this directory
#   away-mode.sh on <key>       ready/ becomes current/
#   away-mode.sh off <key>      current/ becomes ended-<time>/
#   away-mode.sh note <key>     add the entry on stdin to the return list
#
# With no argument it is the hook, registered under four events. While away
# mode is off it prints nothing at any of them:
#
#   SessionStart   prints the rules (new session, resume, /clear, compaction)
#   SubagentStart  gives a sub-agent the three rules that bind it
#   PreToolUse     denies the question tool and plan mode
#   Stop           gives the rules to a session that was already running when
#                  away mode went on, and blocks a turn end once when the
#                  session has no heartbeat, unless it is a headless run

# Not to be set from outside: a project's own settings can set variables, and
# one that named this folder would let a repository bring an absence file.
root="$HOME/.away-mode"
umask 077

# Git says which project a directory is in, so nothing inherited may point it
# elsewhere: every GIT_ variable goes but those that say where git's own
# configuration and programs are.
for v in $(compgen -e); do
  case "$v" in
    GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_NOSYSTEM|GIT_EXEC_PATH) ;;
    GIT_*) unset "$v" ;;
  esac
done

# The rules and the template sit beside this script in the clone, and the
# script is reached through a link.
self="${BASH_SOURCE[0]}"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t" ;; *) self="$(dirname "$self")/$t" ;; esac
done
skill="$(CDPATH='' cd -P -- "$(dirname "$self")/../away-mode" 2>/dev/null && pwd -P)"
# How a session is told to run this script: spelled the way a permission rule
# in SETUP.md matches it.
me="~/.claude/hooks/away-mode.sh"

# A headless run (`claude -p`) is over when its work is, so there is nothing for
# a heartbeat to bring back. No hook input says that a run is one. This variable
# does, which Claude Code sets for its hooks and shells: `sdk-cli` in such a run,
# also in one started from another session, and `cli` in a session at a terminal
# or in the background (seen on 2.1.358; the docs name the values, not the
# variable). With any other value, or none, a heartbeat is asked for.
headless=""
[ "${CLAUDE_CODE_ENTRYPOINT:-}" = sdk-cli ] && headless=1

die() { echo "away-mode: $*" >&2; exit 1; }
usable() { [ -f "$1" ] && [ -s "$1" ] && [ -r "$1" ]; }

# resolve <dir>: sets project, the path that names the project, and key. All
# worktrees of a repository share its common git directory, so they are one
# project. Two clones are two. Outside git the project is the directory.
resolve() {
  local common name sum d="$1"
  # A session can outlive the folder it started in, when a checkout removes
  # it: the nearest one above that is still there answers for it.
  while [ ! -d "$d" ] && [ "$d" != / ] && [ "$d" != . ]; do d="$(dirname "$d")"; done
  project="$(CDPATH='' cd -P -- "$d" 2>/dev/null && pwd -P)"
  [ -n "$project" ] || return 1
  common="$(git -C "$project" rev-parse --git-common-dir 2>/dev/null)"
  if [ -n "$common" ]; then
    # Git answers from the directory it was asked about, unless with a whole
    # path. The option that always gives one needs git 2.31.
    case "$common" in /*) ;; *) common="$project/$common" ;; esac
    common="$(CDPATH='' cd -P -- "$common" 2>/dev/null && pwd -P)"
    [ -n "$common" ] && project="${common%/.git}"
  fi
  name="$(printf '%s' "${project##*/}" | LC_ALL=C tr -c 'A-Za-z0-9_' '-' | cut -c1-40)"
  while [ "${name#-}" != "$name" ]; do name="${name#-}"; done
  sum="$(printf '%s' "$project" | cksum)"
  key="${name:-project}-${sum%% *}"
  use_key
  # Two paths can share a checksum. The folder says whose it is.
  [ ! -f "$home/project" ] || [ "$(cat "$home/project")" = "$project" ]
}

# use_key: sets home and file for key, and state. On means that the absence
# file is there to be read: a folder somebody emptied is off.
use_key() {
  home="$root/$key"; file="$home/current/away-mode.md"; state=off
  if usable "$file"; then state=on; fi
}

need_key() {
  case "$1" in
    ''|-*|*[!A-Za-z0-9_-]*) die "name the project by its key, which 'status' prints in the project's directory" ;;
  esac
  key="$1"; use_key
  project="$(cat "$home/project" 2>/dev/null)"
}

# last_absence: the folder entries go to: the absence in force, else the last
# one to end. Sets last, to "" when there is neither.
last_absence() {
  local d
  last=""
  if [ -d "$home/current" ]; then last="$home/current"; return 0; fi
  for d in "$home"/ended-*/; do [ -d "$d" ] && last="${d%/}"; done
}

# Entries carry the local time, for the human who reads them. What is compared
# is in UTC: `since`, which Director's times are held against, and the names of
# the ended folders, which sort.
now() { date '+%Y-%m-%d %H:%M:%S'; }

# span <seconds>: the length of a time, in its largest unit that says enough.
span() {
  if [ "$1" -lt 7200 ]; then echo "$(($1 / 60)) min"
  elif [ "$1" -lt 172800 ]; then echo "$(($1 / 3600)) h"
  else echo "$(($1 / 86400)) days"; fi
}

# usage_lines: the last usage reading, one line per rate-limit window. The
# numbers are the account's, as of the last response a session got.
usage_lines() {
  local name used resets at t any=""
  t="$(date +%s)"
  while IFS=$'\t' read -r name used resets at; do
    case "$name" in five_hour|seven_day) ;; *) continue ;; esac
    # Ten digits is a time until the year 2286, and what bash can count with.
    [[ "$used" =~ ^[0-9]{1,3}(\.[0-9])?$ && "$resets" =~ ^[1-9][0-9]{9}$ && "$at" =~ ^[1-9][0-9]{9}$ ]] || continue
    any=1
    if [ "$resets" -le "$t" ]; then
      printf 'usage\t%s: reset %s ago, not read since\n' "$name" "$(span $((t - resets)))"
    else
      printf 'usage\t%s: %s%% used, resets in %s, read %s ago\n' "$name" "$used" "$(span $((resets - t)))" "$(span $((t > at ? t - at : 0)))"
    fi
  done 2>/dev/null < "$root/usage"
  [ -n "$any" ] || printf 'usage\tnot known\n'
}

# rules_text: what a session is given, whole: where things are, the core rules
# and the optional blocks the absence file names on its Blocks line.
rules_text() {
  local blocks block
  blocks=" $(grep -m1 '^Blocks:' "$file" | sed 's/^Blocks://' | tr -c 'A-Za-z0-9_-' ' ') "
  echo "AWAY MODE IS ON for this project. The away-mode hook in this machine's Claude Code settings prints this while the absence file below is in force."
  echo "Absence file: $file"
  echo "State and absence file, at any time: $me status $key"
  case "$blocks" in
    *" ledger "*) echo "Record: the Director log (the \`ledger\` block below says how)" ;;
    *) echo "Record: $home/current/return-list.md, written with: $me note $key" ;;
  esac
  if ! usable "$skill/rules/core.md" || ! usable "$skill/rules/subagent.md"; then
    echo "away-mode hook: the rules were not found beside the hook, so they were NOT loaded. Run bin/install from the clone the hook lives in."
    return 0
  fi
  echo
  cat "$skill/rules/core.md"
  # Each block once, however often it is named: the text has to stay under the
  # size Claude Code passes on whole.
  for block in line channel ledger; do
    case "$blocks" in *" $block "*) ;; *) continue ;; esac
    echo
    if usable "$skill/rules/$block.md"; then cat "$skill/rules/$block.md"
    else echo "away-mode hook: the rules file of the \`$block\` block is missing."; fi
  done
  if printf '%s' "$blocks" | tr ' ' '\n' | grep . | grep -q -v -x -e line -e channel -e ledger -e none; then
    echo
    echo "away-mode hook: the absence file's Blocks line names something other than line, channel and ledger. Nothing was loaded for it."
  fi
  if [ -n "$headless" ]; then
    echo
    echo "This is a headless run (claude -p), over when its work is. The heartbeat of rule 8 and the timers of rule 9 are not for it: arm none. The other rules hold."
  fi
}

case "${1:-}" in
  status)
    if [ -n "${2:-}" ]; then need_key "$2"; else resolve "$PWD" || die "no project can be told from this directory"; fi
    last_absence
    # Read before anything is said: an off can come in between, and "on" with
    # no absence file behind it would be no answer.
    if [ "$state" = on ]; then
      body="$(cat "$file" 2>/dev/null)" && [ -n "$body" ] || die "the absence file went away while it was read: ask again"
    fi
    printf 'state\t%s\n' "$state"
    printf 'key\t%s\n' "$key"
    printf 'project\t%s\n' "$project"
    if [ "$state" = on ]; then printf 'file\t%s\n' "$file"
    elif usable "$home/ready/away-mode.md"; then printf 'ready\t%s\n' "$home/ready/away-mode.md"; fi
    if [ -n "$last" ]; then
      printf 'since\t%s\n' "$(sed -n 's/^\[.*\] ON \(.*Z\)$/\1/p' "$last/return-list.md" 2>/dev/null | tail -1)"
      printf 'return_list\t%s\n' "$last/return-list.md"
    fi
    usage_lines
    if [ "$state" = on ]; then printf '\n%s\n' "$body"; fi
    exit 0 ;;

  prepare)
    resolve "$PWD" || die "no project can be told from this directory"
    [ -d "$home/current" ] && die "an absence is in force for $project (key $key): it ends with 'off'"
    usable "$skill/absence-file-template.md" || die "the template was not found beside this script: run bin/install from its clone"
    # joined/ is made here, so that on has nothing to do but the rename.
    mkdir -p "$home/ready/joined" && printf '%s\n' "$project" > "$home/project" || die "cannot write in $home"
    # What a preparation already under way holds stays as it is.
    [ -e "$home/ready/away-mode.md" ] || cp "$skill/absence-file-template.md" "$home/ready/away-mode.md" || die "cannot write in $home"
    printf 'key\t%s\nready\t%s\n' "$key" "$home/ready/away-mode.md"
    exit 0 ;;

  on)
    need_key "${2:-}"
    [ -d "$home/current" ] && die "an absence is in force for this project already"
    usable "$home/ready/away-mode.md" || die "nothing is prepared for this project"
    usable "$skill/absence-file-template.md" || die "the template was not found beside this script, so the file cannot be checked against it: run bin/install from its clone"
    # What an instruction of the template starts with, up to its bracket's end
    # or the line's: found anywhere, that instruction is still in the file.
    left="$(grep -o '\[[^]]*' "$skill/absence-file-template.md" 2>/dev/null | grep -n -F -f - "$home/ready/away-mode.md" | head -1)"
    [ -z "$left" ] || die "the file still holds instructions of the template, starting with line $left"
    mv "$home/ready" "$home/current" 2>/dev/null || die "the prepared absence is gone: another session may have turned away mode on, see 'status'"
    # Only the session whose rename went through gets here.
    printf '[%s] ON %s\n\n' "$(now)" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$home/current/return-list.md"
    echo "away mode is on: $file"
    exit 0 ;;

  off)
    need_key "${2:-}"
    [ -d "$home/current" ] || { echo "away mode is already off for this project"; exit 0; }
    ended="$home/ended-$(date -u +%Y-%m-%dT%H%M%SZ)-$$"
    mv "$home/current" "$ended" 2>/dev/null || { [ -d "$home/current" ] && die "cannot rename $home/current"; echo "away mode is already off for this project"; exit 0; }
    printf '[%s] OFF\n\n' "$(now)" >> "$ended/return-list.md"
    echo "away mode is off: the absence is kept in $ended"
    exit 0 ;;

  note)
    need_key "${2:-}"
    entry="$(cat)"
    [ -n "$entry" ] || die "no entry on stdin"
    # Bash writes a long text in pieces, which two sessions writing at once
    # would mix. One cat of a finished file is one write, up to a size.
    [ "$(printf '%s' "$entry" | wc -c)" -le 30000 ] || die "an entry has 30,000 bytes at most: put the rest in a file and name it"
    # From inside the folder: an off that renames it takes this along. One
    # that comes right before the cd moves it, so look a second time.
    last_absence; cd "${last:-/nowhere}" 2>/dev/null ||
      { last_absence; cd "${last:-/nowhere}" 2>/dev/null; } || die "there is no absence to add an entry to"
    # The time and this process's number are the entry's name. No other entry
    # of the same second can have the number.
    name="$(now) #$$"
    printf '[%s] %s\n\n' "$name" "$entry" > "part.$$" && cat "part.$$" >> return-list.md || die "cannot write in $last"
    rm -f "part.$$"
    echo "added [$name] to the return list"
    exit 0 ;;

  rules)
    need_key "${2:-}"
    [ "$state" = on ] || { echo "away mode is off for this project"; exit 0; }
    rules_text
    exit 0 ;;

  '') ;;
  *) die "unknown command '$1': status, rules, prepare, on, off or note" ;;
esac

# From here on, the hook. It never fails a session: every path exits 0.
input=$(cat)
# The cheap look first, since this runs in every session on the machine: with
# no absence in force anywhere there is no project to work out.
any=0; for d in "$root"/*/current; do [ -d "$d" ] && any=1; done
[ "$any" = 1 ] || exit 0
# A session belongs to the project it started in, and stays in its absence
# wherever its shell goes. CLAUDE_PROJECT_DIR is that directory.
resolve "${CLAUDE_PROJECT_DIR:-$PWD}" || exit 0
[ "$state" = on ] || exit 0

if ! command -v jq >/dev/null 2>&1; then
  # Without a JSON parser the event is not known, so this goes out at each.
  echo "away-mode hook: jq was not found, so the away rules were NOT loaded and nothing is guarded, although away mode is on ($file). Install jq."
  exit 0
fi

# Nothing from the input is acted on as text: a value is passed on only when it
# is one this script knows, and the session id only in the form of one.
sep=$'\037'
fields="$(printf '%s' "$input" | jq -r --arg key "$key" '
  def known($values): . as $v | if ($values | index($v)) != null then $v else "" end;
  [ (.hook_event_name | known(["SessionStart", "SubagentStart", "PreToolUse", "Stop"])),
    (.tool_name | known(["AskUserQuestion", "EnterPlanMode", "ExitPlanMode"])),
    (.session_id | if type == "string" and test("^[A-Za-z0-9-]{1,80}$") then . else "" end),
    (.stop_hook_active == true),
    (if (.session_crons | type) == "array"
     then ([.session_crons[] | select(.recurring? == true and (.prompt? | type) == "string" and (.prompt | startswith("AWAY HEARTBEAT " + $key + ",")))] | length)
     else "unknown" end),
    (.agent_id != null)
  ] | map(tostring) | join("\u001f")' 2>/dev/null)"
IFS="$sep" read -r event tool session active heartbeats in_agent <<< "$fields"
# Not 0, so nothing below asks a headless run for one.
[ -z "$headless" ] || heartbeats=headless

# A session that has the rules leaves its mark in the absence's own folder, so
# the marks end with the absence.
joined() { [ -n "$session" ] && [ -e "$home/current/joined/$session" ]; }
# Makes no folder: after an off that came in between there is none to mark.
join() { [ -n "$session" ] && : 2>/dev/null > "$home/current/joined/$session"; }

arm="Arm the heartbeat now: one recurring scheduled task (CronCreate) at the cadence the absence file gives, with the prompt the away-mode skill has under \"The heartbeat\". It has to start with: AWAY HEARTBEAT $key, armed. Then end the turn."

case "$event" in
  SessionStart)
    rules_text
    join ;;

  SubagentStart)
    usable "$skill/rules/subagent.md" || exit 0
    jq -n --arg file "$file" --rawfile rules "$skill/rules/subagent.md" '
      { hookSpecificOutput: { hookEventName: "SubagentStart",
          additionalContext: ("Absence file: " + $file + "\n\n" + $rules) } }' ;;

  PreToolUse)
    [ -n "$tool" ] || exit 0
    jq -n --arg file "$file" --arg agent "$in_agent" '
      { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny",
          permissionDecisionReason: (
            "Away mode is on: nobody is at the terminal to answer, so the away-mode hook refuses this call (rule 1). "
            + (if $agent == "true" then
                "You are a sub-agent, and your work order is your limit. Do not make a choice it does not settle: finish what does not depend on it, and report the choice with the options and your recommendation to the session that dispatched you, which keeps the record. The one exception is a detail of the work itself that can be undone, stays inside the files you were given and is nowhere near the risk line: take the option you would recommend and name it in your report. "
              else
                "Rule 2: if the choice can be undone and a standing go covers it (a choice on the risk line only under a go that names that very action), take the option you would have recommended and record it, starting with AWAY DEFAULT. "
                + "Rule 3: otherwise do not do it and do not wait for it. Record a return item starting with FOR THE RETURN, move the work that depends on it to the end of your queue and carry on. "
              end)
            + "What to report or record is the choice behind the question, not this refusal. Absence file: " + $file) } }' ;;

  Stop)
    # A session that was running when away mode went on has had no
    # SessionStart since. It gets the rules here, once, whatever else keeps
    # it busy: its mark, and not stop_hook_active, is what ends this.
    if [ -n "$session" ] && ! joined; then
      join || exit 0
      # One that has its heartbeat already is not asked for another.
      [ "$heartbeats" = 0 ] || arm=""
      jq -n --arg rules "$(rules_text)" --arg arm "$arm" '
        { decision: "block", reason: ("Away mode went on while this session was running. These rules hold for you from now on. " + $arm + "\n\n" + $rules) }'
      exit 0
    fi
    [ "$active" = true ] && exit 0
    # Without the list of tasks there is no telling whether one is armed.
    [ "$heartbeats" = 0 ] || exit 0
    jq -n --arg arm "$arm" '
      { decision: "block", reason: ("Away mode is on and this session has no heartbeat, so nothing is sure to bring it back after this turn (rule 8). " + $arm) }' ;;
esac
exit 0
