# cross-review on Codex — mechanics

The Codex half of the cross-review skill, read by the Codex main loop.
SKILL.md (beside this file) holds the rules both harnesses follow; this file
holds what only a Codex main loop needs. There is no model gate.

## Doctor and roster paths

`request.sh` is `~/.agents/skills/cross-review/request.sh`.

`bin/doctor` and `bin/roster-get` are not on PATH. Resolve doctor through this
skill's symlink:
`"$(cd -P ~/.agents/skills/cross-review/.. && pwd)/bin/doctor"`.
Read the roster only through `bin/roster-get` beside it, never by reading
`roster.conf` yourself.

## Lanes

- Kimi and Gemini (each runs when installed) and Claude (opt-in,
  Anthropic-billed: ask first) are offered, through `kimi-review.sh`,
  `gemini-review.sh` and `claude-review.sh` in
  `~/.agents/skills/cross-review/sandbox/`, each called with
  `"$(cat -- "<request file>")"`, the file SKILL.md step 4 wrote, in the
  repository under review, and each escalated (see Escalation).
- The GPT lane is not offered from Codex. It is this loop's own lineage, and
  no sandboxed path to it exists that does not bill and write a Codex trust
  entry. `bin/doctor` still reports the GPT lane installed (it detects the
  Claude Code plugin): ignore that row here, name the skip in the roster
  announcement, and log it as `gpt:own-lineage`.
- No in-session Claude reviewer fallback exists in Codex: with srt missing the
  Claude lane is unavailable, and you say so.

## Approval gates

Codex proceeds unless a skill explicitly requires approval, so only the points
where SKILL.md waits on the user are gates here. At each one of these, stop and
wait for the user's answer before going on:

- The Claude lane opt-in requires approval: stop and wait for the user; ask
  before any use of it, since it bills Anthropic tokens.
- srt missing for the Kimi or Gemini lane requires approval: report it, then
  stop and wait for the user to decide.
- In a review the user asked for directly, committing uncommitted changes, and
  any fix review past the third, require approval: stop and wait for the user.

Stopping means ending your turn with the question as your final message,
starting nothing that depends on the answer. Never use
`request_user_input_async` for a gate: it returns at once and the turn runs
on, so the gate does not stop. `request_user_input` errors outside Plan mode.

Dropping an installed lane is an announcement, not a gate: announce it before
you proceed, the user can veto it, and a veto in chat is honored.

## Escalation

Escalation approval is Codex's own approval prompt, never a chat pre-ask: do
not message the user to ask before an escalated command. Call it with
`sandbox_permissions: "require_escalated"` and a justification, and the prompt
is the ask. Never pass `prefix_rule`: approving one with "always" writes a
standing allow rule into `~/.codex/rules`. Never add rules or edit `~/.codex`
config yourself.

If the permissions text says `approvals_reviewer` is `auto_review`, Codex's
auto-reviewer decides each escalation rather than the user. Tell the user so
once, at activation. Commits and the Kimi and Gemini lanes then proceed
without the user's approval prompt; the chat gates still stop.

A denied escalation is a veto, never something to retry or route around (an
unescalated wrapper only fails with exit 71). A denied lane wrapper skips that
lane: name it with kind "denied" in the roster announcement and log it as
`<lane>:denied` in the combo log.
A denied git write stops the work at that point: report it to the user.
A denied combo-log emit: put the record line at the end of your report (a
calling skill's summary) for the user to log.

These need escalation:

- The Kimi, Gemini and Claude lane wrappers. srt cannot start inside Codex's
  Seatbelt sandbox (nested `sandbox-exec` fails with exit 71); outside it, the
  wrapper re-confines itself under srt.
- Every git write (add, commit, branch, `worktree add`), because
  workspace-write keeps each writable root's `.git` read-only unless `.git`
  itself is a configured writable root. In a linked worktree, git writes also
  need the worktree's own gitdir, `<repo>/.git/worktrees/<name>`, as a
  writable root beside `<repo>/.git` (measured on Codex 0.159.2 and 0.172.0).
- `director emit` for the combo log, unless the Director hub (`~/.director`
  by default) is among the writable roots your permissions text lists. A
  launch-line `-c sandbox_workspace_write.writable_roots=[...]` replaces
  `config.toml`'s list rather than adding to it, and a heredoc emit never
  matches a prefix rule. (Codex 0.175.0 deprecated `-c` and limited it to a
  fixed list of keys; 0.179.0's source still lists this one and
  `sandbox_workspace_write.network_access`.) If the hub is missing, say so
  once at activation (a relaunch with the hub in that list avoids it), then
  escalate every emit.

## Long-running lane wrappers

A shell call returns before the command ends. Keep polling the running
command until it exits, then read the report file the wrapper names on stderr
rather than trusting the capped tool output.
