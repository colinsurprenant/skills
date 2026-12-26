# delegate-build on Claude Code — mechanics

The Claude Code half of the delegate-build skill. SKILL.md (beside this file)
holds the workflow and every rule both harnesses follow; this file holds what
only a Claude Code main loop needs: the model gate, Agent-tool dispatch, the
lane invocation paths, and session effort. Read it before announcing.

In Claude Code the roles are Agent-tool agents: the builder is
`delegate-builder`, the scout is `scout`, the researcher is `researcher`, and
the in-session reviewer is `claude-reviewer`.

## Model gate

The main loop must be Fable or Opus. Any other model fails the gate (SKILL.md
says what to do and why).

## Standing rules and Phase 1 — Plan

- Never use `fork` subagents for build work: a fork inherits this session's
  model and whole context and ignores the model override. Build agents are
  fresh `delegate-builder` agents.
- The `scout` agent's frontmatter pins model and effort, rendered from
  `roster.conf` by `bin/roster-render` (`SCOUT_MODEL` / `SCOUT_EFFORT`).
- AGENT_BEHAVIOR.md reaches builders via the @-import in CLAUDE.global.md,
  routed to SHARED.

## Phase 2 — Build

The `delegate-builder` agent's frontmatter pins model and effort, rendered from
`roster.conf` by `bin/roster-render` (`BUILDER_MODEL` / `BUILDER_EFFORT`), so
both hold regardless of session settings.

- Normally: plain Agent calls with `subagent_type: "delegate-builder"` and the
  order as the prompt; independent orders in a single message so they run in
  parallel.
- Staged batches: the Workflow tool (this skill is your Workflow opt-in):

      export const meta = {
        name: 'delegate-build-dispatch',
        description: 'Run build work orders on delegate-builder agents',
        phases: [{ title: 'Build' }],
      }
      const results = await parallel(args.orders.map((o, i) => () =>
        agent(o, { agentType: 'delegate-builder', label: `build:${i}`, phase: 'Build' })
      ))
      return results.map((r, i) => r ?? `ORDER ${i}: NO RESULT — agent died or returned nothing`)

  Pass orders via `args: { orders: [...] }`.
- Never a bare `general-purpose` agent (or a fork): it inherits the session
  model and lacks `delegate-builder`'s effort pin and reporting contract.

Effort: builders run at `BUILDER_EFFORT` from `roster.conf`.

SKILL.md Phase 5's "one narrow correction to the same builder" goes through
`SendMessage` to that builder's agent ID: the send resumes the finished agent
from its transcript with its context intact, where a new Agent call starts
fresh (observed on Claude Code 2.1.286). So dispatch each Phase 5 fix order
as a plain Agent call, whose result carries the ID; the Workflow script above
returns report text only.

## Phase 4 — Breadth review

Stakes: the escalation is `/code-review`, described at the end of the lane
list below.

Resolve `bin/doctor` through this skill's symlink:
`"$(cd -P ~/.claude/skills/delegate-build/.. && pwd)/bin/doctor"`.

The lane of this loop's own lineage is the Claude lane, opt-in through the
Claude bullet below. With no external lane available, the in-session fallback
is the `claude-reviewer` agent.

Each external lane brings its own Seatbelt sandbox, which cannot start inside
Claude Code's Bash sandbox (`sandbox.enabled`, off by default): srt exits 1 with
`listen EPERM`, and Codex's sandboxed commands exit 71. With that setting on,
unless `sandbox.excludedCommands` already covers the command, run each lane's
Bash call, and the GPT lane's broker stop, with `dangerouslyDisableSandbox:
true`, and say why. The rescue agent makes the GPT lane's call, so ask for it in
the request (untested). A refused lane call is a lane skip of kind "denied";
never run a wrapper's CLI without srt instead. A refused broker stop leaves the
finished review valid: report that the broker may still be up. The Claude
wrapper turns the setting off for its own `claude -p`, which would otherwise try
to nest again inside srt. Managed settings outrank that: where they force the
setting on, the Claude lane is the in-session `claude-reviewer` agent, and you
say so.

- **GPT (via Codex)**: `/codex:rescue` with a review request naming the base and
  head (ChatGPT plan billing). Frame it as review-only, "report findings; do not
  modify files": the rescue agent is fix-capable and edits unless told not to.
  Model pin, MUST: get `GPT_REVIEWER_MODEL` and `GPT_REVIEWER_EFFORT` through the
  one reader, never by reading `roster.conf` yourself:
  `"$(cd -P ~/.claude/skills/delegate-build/.. && pwd)/bin/roster-get" GPT_REVIEWER_MODEL`
  and the same for `GPT_REVIEWER_EFFORT`; then put `--model <value> --effort <value>`
  in the request text so the rescue agent forwards them verbatim to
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
  `director _hook` a no-op, and every hook shim honors `DIRECTOR_BIN`), and
  include in the request: "Never run the `director` CLI or any other
  state-writing command; deliver your complete findings as your final
  message." A broker already running keeps the environment it started with,
  so the prefix reaches Codex's hooks when that call starts a new broker or
  the plugin's direct app-server fallback (taken when a broker is busy), not
  when it reuses one (`broker-lifecycle.mjs`, `codex.mjs`, plugin v1.0.6);
  stopping the broker after each worktree lane (below) makes reuse rare.
  After a plugin update, re-check the sandbox defaults; a change is a
  roster-level change to surface to the user.
  After the lane's result is in, when it ran in a worktree, stop the broker it
  left there: `"$(cd -P ~/.claude/skills/delegate-build/.. && pwd)/bin/codex-broker-stop" "<worktree>"`.
  The plugin (v1.0.6) stops only the broker of the folder the session ends in,
  so a worktree's broker otherwise stays up for good. Exit 3 means something was
  left or could not be inspected, and the output says what: "a client is
  connected" means some Codex run is using that broker, so leave it; report
  anything else.
  Run it before removing a worktree too; `--gone` cleans up after removed ones.
- **Kimi (via OpenCode)**: via Bash with `run_in_background` (or a long
  explicit timeout),
  `~/.claude/skills/delegate-build/sandbox/kimi-review.sh "<review prompt naming
  the base and head>"`.
- **Gemini (via Antigravity)**: the same way,
  `~/.claude/skills/delegate-build/sandbox/gemini-review.sh "<review prompt naming
  the base and head>"`.
- **Claude (OPT-IN — costs Anthropic tokens)**: via Bash with
  `run_in_background` (or a long explicit timeout),
  `~/.claude/skills/delegate-build/sandbox/claude-review.sh "<review prompt naming
  the base and head>"`. If srt is missing, dispatch the `claude-reviewer`
  agent in-session instead (same rubric and pins, classifier-gated rather than
  OS-sandboxed) and say so. Offer it when the user wants that pass without
  `/code-review`.
- **`/code-review`**, built into Claude Code, is the EXPENSIVE escalation,
  drawn from the Anthropic plan. Reserve it for high-stakes diffs the user
  explicitly wants deep-reviewed: run it at effort `max` on the branch or PR
  (`--comment` posts the findings on the PR). Its `ultra` level, a multi-agent
  cloud review, only the user can launch: offer it, never attempt it.

## Session effort

- Session effort for the Fable main loop is the user's call: `high` for
  day-to-day orchestration, `xhigh` for sessions centered on hard design work.
  Thinking tokens bill as output tokens, so effort is a real cost lever.
