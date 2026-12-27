# delegate-build on Claude Code — mechanics

The Claude Code half of the delegate-build skill. SKILL.md (beside this file)
holds the workflow and every rule both harnesses follow; this file holds what
only a Claude Code main loop needs: the model gate, Agent-tool dispatch, the
`/code-review` escalation, and session effort. Read it before announcing. The
review lanes' mechanics are in the cross-review skill,
`~/.claude/skills/cross-review/claude-code.md`.

In Claude Code the roles are Agent-tool agents: the builder is
`delegate-builder`, the scout is `scout` and the researcher is `researcher`.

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

The lanes are invoked as `~/.claude/skills/cross-review/claude-code.md` says.

Stakes: the escalation is `/code-review`.

- **`/code-review`**, built into Claude Code, is the EXPENSIVE escalation,
  drawn from the Anthropic plan. Reserve it for high-stakes diffs the user
  explicitly wants deep-reviewed: run it at effort `max` on the branch or PR
  (`--comment` posts the findings on the PR). Its `ultra` level, a multi-agent
  cloud review, only the user can launch: offer it, never attempt it.

## Session effort

- Session effort for the Fable main loop is the user's call: `high` for
  day-to-day orchestration, `xhigh` for sessions centered on hard design work.
  Thinking tokens bill as output tokens, so effort is a real cost lever.
