#!/usr/bin/env bash
# Sandboxed Gemini review lane for delegate-build Phase 4.
# Wraps Google's Antigravity CLI, `agy -p` (model pinned from roster.conf), in
# srt (@anthropic-ai/sandbox-runtime), mirroring kimi-review.sh: the repo is
# readable but not writable unless it sits under a writable root, writes are
# confined to one folder of agy's state dir + temp space, outbound network to
# the three Google hosts agy needs (model API, token refresh, sign-in check)
# and loopback.
# It runs the unmodified agy binary because that is what Antigravity's terms
# allow: agy may be called headless from another harness, while its login may
# not be used inside a third-party client such as OpenCode.
#
# Two boundaries. agy's own rules deny its file-writing tool; srt repeats that
# at the OS layer and is the one that holds for shell commands. Shell commands
# are all allowed on purpose: a rule per command (`command(git diff)`) refuses
# the compound commands the model writes, and a refusal can end the run with
# exit 0 and an empty report (see the check at the end).
#
# What the srt settings carry, and why:
#   allowWrite on ~/.gemini/antigravity-cli/brain only: agy saves long command
#     output there for the model to read back. The rest of the state dir holds
#     its settings, helper programs (bin/), skills and other sessions'
#     conversations, which steer or run in later, unsandboxed sessions. agy
#     logs that it cannot save the conversation or a refreshed token and works
#     on.
#   denyRead on agy's daemon dir: the port and token of any agy session running
#     outside this sandbox.
#   enableWeakerNetworkIsolation: agy is a Go program and verifies TLS through
#     macOS's trustd, which srt blocks by default. srt documents this switch as
#     a possible exfiltration path through trustd.
#   allowPty: agy runs every shell command in a pseudo-terminal, and no switch
#     for it was found. srt's rule covers every /dev/ttys*, so the reviewer can
#     reach the user's other open terminals; settings cannot narrow it.
#   allowLocalBinding: agy starts a private local server. srt opens loopback
#     and listening on any interface together, so as in the Kimi lane a
#     deliberate escape through a local service is not contained.
set -euo pipefail

dry_run=""
if [ "${1-}" = "--dry-run" ]; then dry_run=1; shift; fi

[ $# -eq 1 ] || { echo "usage: gemini-review.sh [--dry-run] \"<review prompt>\"" >&2; exit 2; }

# --dry-run assembles and prints the command without running it, so the pin
# can be verified on a machine that has no sandbox runtime installed.
if [ -z "$dry_run" ]; then
  command -v srt >/dev/null 2>&1 || {
    echo "gemini-review: srt not found — install: npm i -g @anthropic-ai/sandbox-runtime" >&2
    echo "gemini-review: refusing to run the Gemini reviewer unsandboxed" >&2
    exit 127
  }
  command -v agy >/dev/null 2>&1 || {
    echo "gemini-review: agy (Antigravity CLI) not found on PATH" >&2
    exit 127
  }
fi

# Physical path first, then walk up: the skill dir is reached through a symlink
# (see kimi-review.sh).
dir="$(CDPATH='' cd -P -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
root="$(CDPATH='' cd -P -- "$dir/../.." && pwd -P)"

# The model comes from roster.conf through its one reader; a config fault exits
# 78 there and here. agy's model ids carry the effort (gemini-4-neon-high), so
# this lane has one key and no effort key. agy refuses an id it does not know.
reader="$root/bin/roster-get"
[ -x "$reader" ] || {
  echo "gemini-review: roster reader not found or not executable at $reader" >&2
  exit 78
}
gemini_model="$("$reader" GEMINI_REVIEWER_MODEL)" || exit 78

# DIRECTOR_DISABLE=1 DIRECTOR_BIN=/dev/null below, and the director sentence
# here: the same two-layer Director kill as the Kimi lane. Director is my
# separate session-coordination CLI, not part of this repo; without it both
# cost nothing. The skills sentence is there because agy loads ~/.agents/skills,
# delegate-build included.
preamble="You run READ-ONLY under an OS sandbox: any write outside temp space \
and your own state folder is mechanically rejected. Never run the 'director' CLI or any other \
state-writing command. Do the review yourself: load no skill and start no \
subagent. Print your complete verdict as your final message — the session that \
launched you records it."

# Handed over in the environment, not inlined: see kimi-review.sh.
export GEMINI_REVIEW_PROMPT="$preamble $1"

# --no-server: a private server inside this sandbox. A shared agy server runs
#   outside it.
# agentMode "" is agy's name for its default mode. Pinned, because `agy -p`
#   otherwise runs in auto mode, which edits the workspace without asking.
# toolPermission: pinned, because the user's own "strict" would refuse even the
#   tools allowed here.
# useG1Credits false: past the plan's quota the lane stops instead of spending
#   the user's prepaid AI credits.
# enableTerminalSandbox false: agy's own sandbox is sandbox-exec too, and that
#   cannot nest inside srt.
# --settings applies to this run only; agy never saves it.
agy_settings='{"agentMode":"","toolPermission":"request-review","useG1Credits":false,"enableTerminalSandbox":false,"permissions":{"allow":["command(*)","read_file(*)"],"deny":["write_file(*)"]}}'

# \$GEMINI_REVIEW_PROMPT is escaped so the INNER shell expands it, not this one.
cmd="DIRECTOR_DISABLE=1 DIRECTOR_BIN=/dev/null agy --no-server --model $(printf '%q' "$gemini_model") --settings '$agy_settings' -p \"\$GEMINI_REVIEW_PROMPT\""

if [ -n "$dry_run" ]; then
  printf '%s\n' "$cmd"
  exit 0
fi

# mktemp, not a hand-built name (see kimi-review.sh).
report="$(mktemp "${TMPDIR:-/tmp}/gemini-review-XXXXXX")"
echo "gemini-review: tee'ing report to $report" >&2

# No exec: the pipeline needs this shell. pipefail propagates srt's status, and
# set -e ends the script on it.
srt --settings "$dir/gemini-srt-settings.json" -c "$cmd" < /dev/null | tee "$report"

# agy can exit 0 with nothing on stdout when a tool it needed was refused. An
# empty report must never read as a clean review. A refusal can also leave a
# partial report, which this check passes: agy names the refused tool on stderr.
grep -q '[^[:space:]]' "$report" || {
  echo "gemini-review: agy exited 0 but wrote no report; this is a failed run, not a clean review (its reason is above)" >&2
  exit 1
}
