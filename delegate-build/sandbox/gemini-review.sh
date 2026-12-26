#!/usr/bin/env bash
# Sandboxed Gemini review lane for delegate-build Phase 4.
# Wraps Google's Antigravity CLI, `agy -p` (model pinned from roster.conf), in
# srt (@anthropic-ai/sandbox-runtime), mirroring kimi-review.sh: the repo is
# readable but not writable unless it sits in temp space, the only writable
# root, and outbound network is confined to the three Google hosts agy needs
# (model API, token refresh, sign-in check) and loopback.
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
#   no write access to agy's state dir (~/.gemini/antigravity-cli): it holds
#     settings, helper programs, skills and every session's transcripts and
#     plans, which steer or run in later, unsandboxed sessions. agy works
#     without it: the conversation and a refreshed token are not saved, and
#     long command output is cut with no saved copy, which the preamble tells
#     the reviewer.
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
preamble="You run READ-ONLY under an OS sandbox: any file write outside temp \
space is mechanically rejected. Long command output is cut, so read a big diff \
file by file. Never run the 'director' CLI or any other \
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
# --log-file: agy cannot write its own log folder here and would print the log on
#   stderr, over the one notice there that matters (see the end).
# enableTerminalSandbox false: agy's own sandbox is sandbox-exec too, and that
#   cannot nest inside srt.
# --settings applies to this run only; agy never saves it.
agy_settings='{"agentMode":"","toolPermission":"request-review","useG1Credits":false,"enableTerminalSandbox":false,"permissions":{"allow":["command(*)","read_file(*)"],"deny":["write_file(*)"]}}'

# \$GEMINI_REVIEW_PROMPT and \$GEMINI_REVIEW_LOG are escaped so the INNER shell
# expands them, not this one.
cmd="DIRECTOR_DISABLE=1 DIRECTOR_BIN=/dev/null agy --no-server --model $(printf '%q' "$gemini_model") --settings '$agy_settings' --log-file \"\$GEMINI_REVIEW_LOG\" -p \"\$GEMINI_REVIEW_PROMPT\""

if [ -n "$dry_run" ]; then
  printf '%s\n' "$cmd"
  exit 0
fi

# mktemp, not a hand-built name (see kimi-review.sh). A directory, because three
# files go in it: the report, agy's stderr and agy's log.
out="$(mktemp -d "${TMPDIR:-/tmp}/gemini-review-XXXXXX")"
report="$out/report.md"
export GEMINI_REVIEW_LOG="$out/agy.log"
echo "gemini-review: tee'ing report to $report" >&2

# No exec: the pipeline needs this shell. pipefail propagates srt's status.
rc=0
srt --settings "$dir/gemini-srt-settings.json" -c "$cmd" < /dev/null 2> "$out/stderr.txt" | tee "$report" || rc=$?
cat "$out/stderr.txt" >&2
[ "$rc" -eq 0 ] || exit "$rc"

# agy can exit 0 with nothing on stdout when a tool it needed was refused. An
# empty report must never read as a clean review.
grep -q '[^[:space:]]' "$report" || {
  echo "gemini-review: agy exited 0 but wrote no report; this is a failed run, not a clean review (its reason is above)" >&2
  exit 1
}

# A refusal beside a non-empty report would mean a partial review, and agy says
# so on stderr only. Carry whatever is there into the report, which is what gets
# read. Its blocked telemetry upload is not news.
notice="$(grep '[^[:space:]]' "$out/stderr.txt" | grep -v 'play\.googleapis\.com/log' || true)"
if [ -n "$notice" ]; then
  printf '\n[gemini-review: agy wrote the following to stderr. If it names a refused tool, this report may be partial.]\n%s\n' "$notice" | tee -a "$report"
fi
