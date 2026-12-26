#!/usr/bin/env bash
# Sandboxed Kimi review lane for delegate-build Phase 4.
# Wraps `opencode run` (model pinned from roster.conf) in srt
# (@anthropic-ai/sandbox-runtime):
# writes are confined to OpenCode's own state dirs + temp space, network to the
# Kimi API and the model catalogs (models.dev, models.opencode.ai). The repo
# stays readable but not writable, a checkout in temp space included
# (lane-settings.mjs, which names the one exception) —
# OpenCode has no OS-level sandbox of its own, and this lane runs an open-weight
# model headless, so the boundary must be mechanical, not model judgment.
# OpenCode 2 runs every session in a server process. --standalone spawns a
# private one inside this sandbox; without it, `run` uses the per-user
# background service, which runs outside the sandbox. The server needs a
# loopback port, and srt opens loopback for all ports or none, so the
# reviewer can reach every local service. What holds mechanically is the
# filesystem and egress boundary, which keeps an unattended reviewer off the
# tree under review; containing a deliberate escape through a local service
# is the container work's job, not this lane's. The settings close the
# three known routes to an unsandboxed agent: the OpenCode service password
# (service*.json*, writes denied too, since a rename inside its writable dir
# would carry it past the read deny), the Claude Code IDE tokens
# (~/.claude/ide) and the token of a running Antigravity CLI session
# (~/.gemini/antigravity-cli/daemon).
# The lane is named for the model family; the pinned model and the provider
# path behind it are roster.conf's to change.
set -euo pipefail

# The reviewer's git has to read the checkout this is started in, the one that
# gets the write block below. A caller's GIT_DIR (a git hook sets one) would send
# it to another repo, so every GIT_ variable goes but those that say where git's
# configuration and programs are and whether it looks past a mount point.
for v in ${!GIT_@}; do
  case "$v" in
    GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_NOSYSTEM|GIT_EXEC_PATH|GIT_DISCOVERY_ACROSS_FILESYSTEM) ;;
    *) unset "$v" ;;
  esac
done

dry_run=""
if [ "${1-}" = "--dry-run" ]; then dry_run=1; shift; fi

[ $# -eq 1 ] || { echo "usage: kimi-review.sh [--dry-run] \"<review prompt>\"" >&2; exit 2; }

# --dry-run assembles and prints the command without running it, so the pin
# can be verified on a machine that has no sandbox runtime installed.
if [ -z "$dry_run" ] && ! command -v srt >/dev/null 2>&1; then
  echo "kimi-review: srt not found — install: npm i -g @anthropic-ai/sandbox-runtime" >&2
  echo "kimi-review: refusing to run the Kimi reviewer unsandboxed" >&2
  exit 127
fi

# Resolve the script dir physically FIRST, then walk up: `dirname $0/../..`
# would be canonicalized textually against the logical path and land in
# ~/.claude/skills or ~/.agents/skills (the skill dir is reached through the
# ~/.claude/skills/delegate-build symlink from Claude Code and the
# ~/.agents/skills/delegate-build symlink from Codex). Two steps, both -P,
# reach the real repo root either way.
dir="$(CDPATH='' cd -P -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
root="$(CDPATH='' cd -P -- "$dir/../.." && pwd -P)"

# Model and reasoning variant come from roster.conf at the repo root — the
# single place models and efforts are set, so no pin lives in this file. Read
# through bin/roster-get, the one reader every consumer of roster.conf goes
# through: it validates the whole file (never `source`), refuses duplicate keys
# and empty values, and owns the message. Its exit status is 78 too, so a
# config fault reads the same from every lane.
reader="$root/bin/roster-get"
[ -x "$reader" ] || {
  echo "kimi-review: roster reader not found or not executable at $reader" >&2
  exit 78
}

kimi_model="$("$reader" KIMI_REVIEWER_MODEL)" || exit 78
# KIMI_REVIEWER_VARIANT is the provider-specific reasoning effort, passed as
# OpenCode 2's provider/model#variant suffix. The key must be present — an
# absent key is a config fault like any other — but an empty value is a real
# setting: no suffix, and the provider default applies.
kimi_variant="$("$reader" KIMI_REVIEWER_VARIANT)" || exit 78
model_arg="$kimi_model${kimi_variant:+#$kimi_variant}"

# Director is my separate session-coordination CLI, not part of this repo. If you
# don't have it these two layers cost nothing and can stay as-is.
# Two layers keep Director out of this lane (seen live: a `director emit`
# attempt was rejected by srt and lost a finished review's report):
#   1. DIRECTOR_DISABLE=1 — Director's opt-out: the OpenCode plugin registers
#      no handlers and every `director _hook` no-ops. DIRECTOR_BIN=/dev/null
#      beside it covers installs that predate the opt-out: sole resolution
#      candidate, non-executable, so every hook degrades to a no-op. No digest
#      injection, no fleet rows — the reviewer never hears about Director at
#      all. The plugin reads its server process's environment, so both reach
#      it only because the lane runs --standalone.
#   2. The preamble below — covers what the kill switch can't: Kimi reading
#      about the director CLI in ambient repo docs and trying it anyway.
# Deliver the verdict on stdout; the orchestrating session records it. Stdout
# is also tee'd to a temp report file (path announced on stderr at launch) so a
# finished review survives a killed run or an orchestrator that dies before
# recording it — the cheap substitute for the reviewer-side write channel that
# was considered and rejected.
preamble="You run READ-ONLY under an OS sandbox. Do not write to the repo or \
anywhere outside temp space: almost every such write is mechanically rejected, \
and a rejected action can kill your process. Never run the 'director' CLI or \
any other state-writing command. Print your complete verdict as your final \
message — the session that launched you records it."

# Hand the prompt over the environment rather than inlining it in the command
# string: `printf %q` switches to ANSI-C $'...' quoting as soon as the text
# contains newlines, and a /bin/sh that doesn't parse that form would pass the
# literal $'...' through as the prompt — the reviewer would then review against
# a garbled brief and still return a plausible-looking report. srt forwards the
# environment to the sandboxed command (verified with these settings), so plain
# POSIX $VAR expansion suffices. Same mechanism as the Claude lane.
export KIMI_REVIEW_PROMPT="$preamble $1"

# No web search in this lane: the sandbox blocks every search provider, and
# without a configured one OpenCode asks which to use, a question a headless
# run cannot answer, so it exited 1 after a complete report (2026-11-29).
# Inline config reaches the private server through its environment and leaves
# the user's OpenCode config files alone. An inherited one is kept as it is: it
# may carry the provider, so it has to turn web search off itself.
if [ -z "${OPENCODE_CONFIG_CONTENT-}" ]; then
  export OPENCODE_CONFIG_CONTENT='{"websearch":false}'
fi

# \$KIMI_REVIEW_PROMPT is escaped so the INNER shell expands it, not this one.
cmd="DIRECTOR_DISABLE=1 DIRECTOR_BIN=/dev/null opencode run --standalone -m $(printf '%q' "$model_arg") \"\$KIMI_REVIEW_PROMPT\""

if [ -n "$dry_run" ]; then
  printf '%s\n' "$cmd"
  exit 0
fi

# The checked-in settings plus a write block on the repo under review, which temp
# space would otherwise leave writable (lane-settings.mjs). Never put in a file:
# another lane running now could edit it there. No settings, no run.
settings="$(node "$dir/lane-settings.mjs" "$dir/kimi-srt-settings.json")" || {
  echo "kimi-review: could not build the sandbox settings; no review ran" >&2
  exit 70
}

# mktemp, not a hand-built name: a predictable path under world-writable /tmp
# is a symlink-attack target; mktemp creates the file itself, 0600.
report="$(mktemp "${TMPDIR:-/tmp}/kimi-review-XXXXXX")"
echo "kimi-review: tee'ing report to $report" >&2

# No exec: the pipeline needs this shell. pipefail propagates srt's status.
srt --settings <(printf '%s' "$settings") -c "$cmd" < /dev/null | tee "$report"
