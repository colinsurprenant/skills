# ROSTER: who does what, on this machine

Directives and skills name ROLES. This file explains the roles, the access
path each one is reached through, and the logic for choosing who fills it.
It holds no values: every model and effort on this machine lives in
`roster.conf` at the repo root, the single place they are set. From there
`bin/roster-render` writes them into `agents/*.md` frontmatter and, with
`--codex <dir>`, generates the Codex agent files into a directory (not
committed), and `bin/doctor` verifies the result. Swapping a Claude model is
an edit to one file plus two commands; a `CODEX_*` swap also needs
`bin/install`, which is what puts the generated files into `~/.codex/agents`.
Nothing else may hardcode a model-to-role assignment.

Three axes, kept apart on purpose:

- **Role**: the job (orchestrate, build, review, research, scout). Stable.
- **Model**: who fills the role. Expected to churn as combos are trialed.
- **Access path**: how the model is reached (Agent-tool subagent, Codex CLI,
  opencode+srt sandbox, cloud). The path fixes billing, sandboxing, and tool
  caps, and it is the axis that grows when a new harness arrives.

## Bindings

Model and Effort name the `roster.conf` key that holds the value, never the
value itself.

| Role | Requires | Model | Effort | Access path | Billing |
| --- | --- | --- | --- | --- | --- |
| Orchestrator | judgment tier | (session model) | (user's call) | Claude Code main loop | Anthropic |
| Orchestrator (Codex) | judgment tier | (session model) | (user's call) | Codex CLI main loop | ChatGPT plan |
| Builder | volume tier | `$BUILDER_MODEL` | `$BUILDER_EFFORT` | Agent tool `delegate-builder` | Anthropic |
| Researcher / validator | judgment tier | `$RESEARCHER_MODEL` | `$RESEARCHER_EFFORT` | Agent tool `researcher` | Anthropic |
| Scout | volume tier | `$SCOUT_MODEL` | `$SCOUT_EFFORT` | Agent tool `scout` | Anthropic |
| Builder (Codex) | volume tier | `$CODEX_BUILDER_MODEL` | `$CODEX_BUILDER_EFFORT` | Codex agent `delegate-builder` | ChatGPT plan |
| Researcher / validator (Codex) | judgment tier | `$CODEX_RESEARCHER_MODEL` | `$CODEX_RESEARCHER_EFFORT` | Codex agent `researcher` | ChatGPT plan |
| Scout (Codex) | volume tier | `$CODEX_SCOUT_MODEL` | `$CODEX_SCOUT_EFFORT` | Codex agent `scout` | ChatGPT plan |

The Orchestrator row is the session you are already in: its model is chosen at
launch, not set anywhere in this repo, which is why it has no key. The
Orchestrator (Codex) row has no key for the same reason: a Codex CLI session
takes its model at launch, and the user's call sets its effort.

The Codex roles reach Codex as generated agent files whose `model` and
`model_reasoning_effort` are the `CODEX_*` values, and those pins win over
anything passed at spawn. Codex runs every worker in the parent's sandbox and
ignores `sandbox_mode` in an agent file, so the Codex scout and researcher are
read-only by their instructions only, never by an OS boundary.

Tier follows the picker in `AGENT_BEHAVIOR.md`: will anyone act on the output
unchecked? The Builder is volume tier because no build order's output is acted
on unchecked: the orchestrator reviews each report, the lanes review the diff,
and triage closes what they find. Effort is still set per role, which is how a
volume-tier builder can run higher than the scout.

Reviewer portfolio (a set, not a slot; see Selection logic):

| Lane | Model @ effort | Access path | Billing |
| --- | --- | --- | --- |
| GPT | `$GPT_REVIEWER_MODEL` @ `$GPT_REVIEWER_EFFORT` | Codex CLI (`/codex:rescue`) | ChatGPT plan |
| Kimi | `$KIMI_REVIEWER_MODEL` @ `$KIMI_REVIEWER_VARIANT` | opencode + srt sandbox | Moonshot |
| Gemini (trial) | `$GEMINI_REVIEWER_MODEL` (effort in the id) | Antigravity CLI (`agy`) + srt sandbox | Google AI plan |
| Claude (opt-in) | `$CLAUDE_REVIEWER_MODEL` @ `$CLAUDE_REVIEWER_EFFORT` | sandboxed claude, or in-session `claude-reviewer` | Anthropic |
| Escalation | built-in `/code-review` @ `max` (`ultra`: cloud, user-launched) | Claude Code, in session | Anthropic |

Lanes are named by lineage, never by the model inside or the access path,
because the portfolio is diversity by lineage and both of those churn. The
lane of the orchestrator's own lineage is opt-in: it adds the least diversity
to a review of that orchestrator's builders' work, and it bills the same quota
the orchestrator runs on. From a Codex main loop the own-lineage lane is GPT,
and it is not offered yet: no sandboxed path to it exists that neither bills
nor writes a Codex trust entry. Kimi, Gemini and Claude (opt-in) run from
Codex through the `cross-review/sandbox/*.sh` wrappers, escalated because
srt cannot start inside Codex's sandbox.

`$KIMI_REVIEWER_VARIANT` is opencode's provider-specific reasoning effort (the
model's `#variant` suffix in OpenCode 2) and may be empty, which means take the
provider default. What value form each key accepts
(alias, full model id, provider slug, effort level) is documented per key in
`roster.conf`, along with the policy behind it: the Anthropic keys hold aliases
so the whole roster floats to the latest release together.

## Selection logic: two kinds, not one

Singleton roles (builder, researcher, scout) are capability-driven: pick the
single best cost-adjusted model. Monoculture is fine. Changing one is a
substitution trial, measured by rework rate (builder: bounced orders, fix
cycles) or spot-check pass rate (researcher).

The reviewer portfolio is diversity-driven: its value is that different
training lineages fail differently. Compose it for lineage coverage at bounded
cost, not by ranking capability. Current lineages: Anthropic (Claude), OpenAI
(GPT), Moonshot (Kimi), and Google (Gemini) on trial since 2026-12-25. A
candidate lane earns a slot by unique catches (accepted findings no other lane
caught), not by hit rate alone; a lane whose accepted findings duplicate
another lane's is redundant however accurate it is.

## Binding surfaces

One surface to edit, two to run, and `bin/install` to deliver the Codex copies:

- `roster.conf`: the only file you edit. Every model and effort on this
  machine is one line in it.
- `bin/roster-render`: writes those values into `agents/*.md` frontmatter
  (`model:`, `effort:`) for the Agent-tool roles. `--codex <dir>` generates the
  Codex agent files (`delegate-builder.toml`, `scout.toml`, `researcher.toml`)
  from the `CODEX_*` keys and the same `agents/*.md` bodies into the directory
  you name; they are not committed. `bin/install --codex` writes them into
  `~/.codex/agents` as regular files (Codex refuses symlinked agent files).
  Plain `bin/install` refreshes the ones it generated earlier, but only when
  `~/.agents/skills/delegate-build` links into the clone it runs from; if
  generated files exist and that link is missing or points elsewhere, it prints
  one "not refreshed" row, touches nothing and does not fail, and with no
  generated files it is silent. `--claude <dir>` stages pinned copies of the
  Claude agents, and `--codex <dir>` the Codex files, into a directory for a
  staged run.
- `bin/doctor`: verifies the rendered agents against `roster.conf`, checks the
  review lanes against what is actually installed, and prints the pins each
  lane will use. It also verifies the installed Codex agent files whole (a
  changed body or description is drift, not only a changed model or effort).
  With `codex` on PATH and none of the three skill links (cross-review,
  delegate-build, pr-review-loop) nor any generated file, it prints one optional
  "skills not installed for Codex" row instead.

Nothing parses `roster.conf` itself: `bin/roster-get` is the one reader every
consumer goes through (`--file <path>` points it at another roster, for tests),
so validation, duplicate keys, empty values and error text have a single
definition and a broken roster fails identically in roster-render, doctor and
the review wrappers.

Everything else reads `roster.conf` at run time and needs no sync: the
cross-review GPT lane resolves it through the skill symlink before dispatching
`/codex:rescue`, and the `cross-review/sandbox/*.sh` wrappers read it on every
invocation. `bin/doctor` reads it too, so doctor itself never names a model.
Run it after every swap. Prose promises drift; doctor does not.

The rendered agent files are the exception to run-time reads. The `model:` and
`effort:` lines in `agents/*.md` change only when `bin/roster-render` runs
(plain `bin/install` runs it). The Codex agent files are copies, so a `CODEX_*`
edit reaches Codex only on the next `bin/install` run from the clone that
`~/.agents/skills/delegate-build` links into. Doctor reports the drift in
either until then.

## Combo log: the evidence stream

Roster decisions run on recorded outcomes, not memory. Capture is
unconditional; analysis is on demand (a `researcher` dispatch over the log
when a decision needs it).

Emit one note per delegate-build run at Phase 5 close, one per standalone
cross-review (one you asked for directly, with `build=none orders=0`), and one
for any notable singleton outcome (a bounced work order, a researcher
spot-check result):

    director emit --type note --area combo-log "<task>: build=<model> orders=<n> bounced=<n> fix_cycles=<n> fix_review=<n>; lane <name>: submitted=<n> accepted=<n> rejected=<n> unique=<n>; lane <name>: ...; skips=<lane:kind|none>; note=<one line>"

`director` is a separate session-coordination CLI that is not part of this
repo. The swap procedure's `director emit` step depends on it; without it,
delegate-build and cross-review put the combo-log record at the end of their
summary instead.

Record facts (counts and one-line reasons), never derived metrics; metrics
are recomputed at analysis time from the raw notes, so the record shape can
stay stable while the questions change. Per-lane counts cover the Phase 4
breadth pass only, so they describe one tree per lane; the note as a whole may
span later heads. Phase 5 fix reviews do not increment those counts. In a
standalone cross-review the first review stands for the breadth pass, and each
round of fixes you ask for, with its fix review, for a fix cycle.
`fix_cycles` counts Phase 5 fix cycles actually run, 0 to 3, once per cycle
and not per finding: the triage fix dispatch after the breadth pass is the
first, and each fix review that leaves something to fix calls for the next.
`fix_review` counts the distinct valid findings the fix reviews raised, every
kind a fix review asks for (regressions, still-open findings, new defects in
fix code, and the same defect class elsewhere in the change): one finding
raised by two lanes in one fix review counts once, and the counts of the
run's fix reviews add up, a fix review past the bound included (and named in
`note=`). That is how the fix reviews show whether they earn their cost. A
regression, a still-open accepted finding, or a new valid finding inside the
change can each call for the next cycle, and several found on one fix review
batch into it. Phase 3 fix orders issued before the breadth pass are not fix
cycles; they count in
`bounced`. A deferred follow-up, a rejected finding a fix review raised
again, findings left open at the bound, and any fix or lane round past the
bound go in `note=`. This definition of `fix_cycles`
changed 2026-09-28 and again 2026-10-25 (fix reviews after every cycle
replaced the single confirming pass), so earlier records are not comparable on
it.
`skips=` names each skipped lane with its kind: not installed, installed but
down, `<lane>:own-lineage` for the orchestrator's own lineage where no
opt-in path is offered (from a Codex main loop, `gpt:own-lineage`), or
`<lane>:denied` when its run was refused by the approval step.
Lane names changed 2026-09-30 (codex to gpt, k3 to kimi, opus to claude), and
the workflow's name with them (opus-build to delegate-build); analysis over
earlier records maps the old names onto the new.

## Swap procedure

1. Record the intent and the hypothesis (`director emit --type decision`).
2. Edit `roster.conf`; run `bin/roster-render`; run `bin/doctor`; commit
   `roster.conf` and the rendered `agents/*.md` together. Both commands read the
   file through `bin/roster-get`, so a typo in the edit stops the swap at the
   first command with the offending line number rather than half-applying. A
   `CODEX_*` edit takes effect after `bin/install` from the clone that
   `~/.agents/skills/delegate-build` links into, normally the main checkout
   (`--codex` the first time); it ends with the doctor report, which shows the
   Codex files as drift until then. Commit only `roster.conf` for it, since the
   Codex files are not committed.
3. Trial period: normal work, combo log accumulating.
4. Decide against the log's baseline; record the outcome; keep or revert.
