#!/bin/bash
# PreCompact hook: log the compaction, then steer its summary.
#
# Claude Code uses this hook's stdout as instructions for the compaction
# summary, cut at 10,000 characters per hook, and reads exit 2 as "block the
# compaction". This hook never blocks: every path exits 0, and a log that
# cannot be written is not an error.

input=$(cat)
logfile="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/compaction.log"

# trigger is "manual" (/compact) or "auto" (the auto-compact window, and idle
# compaction).
if command -v jq >/dev/null 2>&1; then
  trigger=$(printf '%s' "$input" | jq -r '.trigger // empty' 2>/dev/null)
  session=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
  cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
else
  # Plain strings only: an escaped quote inside a value cuts it short.
  trigger=$(printf '%s' "$input" | sed -n 's/.*"trigger"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  session=$(printf '%s' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  cwd=$(printf '%s' "$input" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi

# One compaction, one log line: a directory name can hold a newline.
ctl=$'\n\r\t'
trigger=${trigger//[$ctl]/ }; session=${session//[$ctl]/ }; cwd=${cwd//[$ctl]/ }

{ echo "[$(date '+%Y-%m-%d %H:%M:%S %z')] compaction trigger=${trigger:-unknown} cwd=${cwd:-unknown} session=${session:-unknown}" >> "$logfile"; } 2>/dev/null

# The Director lines go out only where Director is installed and not switched
# off: a session without it has no handoff id to keep. DIRECTOR_DISABLE is
# read by Director's own rule: only 1 and true, in any case and with space
# around them ignored, switch it off.
director_keep=""
director_drop=""
director_off=$(printf '%s' "${DIRECTOR_DISABLE:-}" | tr '[:upper:]' '[:lower:]' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if command -v director >/dev/null 2>&1 && [ "$director_off" != 1 ] && [ "$director_off" != true ]; then
  director_keep="- the id of your own last Director handoff, and the id and time of the last log entry you read;
"
  director_drop=", and the Director digest, which the log still holds"
fi

cat <<EOF
Instructions for this compaction summary.

Keep the following, with every id (log id, commit, branch, PR number, path) word for word:
- who you are: your role, your workstream name, and the directory or worktree you work in;
${director_keep}- what you were doing when the compaction came, and the next step;
- what is in flight: branches with their head commits, open PR numbers, background agents and shell tasks still running and what each is for, timers armed;
- what you wait on, and from whom;
- the user's instructions and corrections from this session that are not yet recorded anywhere, in their words.

Leave out: tool output already acted on, file contents, review findings already fixed or recorded${director_drop}.
EOF
exit 0
