# delegate-build on Codex — mechanics

The Codex half of the delegate-build skill, read by the Codex main loop.
SKILL.md (beside this file) holds the workflow and every rule both harnesses
follow; this file holds what only a Codex main loop needs. Read it before
announcing, and apply the model gate and the permissions check first. The
review lanes' mechanics, with how a gate stops and how to escalate, are in
`~/.agents/skills/cross-review/codex.md`: read that too, before your first gate
or escalation.

## Model gate

The main loop must be GPT-6 Astra or a newer Astra. Any other model fails the
gate: say so and skip the workflow. (SKILL.md says why the gate exists: Phases
3 and 5 put review and triage on this loop. The builders run on
`CODEX_BUILDER_MODEL`, read through `bin/roster-get`; see Doctor and roster
paths in cross-review's `codex.md`.)

You cannot see your own model slug. The base prompt says only "an agent based
on GPT-6", on Astra and Sol alike, and `-m`, `--profile`, `-c` and `/model`
all override `config.toml`, so no file you can read settles it. Unless the
user named your model in this session, ask before announcing anything; that
ask is the first approval gate below.

## Launch and permissions

Run the main loop with `--sandbox workspace-write --ask-for-approval
on-request`. Workers inherit the main loop's sandbox, and Codex cannot give a
worker a narrower one, so scout and researcher are read-only by their
instructions only, not by the sandbox. Shell network is off by default under
workspace-write.

Read the permissions text Codex gave you, before announcing:

- A sandbox is active and escalation is impossible (approval policy `never`,
  or a granular policy with sandbox approvals off): commits, the lane wrappers
  and possibly the combo-log emit all need escalation. Say so to the user and
  stop; do not begin Phase 1.
- Full access, no sandbox: proceed, since nothing needs escalation. Announce at
  activation that workers can write anywhere and that scout and researcher are
  read-only by instruction only.
- Any other sandbox with escalation possible: tell the user before
  dispatching that every worker runs in it.

## Roles

The Codex agents are `delegate-builder`, `scout` and `researcher`, installed
into `~/.codex/agents` by `bin/install --codex` and pinned from
`CODEX_BUILDER_MODEL` / `CODEX_BUILDER_EFFORT`, `CODEX_SCOUT_MODEL` /
`CODEX_SCOUT_EFFORT` and `CODEX_RESEARCHER_MODEL` /
`CODEX_RESEARCHER_EFFORT` in `roster.conf`. The pins win: never pass `model`
or `reasoning_effort` at spawn. When SKILL.md says builder, scout or
researcher, these are the agents.

## Dispatch

Spawn each order with `spawn_agent`: `agent_type` is the role
(`delegate-builder`, `scout` or `researcher`), `message` is the order, and
`fork_turns` is `"none"` always (the default forks this loop's whole history
into the worker). `task_name` is unique per order: non-empty, only lowercase
letters, digits and underscores (`a-z`, `0-9`, `_`), `root` is reserved, and a
name is never reused within the session (`build_1`, `fix1_1`, `fix2_1`).

Never spawn the built-in `default`, `worker` or `explorer` roles, and never
omit `agent_type` (it falls back to `default`): they run unpinned on this
loop's own model. This is the Codex form of the Claude Code side's no-fork,
no-general-purpose rule.

The multi-agent tools are `spawn_agent`, `send_message`, `followup_task`,
`wait_agent`, `interrupt_agent` and `list_agents`. There is no close tool: a
spawn unloads the longest-idle finished, errored or interrupted worker, even
one with an unread `send_message`. A later `followup_task` reloads an
unloaded worker, interrupted ones included, and it reads the kept mail on
that turn (Codex 0.172.0: measured live for finished workers, read in the
source for interrupted ones; on 0.159.2 unread mail pinned the slot). Codex's
default limit is 4 agents including this main loop, so at most 3 workers
loaded, running or finished; Codex's own prompt states the count, and if it
differs, follow it. Independent orders spawn in the same turn, up to that
limit. On an agent-limit error (`agent thread limit reached`), wait for a
running worker's final message, then retry.

`send_message` only queues: a worker reads it at its next model call, so one
that has already written its final answer reads it only when a
`followup_task` starts a turn on it. Orders are self-contained, so use it
only to relay a user decision that changes a running order, to answer a
worker's own question, or to correct a running order that new evidence has
invalidated (say what changed, add no scope). Never poll with it
(`wait_agent` is the waiting call, `list_agents` reports each worker's
status), never hand a researcher your hypothesis (a validator judges
independently), and never message a finished worker: it sits unread until a
`followup_task`. A finished worker gets `followup_task`.

`wait_agent` returns on the first mailbox update from any worker, a message
sent mid-run as well as a final answer; on new input steered into the turn,
usually the user's; or on timeout. Its result is a `message` that starts with
"Wait completed.", "Wait interrupted by new input." or "Wait timed out." (a
too-short timeout adds a note that it was raised) and a `timed_out` flag,
whatever its tool description promises: the worker's own message reaches you
separately, a final answer as a `FINAL_ANSWER` message carrying its task
name, sender and payload (Codex 0.172.0 source). A wake is a notice, not the
report: read what arrived, answer a worker's question, take the user's input
first, and treat a timeout as nothing. Keep waiting until every spawned
worker has delivered its final message. A worker that ends without one is a
Phase 3 finding.

SKILL.md Phase 5's "one narrow correction to the same builder" goes through
`followup_task` to that worker's `task_name`. A follow-up to a finished worker
needs a free slot, like a spawn: with every worker slot running, it fails with
`agent thread limit reached` (observed on Codex 0.159.2 and 0.172.0). Keep a slot free
between a fix-cycle build and its correction, and on that error wait for a
running worker to finish, then retry the follow-up.

Codex spawns only when explicitly told to: this skill is that instruction, so
never do an order's work inline beyond SKILL.md's under-10-minute rule.

Workers load `~/.codex/AGENTS.md` (AGENT_BEHAVIOR.md), so orders never
restate it. Worker hooks fire SubagentStart/SubagentStop, not
SessionStart/Stop, so workers get no Director digest: an order that depends on
a Director decision states it.

## Approval gates

The points where SKILL.md waits on the user are gates, and how a gate stops is
in cross-review's `codex.md`, Approval gates, with the lanes' own gates (the
Claude lane opt-in, a missing srt). This workflow adds these:

- The model confirmation (see Model gate) requires approval: stop and wait for
  the user.
- Resolving ambiguity in Phase 1 requires approval: stop and wait for the user.
- A step 4 finding that needs a user decision requires approval: stop and wait
  for the user.

Workers already running keep going, and their reports wait for your next
turn.

Everything else SKILL.md asks for is an announcement, not a gate. Skipping
Phase 4 (name the stakes axes you checked), in Phase 5 deferring a finding
that lies outside the change, and listing the findings left open at the
fix-cycle bound in the summary all follow SKILL.md's own semantics: you
announce, the user can veto, and you do not stop and wait. The announcement is
mandatory before you proceed, every time; it is the user's chance to veto, and
a veto in chat is honored.

## Escalation

How to escalate, the auto-reviewer, what a denial means, and when the lane
wrappers and the combo-log `director emit` need it are in cross-review's
`codex.md`, Escalation: those rules hold for every escalation here. This
workflow also escalates every git write (add, commit, branch, `worktree add`),
because workspace-write keeps each writable root's `.git` read-only unless
`.git` itself is a configured writable root. In a linked worktree, git writes
also need the worktree's own gitdir, `<repo>/.git/worktrees/<name>`, as a
writable root beside `<repo>/.git` (measured on Codex 0.159.2 and 0.172.0). A
denied git write stops the workflow at that point: report it to the user.

Workers: they inherit the main loop's whole sandbox policy, network included,
so their shell commands have no network unless the main loop was launched
with it (`-c sandbox_workspace_write.network_access=true`; measured on Codex
0.172.0). Cached web search works in workers, so a research order can still
read the web. A worker may request
escalation itself (network, a write outside the sandbox); the prompt reaches
the user through Codex's approval UI, or the auto-reviewer, labeled by worker.
An order therefore names any escalation it expects up front, tells the worker
never to pass `prefix_rule` (that file's rule binds workers too, but they do
not read it), and builders commit only when their order says so.

## Lanes and the expensive review

The lanes are run as cross-review's `codex.md` says. `/code-review` is Claude
Code only; there is no escalation here.

## Session effort

The Astra main loop's effort is the user's call: `high` for day-to-day
orchestration.
