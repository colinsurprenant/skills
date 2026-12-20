#!/bin/bash
# Away-mode hook for Claude Code. One script, registered under four events:
#
#   SessionStart   prints the away rules, so that a new session, a session
#                  after /clear and a session after a compaction all hold them
#   SubagentStart  gives a sub-agent the three rules that bind it
#   PreToolUse     denies the question tool and plan mode (rule 1), with a
#                  reason that names rules 2 and 3
#   Stop           blocks a turn end once when nothing is set to bring the
#                  session back (rule 8)
#
# Away mode is on while the absence file exists. In every event the first
# step is to look for that file, and with none this script prints nothing and
# exits 0: the feature costs a session nothing while it is off.
#
# The absence file is an authority document: it holds the standing goes. So
# this script is a trust boundary, and a file counts only when it is a regular
# file in a real `.local` directory that git does not track. One that arrives
# with a clone, a pull or a checkout switches nothing on. When git cannot be
# asked, the file does not count either.
#
# Every path exits 0. A problem is reported as one line on stdout, which
# reaches the session at SessionStart and nobody at the other events.
#
#   away-mode.sh --where [dir]
#
# prints where the absence file of the project at dir (default: the current
# directory) lives and whether it is in force, one `key<TAB>value` per line.
# The away-mode skill and bin/doctor read it, so the lookup exists once.

FILE_NAME="away-mode.md"
READY_NAME="away-mode.ready.md"
RETURN_NAME="away-mode-return.md"

# One line stays one line: a path can hold a line break.
ctl=$'\n\r\t'
flat() { printf '%s' "${1//[$ctl]/ }"; }

# The rules sit beside this script in the clone, and the script is reached
# through a link, so follow the link before looking.
self="${BASH_SOURCE[0]}"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t" ;; *) self="$(dirname "$self")/$t" ;; esac
done
rules_dir="$(CDPATH='' cd -P -- "$(dirname "$self")/../away-mode/rules" 2>/dev/null && pwd -P)"

# True when dir or one of its parents holds a .git entry.
under_dotgit() {
  local d="$1"
  while :; do
    [ -e "$d/.git" ] && return 0
    [ "$d" = / ] || [ "$d" = . ] || [ -z "$d" ] && return 1
    d="$(dirname "$d")"
  done
}

# locate <dir>: sets root (where .local lives), in_git (1 when git answered
# for it) and git_unsure (1 when this looks like a git project and git did
# not answer). In a git project the root is the main checkout, found through
# git's common directory, so that every worktree sees the same file. A
# submodule, or a worktree of a bare repository, has no main checkout to
# share: its own top level is the root.
locate() {
  local start top common cand
  start="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P)" || start="$1"
  root="$start"; in_git=0; git_unsure=0
  if command -v git >/dev/null 2>&1 && top="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ]; then
    in_git=1; root="$top"
    # Asked from the top level, the answer is ".git" or an absolute path.
    common="$(git -C "$top" rev-parse --git-common-dir 2>/dev/null)"
    case "$common" in /*) ;; *) common="$top/$common" ;; esac
    common="$(CDPATH='' cd -P -- "$common" 2>/dev/null && pwd -P)"
    if [ -n "$common" ] && [ "$(basename "$common")" = .git ]; then
      cand="$(dirname "$common")"
      [ "$(git -C "$cand" rev-parse --show-toplevel 2>/dev/null)" = "$cand" ] && root="$cand"
    fi
  elif under_dotgit "$start"; then
    git_unsure=1
  fi
  local_dir="$root/.local"
  file="$local_dir/$FILE_NAME"
}

# Sets state to on, off or refused, and why for a refusal.
judge() {
  local rc
  state=off; why=""
  [ -e "$file" ] || [ -L "$file" ] || return 0
  state=refused
  if [ -L "$local_dir" ]; then
    why="its folder is a symbolic link"
  elif [ -L "$file" ] || [ ! -f "$file" ]; then
    why="it is not a regular file"
  elif [ "$git_unsure" = 1 ]; then
    why="this is a git project and git could not be asked whether it tracks the file"
  elif [ "$in_git" = 1 ]; then
    # Matched without regard to case: on a file system that ignores case, a
    # tracked .LOCAL/Away-Mode.md is this same file.
    git -C "$root" ls-files --error-unmatch -- ":(icase).local/$FILE_NAME" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0) why="git tracks it, and a tracked file can arrive with a clone or a pull" ;;
      1) state=on ;;
      *) why="git could not say whether it tracks the file" ;;
    esac
  else
    state=on
  fi
}

if [ "${1:-}" = "--where" ]; then
  locate "${2:-${CLAUDE_PROJECT_DIR:-$PWD}}"
  judge
  ready=0; [ -f "$local_dir/$READY_NAME" ] && ready=1
  printf 'state\t%s\n' "$state"
  printf 'reason\t%s\n' "$why"
  printf 'dir\t%s\n' "$(flat "$local_dir")"
  printf 'file\t%s\n' "$(flat "$file")"
  printf 'ready_file\t%s\n' "$(flat "$local_dir/$READY_NAME")"
  printf 'ready\t%s\n' "$ready"
  printf 'return_list\t%s\n' "$(flat "$local_dir/$RETURN_NAME")"
  printf 'rules\t%s\n' "$(flat "$rules_dir")"
  exit 0
fi

input=$(cat)

# CLAUDE_PROJECT_DIR is the directory the session started in, and stays there
# when the session enters a worktree. Without it, the hook's own directory.
locate "${CLAUDE_PROJECT_DIR:-$PWD}"
judge
[ "$state" = off ] && exit 0

shown="$(flat "$file")"

# Everything past this point reads the event from the hook input, and only a
# JSON parser reads that soundly: the input carries free text (a tool's
# input, the last message) that can hold any field name.
refusal="away-mode hook: the absence file at $shown does NOT count, because $why. Away mode is not on, and no standing go in that file applies."
if ! command -v jq >/dev/null 2>&1; then
  # The event is not known here, so the line goes out at every event.
  if [ "$state" = refused ]; then
    echo "$refusal"
  else
    echo "away-mode hook: jq was not found, so the away rules were NOT loaded and the two guards are off, although an absence file is in force at $shown. Install jq."
  fi
  exit 0
fi

# Each string is passed on only when it is one of the values this script
# acts on, so nothing from the input is ever printed or compared as text.
sep=$'\037'
fields="$(printf '%s' "$input" | jq -r '
  def known($values): . as $v | if ($values | index($v)) != null then $v else "" end;
  [ (.hook_event_name | known(["SessionStart", "SubagentStart", "PreToolUse", "Stop"])),
    (.tool_name | known(["AskUserQuestion", "EnterPlanMode", "ExitPlanMode"])),
    (.permission_mode | known(["default", "plan", "acceptEdits", "auto", "dontAsk", "bypassPermissions"])),
    (.stop_hook_active == true),
    ((.background_tasks | type) == "array"), ((.session_crons | type) == "array"),
    (if (.background_tasks | type) == "array" then (.background_tasks | length) else 0 end),
    (if (.session_crons | type) == "array" then (.session_crons | length) else 0 end)
  ] | map(tostring) | join("\u001f")' 2>/dev/null)"
IFS="$sep" read -r event tool mode active has_tasks has_crons n_tasks n_crons <<< "$fields"

if [ "$state" = refused ]; then
  [ "$event" = SessionStart ] && echo "$refusal"
  exit 0
fi

# The blocks the absence file declares, in a fixed order. A name is matched
# against the list and never used to build a path.
want_line=0; want_channel=0; want_ledger=0; unknown=""
declared="$(grep -m1 -E '^Blocks:' "$file" 2>/dev/null)"
declared="${declared#Blocks:}"; declared="${declared//[,$ctl]/ }"
read -r -a names <<< "$declared"
for name in ${names[@]+"${names[@]}"}; do
  case "$name" in
    line)    want_line=1 ;;
    channel) want_channel=1 ;;
    ledger)  want_ledger=1 ;;
    none)    ;;
    *) case "$name" in
         *[!A-Za-z0-9_-]*) unknown="$unknown (a name with other characters)" ;;
         *) unknown="$unknown \`${name:0:32}\`" ;;
       esac ;;
  esac
done

case "$event" in
  SessionStart)
    echo "AWAY MODE IS ON for this project. This text comes from the away-mode hook in this machine's Claude Code settings, which prints it while the absence file below exists."
    echo "Absence file: $shown"
    if [ "$want_ledger" = 1 ]; then
      echo "Record: the Director log (the \`ledger\` block below says how)"
    else
      echo "Record: $(flat "$local_dir/$RETURN_NAME") (the return list)"
    fi
    # Claude Code 2.1.353 sends no permission_mode at SessionStart (seen in a
    # live session), so this line prints only on a version that does.
    case "$mode" in
      default|acceptEdits|plan)
        echo "Permission mode: $mode. In this mode a permission prompt waits for an answer, and nobody is there to give one." ;;
      auto)
        echo "Permission mode: auto. After repeated blocks auto mode goes back to prompting, and such a prompt can wait for an answer." ;;
      "") ;;
      *) echo "Permission mode: $mode." ;;
    esac
    if [ -z "$rules_dir" ] || [ ! -r "$rules_dir/core.md" ]; then
      echo "away-mode hook: the rules were not found beside the hook, so they were NOT loaded. Run bin/install from the clone the hook lives in."
      exit 0
    fi
    echo "Rules file: $(flat "$rules_dir/core.md")"
    echo
    cat "$rules_dir/core.md"
    for block in line channel ledger; do
      case "$block" in
        line)    [ "$want_line" = 1 ] || continue ;;
        channel) [ "$want_channel" = 1 ] || continue ;;
        ledger)  [ "$want_ledger" = 1 ] || continue ;;
      esac
      echo
      cat "$rules_dir/$block.md" 2>/dev/null || echo "away-mode hook: the \`$block\` block is declared and its rules file is missing."
    done
    if [ -n "$unknown" ]; then
      echo
      echo "The absence file's Blocks line also names${unknown}. This feature ships the blocks line, channel and ledger, so nothing was loaded for that."
    fi
    ;;

  SubagentStart)
    [ -n "$rules_dir" ] && [ -r "$rules_dir/subagent.md" ] || exit 0
    jq -n --arg file "$shown" --rawfile rules "$rules_dir/subagent.md" '
      { hookSpecificOutput: { hookEventName: "SubagentStart",
          additionalContext: ("Absence file: " + $file + "\n\n" + $rules) } }'
    ;;

  PreToolUse)
    case "$tool" in AskUserQuestion|EnterPlanMode|ExitPlanMode) ;; *) exit 0 ;; esac
    jq -n --arg file "$shown" --arg rules "$(flat "${rules_dir:+$rules_dir/core.md}")" '
      { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny",
          permissionDecisionReason: (
            "Away mode is on: nobody is at the terminal to answer, so the away-mode hook refuses this call (rule 1). "
            + "Rule 2: if the choice can be undone and sits inside a standing go, take the option you would have recommended and record it, starting with AWAY DEFAULT. "
            + "Rule 3: otherwise do not do it and do not wait for it. Record a return item starting with FOR THE RETURN, move the work that depends on it to the end of your queue and carry on. "
            + "The return item is the choice behind the question, not this refusal. "
            + "Absence file: " + $file + ". Rules: " + $rules + ".") } }'
    ;;

  Stop)
    # Already continuing because of a stop hook: let this one through.
    [ "$active" = true ] && exit 0
    # Without both lists there is no telling whether a wake is armed.
    [ "$has_tasks" = true ] && [ "$has_crons" = true ] || exit 0
    [ "$n_tasks" = 0 ] && [ "$n_crons" = 0 ] || exit 0
    jq -n --arg file "$shown" --arg rules "$(flat "${rules_dir:+$rules_dir/core.md}")" '
      { decision: "block",
        reason: (
          "No wake is armed. Away mode is on and this session has no scheduled task and no background task in flight, so nothing brings it back after this turn (rule 8). "
          + "Arm the heartbeat now: one recurring scheduled task at the cadence the absence file gives, once a day when the queue is empty. The away-mode skill has its prompt under \"The heartbeat\". Then end the turn. "
          + "Absence file: " + $file + ". Rules: " + $rules + ".") }'
    ;;
esac
exit 0
