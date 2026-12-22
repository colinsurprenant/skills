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
# file, in a real `.local` folder that belongs to the project's own checkout,
# and git does not track it. One that arrives with a clone, a pull, a checkout
# or a submodule switches nothing on. When git cannot be asked, the file does
# not count either. The check is made each time this script runs, and says
# nothing about a file that is replaced afterwards.
#
# Every path exits 0. A file that does not count is reported as one line on
# stdout, which reaches the session at SessionStart only. Without jq the
# event is not known, so the line then goes out at every event. A project
# whose path holds a tab or a line break is not supported: the events stay
# silent there, and --where says why.
#
#   away-mode.sh --where [dir]
#
# prints where the absence file of the project at dir (default:
# CLAUDE_PROJECT_DIR, else the current directory) lives and whether it is in force, one `key<TAB>value` per line.
# The away-mode skill and bin/doctor read it, so the lookup exists once.

FILE_NAME="away-mode.md"
READY_NAME="away-mode.ready.md"
RETURN_NAME="away-mode-return.md"

# One line stays one line: a path can hold a line break.
ctl=$'\n\r\t'
nl=$'\n'
tab=$'\t'
cr=$'\r'
flat() { printf '%s' "${1//[$ctl]/ }"; }

# Git is asked whether it tracks the file, so nothing inherited from the
# environment may change where it looks or how it reads a path. Every GIT_
# variable goes, whatever it is, except the ones that only say where git's
# own configuration and programs are.
for v in $(compgen -e); do
  case "$v" in
    GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_NOSYSTEM|GIT_EXEC_PATH) ;;
    GIT_*) unset "$v" ;;
  esac
done

# The rules sit beside this script in the clone, and the script is reached
# through a link, so follow the link before looking.
self="${BASH_SOURCE[0]}"
while [ -L "$self" ]; do
  t="$(readlink "$self")"
  case "$t" in /*) self="$t" ;; *) self="$(dirname "$self")/$t" ;; esac
done
rules_dir="$(CDPATH='' cd -P -- "$(dirname "$self")/../away-mode/rules" 2>/dev/null && pwd -P)"

# True when dir or one of its parents holds a .git entry, a dangling link
# included: that is a git project whose repository cannot be reached.
under_dotgit() {
  local d="$1"
  while :; do
    { [ -e "$d/.git" ] || [ -L "$d/.git" ]; } && return 0
    [ "$d" = / ] || [ "$d" = . ] || [ -z "$d" ] && return 1
    d="$(dirname "$d")"
  done
}

# marker_between <dir> <top>: true when a directory from dir up to top, top
# itself left out, holds a .git entry. Git skips one it cannot use (a
# dangling link, an empty folder) and answers for the checkout around it,
# which is not the project that directory is in.
marker_between() {
  local d="$1"
  while [ ! "$d" -ef "$2" ] && [ "$d" != / ] && [ "$d" != . ] && [ -n "$d" ]; do
    { [ -e "$d/.git" ] || [ -L "$d/.git" ]; } && return 0
    d="$(dirname "$d")"
  done
  return 1
}

# physical <dir>: sets phys to the directory's physical path, and fails when
# it cannot be entered. The "x" keeps a line break at the end of a name from
# going with the one a command substitution drops.
physical() {
  phys="$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P && printf x)" || { phys=""; return 1; }
  phys="${phys%x}"; phys="${phys%$nl}"
}

# locate <dir>: sets root (where .local lives), in_git (1 when git answered
# for it) and git_unsure (1 when this looks like a git project and git did
# not answer). Where the repository's git directory is the main checkout's
# own .git folder, the root is that main checkout, so that every worktree
# sees the same file. A worktree of a bare repository, and one of a
# repository whose git directory is kept somewhere else (as a submodule's
# usually is), give no way to name a main checkout: there the worktree's own
# top level is the root. A submodule that keeps its own .git folder is an
# ordinary repository here.
locate() {
  local start top common cand
  if physical "$1"; then start="$phys"; else start="$1"; fi
  # A path with a tab or a line break cannot be printed whole, so nothing is
  # looked for under one, as given or once its links are followed.
  path_bad=0
  case "$1$start" in *[$ctl]*) path_bad=1 ;; esac
  root="$start"; in_git=0; git_unsure=0
  if [ "$path_bad" = 1 ]; then
    :
  elif command -v git >/dev/null 2>&1 && top="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] &&
       ! marker_between "$start" "$top"; then
    in_git=1; root="$top"
    # Asked from the top level, the answer is ".git" or an absolute path.
    common="$(git -C "$top" rev-parse --git-common-dir 2>/dev/null)"
    case "$common" in /*) ;; *) common="$top/$common" ;; esac
    if physical "$common" && [ "$(basename "$phys")" = .git ]; then
      case "$phys" in
        # A main checkout this script cannot name: the project is not
        # supported, and no worktree of it gets a file of its own instead.
        *[$ctl]*) path_bad=1 ;;
        *) cand="$(dirname "$phys")"
           [ "$(git -C "$cand" rev-parse --show-toplevel 2>/dev/null)" = "$cand" ] && root="$cand" ;;
      esac
    fi
  elif under_dotgit "$start"; then
    git_unsure=1
  fi
  local_dir="$root/.local"
  file="$local_dir/$FILE_NAME"
}

# folder_problem: what keeps any file in the .local folder from counting.
# Sets dir_code to "" when nothing does, and dir_why to the words for it.
folder_problem() {
  dir_code=""; dir_why=""
  if [ -L "$local_dir" ]; then
    dir_code=link; dir_why="it is a symbolic link"
  elif [ -e "$local_dir" ] && [ ! -d "$local_dir" ]; then
    dir_code=notdir; dir_why="it is not a folder"
  elif [ "$git_unsure" = 1 ]; then
    dir_code=unsure; dir_why="this is a git project and git could not be asked about it"
  elif [ "$in_git" = 1 ] && git -C "$root" ls-files -s -- ':(icase).local' 2>/dev/null |
       grep -q -i -E "^160000 [0-9a-f]+ [0-9]${tab}\.local\$"; then
    # The folder itself recorded as a submodule, whether it is there yet or
    # not and with or without a repository in it: the index holds it as one
    # entry and says nothing of its files. A submodule further down, under
    # the folder, says nothing against the folder.
    dir_code=foreign; dir_why="it is not part of the project's own checkout (a submodule or a nested repository)"
  elif [ ! -d "$local_dir" ]; then
    :
  elif [ "$in_git" = 1 ]; then
    # A folder that is a repository of its own (a nested clone) keeps its
    # files out of this checkout's index, tracked or not. So does one with a
    # .git entry git cannot use, which git would answer for as if it were
    # part of the checkout around it.
    if [ -e "$local_dir/.git" ] || [ -L "$local_dir/.git" ] ||
       { [ -x "$local_dir" ] && [ "$(git -C "$local_dir" rev-parse --show-toplevel 2>/dev/null)" != "$root" ]; }; then
      dir_code=foreign; dir_why="it is not part of the project's own checkout (a submodule or a nested repository)"
    fi
  elif [ -e "$local_dir/.git" ] || [ -L "$local_dir/.git" ] ||
       { [ -f "$local_dir/HEAD" ] && [ -d "$local_dir/objects" ] && [ -d "$local_dir/refs" ]; } ||
       git -C "$local_dir" rev-parse --git-dir >/dev/null 2>&1; then
    # Outside git nothing says where a file came from, except a folder that
    # is itself a repository, bare or not: its files came with it. The look
    # of a bare repository is tested by hand too, for when git is not there
    # to ask.
    dir_code=clone; dir_why="it is a git repository of its own"
  fi
  # Last, so that what git says about the folder comes first: a folder that
  # cannot be listed or entered. Nothing in it can be relied on.
  if [ -z "$dir_code" ] && [ -d "$local_dir" ] && { [ ! -r "$local_dir" ] || [ ! -x "$local_dir" ]; }; then
    dir_code=closed; dir_why="it cannot be read"
  fi
}

# judge <file name>: whether that file in the .local folder counts. Sets state
# to off (no such file), on (it counts) or refused, and why for a refusal. The
# absence file, the file being prepared and the return list all pass here.
judge() {
  local name="$1" path="$local_dir/$1" rc
  state=off; why=""
  [ -e "$path" ] || [ -L "$path" ] || return 0
  state=refused
  case "$path" in
    *[$ctl]*) why="its path holds a tab or a line break"; return 0 ;;
  esac
  folder_problem
  case "$dir_code" in
    link)    why="its folder is a symbolic link"; return 0 ;;
    foreign) why="its folder is not part of the project's own checkout (a submodule or a nested repository)"; return 0 ;;
    clone)   why="its folder is a git repository of its own, so the file may have come with a clone"; return 0 ;;
    closed)  why="its folder cannot be read"; return 0 ;;
  esac
  if [ -L "$path" ] || [ ! -f "$path" ]; then
    why="it is not a regular file"
  elif [ ! -r "$path" ]; then
    # Nothing in a file that cannot be read can be followed, so it switches
    # nothing on, at the events and for --where alike.
    why="it cannot be read"
  elif [ "$dir_code" = unsure ]; then
    why="this is a git project and git could not be asked whether it tracks the file"
  elif [ "$in_git" = 1 ]; then
    # Matched without regard to case: on a file system that ignores case, a
    # tracked .LOCAL/Away-Mode.md is this same file.
    git -C "$root" ls-files --error-unmatch -- ":(icase).local/$name" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0) why="git tracks it, and a tracked file can arrive with a clone or a pull" ;;
      1) state=on ;;
      *) why="git could not say whether it tracks the file" ;;
    esac
  else
    state=on
  fi
}

# unwritten <file name>: for a name in the folder that no file has, what
# would keep a file written under it from counting. Sets gone_why, to ""
# when nothing would. Asked for whoever is about to write there, by --where
# and for the return list at SessionStart: an absence file that is not there
# switches nothing on at the events. A folder with a problem of its own is
# reported as that, and not here.
unwritten() {
  local rc
  gone_why=""
  [ "$in_git" = 1 ] && [ -z "$dir_code" ] || return 0
  git -C "$root" ls-files --error-unmatch -- ":(icase).local/$1" >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) gone_why="no file is there, and git tracks that name, so a file written under it would be tracked" ;;
    1) ;;
    *) gone_why="no file is there, and git could not say whether it tracks that name" ;;
  esac
}

# judge_list: the return list, which --where and SessionStart both report.
# Sets list to none, ok or refused, and list_why for a refusal. Its state and
# why are its own, so what was said of the absence file stands.
judge_list() {
  local state why
  judge "$RETURN_NAME"
  case "$state" in off) list=none ;; on) list=ok ;; *) list=refused ;; esac
  list_why="$why"
  if [ "$state" = off ]; then
    unwritten "$RETURN_NAME"
    if [ -n "$gone_why" ]; then list=refused; list_why="$gone_why"; fi
  fi
}

# ask_ignored: whether git ignores the folder itself. Sets ignored to yes,
# no, outside (not a git project) or "" (there is no folder yet, or git did
# not say), and exclude_path to the repository's own exclude file, the one
# that is never committed. The folder and not the names in it: no rule can
# let a file back in under a folder that is excluded, so the answer holds for
# every name used later. No slash after .local, since with one git takes a
# rule for `.local/*` for the folder's own, and asked of the rules alone
# (--no-index), since a file git tracks in the folder would otherwise make it
# read as not ignored.
ask_ignored() {
  local rc
  ignored=""; exclude_path=""
  if [ "$in_git" != 1 ]; then ignored=outside; return 0; fi
  exclude_path="$(git -C "$root" rev-parse --git-path info/exclude 2>/dev/null)"
  case "$exclude_path" in
    *[$ctl]*) exclude_path="" ;;
    ''|/*) ;;
    *) exclude_path="$root/$exclude_path" ;;
  esac
  # A rule for a folder says nothing of a path that is not one yet.
  [ -d "$local_dir" ] || return 0
  git -C "$root" check-ignore --no-index -q -- .local >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) ignored=yes ;;
    1) ignored=no ;;
  esac
}

# free_name <stem>: <stem>-<date>.md in the folder, with the time and then a
# number added until the name is one that no file has and git does not
# track. Sets free to its path, or to "" when none of them is free.
free_name() {
  local stem="$1" day clock cand
  free=""
  day="$(date +%Y-%m-%d)"; clock="$(date +%H%M%S)"
  for cand in "$stem-$day" "$stem-$day-$clock" "$stem-$day-$clock-2" "$stem-$day-$clock-3"; do
    if [ -e "$local_dir/$cand.md" ] || [ -L "$local_dir/$cand.md" ]; then continue; fi
    unwritten "$cand.md"
    [ -n "$gone_why" ] && continue
    free="$local_dir/$cand.md"
    return 0
  done
}

# list_ended: the away-mode-ended-*.md files in the folder that count, which
# are the files an off leaves behind. Sets the array ended_all. Called
# before the three files are judged: it uses judge itself.
list_ended() {
  local f
  ended_all=()
  for f in "$local_dir"/away-mode-ended-*.md; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    judge "${f##*/}"
    [ "$state" = on ] || continue
    ended_all[${#ended_all[@]}]="$f"
  done
}

# usable <file>: a regular file that can be read and holds something.
usable() { [ -f "$1" ] && [ -s "$1" ] && [ -r "$1" ]; }

if [ "${1:-}" = "--where" ]; then
  locate "${2:-${CLAUDE_PROJECT_DIR:-$PWD}}"
  # The lines below are read as paths. One that holds a tab or a line break
  # cannot be printed whole, so such a project gets no path and no state that
  # could be acted on, and no file in it is judged.
  case "$local_dir" in *[$ctl]*) path_bad=1 ;; esac
  if [ "$path_bad" = 1 ]; then
    state=refused; why="the project's path holds a tab or a line break, which away mode does not support"
    ready=0; ready_why="$why"; list=refused; list_why="$why"; dir_why="$why"
    local_dir=""; file=""; ready_path=""; list_path=""; ended_path=""; archive_path=""; ended_all=()
    ignored=""; exclude_path=""
  else
    # Each of the three files answers for itself, and a name that no file has
    # answers too: where git still tracks it, a file written under it would
    # not count, so whoever is about to write one is told here. The folder's
    # own problem, known before anything is written there, is dir_problem.
    folder_problem
    # No archive name is offered in a folder with a problem of its own, and
    # nothing is said of what git ignores: nothing could be asked about a
    # name there.
    ended_path=""; archive_path=""; ended_all=(); ignored=""; exclude_path=""
    if [ -z "$dir_code" ]; then
      list_ended
      free_name "away-mode-ended"; ended_path="$free"
      free_name "${RETURN_NAME%.md}"; archive_path="$free"
      ask_ignored
    fi
    judge "$READY_NAME"; ready=0; [ "$state" = on ] && ready=1; ready_why="$why"
    if [ "$state" = off ]; then unwritten "$READY_NAME"; ready_why="$gone_why"; fi
    judge_list
    judge "$FILE_NAME"
    if [ "$state" = off ]; then
      unwritten "$FILE_NAME"
      if [ -n "$gone_why" ]; then state=refused; why="$gone_why"; fi
    fi
    folder_problem
    ready_path="$local_dir/$READY_NAME"; list_path="$local_dir/$RETURN_NAME"
  fi
  printf 'state\t%s\n' "$state"
  printf 'reason\t%s\n' "$why"
  printf 'dir\t%s\n' "$(flat "$local_dir")"
  printf 'dir_problem\t%s\n' "$dir_why"
  printf 'file\t%s\n' "$(flat "$file")"
  printf 'ready_file\t%s\n' "$(flat "$ready_path")"
  printf 'ready\t%s\n' "$ready"
  printf 'ready_reason\t%s\n' "$ready_why"
  printf 'return_list\t%s\n' "$(flat "$list_path")"
  printf 'return_list_state\t%s\n' "$list"
  printf 'return_list_reason\t%s\n' "$list_why"
  for f in ${ended_all[@]+"${ended_all[@]}"}; do
    printf 'ended\t%s\n' "$(flat "$f")"
  done
  printf 'ended_file\t%s\n' "$(flat "$ended_path")"
  printf 'return_archive\t%s\n' "$(flat "$archive_path")"
  printf 'ignored\t%s\n' "$ignored"
  printf 'exclude_file\t%s\n' "$exclude_path"
  printf 'rules\t%s\n' "$(flat "$rules_dir")"
  exit 0
fi

input=$(cat)

# CLAUDE_PROJECT_DIR is the directory the session started in, and stays there
# when the session enters a worktree. Without it, the hook's own directory.
locate "${CLAUDE_PROJECT_DIR:-$PWD}"
# A project path this script cannot print whole: no file is looked for, and
# --where says why, so the skill never turns away mode on there.
[ "$path_bad" = 1 ] && exit 0
judge "$FILE_NAME"
[ "$state" = off ] && exit 0

shown="$(flat "$file")"

# Everything past this point reads the event from the hook input, and only a
# JSON parser reads that soundly: the input carries free text (a tool's
# input, the last message) that can hold any field name.
stops='"When the folder stops counting" in the away-mode skill'
refusal="away-mode hook: the absence file at $shown does NOT count, because $why. Away mode is not on, and no standing go in that file applies. A session that was working under it goes by $stops."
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
    (if (.session_crons | type) == "array" then (.session_crons | length) else 0 end),
    (.agent_id != null)
  ] | map(tostring) | join("\u001f")' 2>/dev/null)"
IFS="$sep" read -r event tool mode active has_tasks has_crons n_tasks n_crons in_agent <<< "$fields"

if [ "$state" = refused ]; then
  [ "$event" = SessionStart ] && echo "$refusal"
  exit 0
fi

# read_blocks: the blocks the absence file declares. A name is matched
# against the list and never used to build a path. Names this feature does
# not ship are counted, and only the first few are shown: the whole block has
# to stay under the size Claude Code allows a hook's output. Only
# SessionStart prints blocks, so only it reads them.
read_blocks() {
  local line_bytes pair declared name
  want_line=0; want_channel=0; want_ledger=0; unknown=""; n_unknown=0; cut_short=0
  # The line is split with sed and tr: bash 3.2 takes minutes to substitute
  # in a string of a few thousand characters. A line longer than 65,536 bytes
  # is read up to there and reported, since a block named past that point is
  # not seen.
  line_bytes=$(grep -m1 -E '^Blocks:' "$file" 2>/dev/null | wc -c)
  declared="$(grep -m1 -E '^Blocks:' "$file" 2>/dev/null | head -c 65536 | sed 's/^Blocks://' | tr ',\r\t' '   ')"
  read -r -a names <<< "$declared"
  if [ "$((line_bytes))" -gt 65536 ]; then
    cut_short=1
    # The last name read is whole when the cut falls on a separator or just
    # before one. Otherwise it may be the start of a longer name: drop it.
    pair="$(grep -m1 -E '^Blocks:' "$file" 2>/dev/null | cut -b 65536-65537)"
    case "${pair:0:1}" in ' '|','|"$tab"|"$cr") return 0 ;; esac
    case "${pair:1:1}" in ' '|','|"$tab"|"$cr"|'') return 0 ;; esac
    [ "${#names[@]}" -gt 0 ] && unset "names[$(( ${#names[@]} - 1 ))]"
  fi
}
count_blocks() {
  local name
  for name in ${names[@]+"${names[@]}"}; do
    case "$name" in
      line)    want_line=1 ;;
      channel) want_channel=1 ;;
      ledger)  want_ledger=1 ;;
      none)    ;;
      *) n_unknown=$((n_unknown+1))
         [ "$n_unknown" -le 3 ] || continue
         case "$name" in
           *[!A-Za-z0-9_-]*) unknown="$unknown (a name with other characters)" ;;
           *) unknown="$unknown \`${name:0:32}\`" ;;
         esac ;;
    esac
  done
}

case "$event" in
  SessionStart)
    read_blocks
    count_blocks
    echo "AWAY MODE IS ON for this project. This text comes from the away-mode hook in this machine's Claude Code settings, which prints it while the absence file below exists."
    echo "Absence file: $shown"
    # The return list is judged here too, with or without a ledger: one that
    # does not count ends the absence for a session, as at a heartbeat.
    judge_list
    if [ "$want_ledger" = 1 ]; then
      echo "Record: the Director log (the \`ledger\` block below says how)"
    elif [ "$list" = refused ]; then
      echo "Record: none that can be used, for the reason in the next line"
    else
      echo "Record: $(flat "$local_dir/$RETURN_NAME") (the return list)"
    fi
    if [ "$list" = refused ]; then
      echo "away-mode hook: the return list at $(flat "$local_dir/$RETURN_NAME") does NOT count, because $list_why. Read nothing in it and write nothing to it, and take every standing go as ended: go by $stops."
    fi
    # Claude Code 2.1.353 sends no permission_mode at SessionStart (seen in a
    # live session), so this line prints only on a version that does.
    case "$mode" in
      default|acceptEdits|plan)
        echo "Permission mode: $mode. In this mode a permission prompt waits for an answer, and nobody is there to give one." ;;
      auto)
        echo "Permission mode: auto. After repeated blocks auto mode goes back to prompting, and such a prompt can wait for an answer." ;;
      bypassPermissions)
        echo "Permission mode: bypassPermissions. Some actions still prompt in this mode, and nobody is there to answer." ;;
      "") ;;
      *) echo "Permission mode: $mode." ;;
    esac
    if [ -z "$rules_dir" ] || ! usable "$rules_dir/core.md"; then
      echo "away-mode hook: the rules were not found beside the hook, so they were NOT loaded. Run bin/install from the clone the hook lives in."
      exit 0
    fi
    if ! usable "$rules_dir/subagent.md"; then
      echo "away-mode hook: the rules for sub-agents were not found beside the hook, so a sub-agent would get none. Run bin/install from the clone the hook lives in."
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
      if usable "$rules_dir/$block.md"; then
        cat "$rules_dir/$block.md"
      else
        echo "away-mode hook: the \`$block\` block is declared and its rules file is missing."
      fi
    done
    if [ "$n_unknown" -gt 0 ]; then
      echo
      echo "The absence file's Blocks line also names $n_unknown thing(s) this feature does not ship, starting with:${unknown}. The blocks are line, channel and ledger, so nothing was loaded for the rest."
    fi
    if [ "$cut_short" = 1 ]; then
      echo
      echo "away-mode hook: the absence file's Blocks line is longer than 65,536 bytes and only that much was read, so a block named after that was NOT loaded."
    fi
    ;;

  SubagentStart)
    [ -n "$rules_dir" ] && usable "$rules_dir/subagent.md" || exit 0
    jq -n --arg file "$shown" --rawfile rules "$rules_dir/subagent.md" '
      { hookSpecificOutput: { hookEventName: "SubagentStart",
          additionalContext: ("Absence file: " + $file + "\n\n" + $rules) } }'
    ;;

  PreToolUse)
    case "$tool" in AskUserQuestion|EnterPlanMode|ExitPlanMode) ;; *) exit 0 ;; esac
    jq -n --arg file "$shown" --arg rules "$(flat "${rules_dir:+$rules_dir/core.md}")" --arg agent "$in_agent" '
      { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny",
          permissionDecisionReason: (
            "Away mode is on: nobody is at the terminal to answer, so the away-mode hook refuses this call (rule 1). "
            + (if $agent == "true" then
                "You are a sub-agent, and your work order is your limit. Do not make a choice it does not settle: finish what does not depend on it, and report the choice with the options and your recommendation to the session that dispatched you, which keeps the record. The one exception is a detail of the work itself that can be undone, stays inside the files you were given and is nowhere near the risk line: take the option you would recommend and name it in your report. The thing to report is the choice behind the question, not this refusal. "
              else
                "Rule 2: if the choice can be undone and a standing go covers it (a choice on the risk line only under a go that names that very action), take the option you would have recommended and record it, starting with AWAY DEFAULT. "
                + "Rule 3: otherwise do not do it and do not wait for it. Record a return item starting with FOR THE RETURN, move the work that depends on it to the end of your queue and carry on. "
                + "The return item is the choice behind the question, not this refusal. "
              end)
            + "Absence file: " + $file + ". Rules: " + $rules + ".") } }'
    ;;

  Stop)
    # Already continuing because of a stop hook: let this one through.
    [ "$active" = true ] && exit 0
    # Without both lists there is no telling whether a wake is armed.
    [ "$has_tasks" = true ] && [ "$has_crons" = true ] || exit 0
    [ "$n_tasks" = 0 ] && [ "$n_crons" = 0 ] || exit 0
    jq -n --arg file "$shown" --arg stops "$stops" --arg rules "$(flat "${rules_dir:+$rules_dir/core.md}")" '
      { decision: "block",
        reason: (
          "No wake is armed. Away mode is on and this session has no scheduled task and no background task in flight, so nothing brings it back after this turn (rule 8). "
          + "Arm the heartbeat now: one recurring scheduled task at the cadence the absence file gives for the state of your queue. The away-mode skill has its prompt under \"The heartbeat\". If you have suspended this absence, it stays suspended: arm the suspended heartbeat instead, from " + $stops + ". Then end the turn. "
          + "Absence file: " + $file + ". Rules: " + $rules + ".") }'
    ;;
esac
exit 0
