# cross-review on Claude Code — mechanics

The Claude Code half of the cross-review skill. SKILL.md (beside this file)
holds the rules both harnesses follow; this file holds what only a Claude Code
main loop needs: the paths and the call for each lane. There is no model gate.

## Paths

`request.sh` is `~/.claude/skills/cross-review/request.sh`.

Resolve `bin/doctor` through this skill's symlink:
`"$(cd -P ~/.claude/skills/cross-review/.. && pwd)/bin/doctor"`.

The lane of this loop's own lineage is the Claude lane, opt-in through the
Claude bullet below. With no external lane available, the in-session fallback
is the `claude-reviewer` agent.

## Claude Code's Bash sandbox

Each external lane brings its own Seatbelt sandbox, which cannot start inside
Claude Code's Bash sandbox (`sandbox.enabled`, off by default): srt exits 1 with
`listen EPERM`, and Codex's sandboxed commands exit 71. With that setting on,
unless `sandbox.excludedCommands` already covers the command, run each lane's
Bash call, and the GPT lane's broker stop, with `dangerouslyDisableSandbox:
true`, and say why. The rescue agent makes the GPT lane's call, so ask for it in
the call's text, not in the request file (untested). A refused lane call is a lane skip of kind "denied";
never run a wrapper's CLI without srt instead. A refused broker stop leaves the
finished review valid: report that the broker may still be up. The Claude
wrapper turns the setting off for its own `claude -p`, which would otherwise try
to nest again inside srt. Managed settings outrank that: where they force the
setting on, the Claude lane is the in-session `claude-reviewer` agent, and you
say so.

## Lanes

Every lane gets the request file SKILL.md step 4 wrote, `<request file>`
below. Run each in the repository under review.

- **GPT (via Codex)**: `/codex:rescue`, telling the rescue agent to pass the
  request file's contents verbatim (ChatGPT plan billing). Frame the call
  itself as review-only, "report findings; do not modify files": the rescue
  agent is fix-capable and edits unless told not to.
  Model pin, MUST: get `GPT_REVIEWER_MODEL` and `GPT_REVIEWER_EFFORT` through the
  one reader, never by reading `roster.conf` yourself:
  `"$(cd -P ~/.claude/skills/cross-review/.. && pwd)/bin/roster-get" GPT_REVIEWER_MODEL`
  and the same for `GPT_REVIEWER_EFFORT`; then put `--model <value> --effort <value>`
  in the call's text so the rescue agent forwards them verbatim to
  `codex-companion.mjs task` (verified in the plugin's `agents/codex-rescue.md`
  and `commands/rescue.md`; unset, the lane tracks `~/.codex/config.toml`).
  Sandbox: the plugin dispatches with `sandbox: "read-only"` +
  `approvalPolicy: "never"` by default (codex.mjs, plugin v1.0.6), but the
  rescue agent adds `--write`, which runs workspace-write, unless the request
  is read-only or review-only (`agents/codex-rescue.md`,
  `codex-companion.mjs`), so the review-only framing above is what keeps the
  lane read-only. The read-only sandbox is OS-enforced
  via Seatbelt but not absolute: Codex runs rule-approved commands OUTSIDE the
  sandbox, so a `~/.codex/rules` allowlist entry punches through (seen with
  `director emit`). Director is a separate coordination CLI; without it the
  kill costs nothing. The kill is prompt-enforced because the plugin owns the
  spawn: tell the rescue agent to prefix the runtime invocation with
  `DIRECTOR_DISABLE=1 DIRECTOR_BIN=/dev/null`, the same two-layer Director
  kill as the sandboxed lane wrappers (`DIRECTOR_DISABLE` makes every
  `director _hook` a no-op, and every hook shim honors `DIRECTOR_BIN`). The
  request file already says never to run the `director` CLI or any other
  state-writing command, and to end with the complete report as the final
  message. A broker already running keeps the environment it started with,
  so the prefix reaches Codex's hooks when that call starts a new broker or
  the plugin's direct app-server fallback (taken when a broker is busy), not
  when it reuses one (`broker-lifecycle.mjs`, `codex.mjs`, plugin v1.0.6);
  stopping the broker after each worktree lane (below) makes reuse rare.
  After a plugin update, re-check the sandbox defaults; a change is a
  roster-level change to surface to the user.
  After the lane's result is in, when it ran in a worktree, stop the broker it
  left there: `"$(cd -P ~/.claude/skills/cross-review/.. && pwd)/bin/codex-broker-stop" "<worktree>"`.
  The plugin (v1.0.6) stops only the broker of the folder the session ends in,
  so a worktree's broker otherwise stays up for good. Exit 3 means something was
  left or could not be inspected, and the output says what: "a client is
  connected" means some Codex run is using that broker, so leave it; report
  anything else.
  Run it before removing a worktree too; `--gone` cleans up after removed ones.
- **Kimi (via OpenCode)**: via Bash with `run_in_background` (or a long
  explicit timeout),
  `~/.claude/skills/cross-review/sandbox/kimi-review.sh "$(cat -- "<request file>")"`.
- **Gemini (via Antigravity)**: the same way,
  `~/.claude/skills/cross-review/sandbox/gemini-review.sh "$(cat -- "<request file>")"`.
- **Claude (OPT-IN — costs Anthropic tokens)**: via Bash with
  `run_in_background` (or a long explicit timeout),
  `~/.claude/skills/cross-review/sandbox/claude-review.sh "$(cat -- "<request file>")"`.
  If srt is missing, dispatch the `claude-reviewer` agent in-session instead,
  with the request file's contents (same rubric and pins, classifier-gated
  rather than OS-sandboxed), and say so. Offer it when the user wants that pass
  without `/code-review`.
