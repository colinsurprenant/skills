# skills

My personal coding-agent configuration: Claude Code first, plus Codex CLI,
OpenCode, and Copilot CLI. The wiring is deliberately simple: a handful of symlinks, created
by [bin/install](bin/install) and documented in [SETUP.md](SETUP.md), no
hardcoded paths. The persona is mine: fork and edit.

## Quick start

    git clone https://github.com/colinsurprenant/skills
    cd skills
    bin/install

That wires Claude Code. Add `--codex`, `--opencode` or `--copilot` for those
harnesses, or `--all` for all three; [SETUP.md](SETUP.md) has the detail.

To update later: `git pull`, then `bin/install` again. Pulled edits to
skills and agents land live through the symlinks, except the Codex agent files:
those are generated copies (Codex refuses symlinked agent files) that reach
Codex on the next `bin/install`, which refreshes the ones it generated earlier
when `~/.agents/skills/delegate-build` links into this clone (otherwise it
touches nothing, and prints one "not refreshed" row if generated files exist).
The rerun also creates links a pull introduced (and drops the pre-rename
`opus-build`, `opus-builder` and `opus-reviewer` links if you have them), is
otherwise a no-op, and ends with the doctor report either way. It exits
non-zero if a link cannot be created, if the agent render fails, or if a link
is refused under a harness flag such as `--codex`; otherwise it exits with the
doctor report's status, so an unmet required check (an existing
`~/.claude/CLAUDE.md`, say) fails it too.

## What's here

Three layers: a behavior contract every harness loads, a build workflow
that decides where work runs, and a little cockpit trim.

### Behavior: one contract, every harness

The same behavior file reaches Claude Code, Codex CLI, OpenCode, and
Copilot CLI, and a directive only stays while a harness it reaches doesn't
already enforce it: a shared one goes only once every harness does.
Keeping that true takes machinery: harness system prompts change under you,
so Claude Code's, Codex's and OpenCode's are snapshotted, diffed, and the file
is audited against them (Copilot CLI's is not).

- **[AGENT_BEHAVIOR.md](AGENT_BEHAVIOR.md)**: the behavior file. A routing
  header keys its sections to the harness and model actually running: a
  SHARED core everywhere, model sections for Claude Code, a minimal section
  for harnesses whose own prompts cover less.
- **[CLAUDE.global.md](CLAUDE.global.md)**: the `~/.claude/CLAUDE.md`
  target. It carries the `@`-import that delivers the behavior file to
  Claude Code, plus my own standing preferences (Bash command chaining,
  network git commands, multi-line bodies passed through files); a fork
  replaces them with its own. Codex and
  OpenCode consume the file via `AGENTS.md` symlinks, Copilot CLI via its
  user-level `copilot-instructions.md`.
- **[audit-directives/](audit-directives/SKILL.md)**: the audit skill. It
  snapshots live harness prompts, diffs them against the committed copies,
  and classifies every directive as absent, duplicate, or conflict, so
  directives that stop earning their keep get removed instead of rotting.
- **[harness-snapshots/](harness-snapshots/README.md)**: the committed
  prompt corpus those audits diff against, with provenance and upstream
  licenses in its README.
- **[bin/fetch-harness-prompts](bin/fetch-harness-prompts)**: deterministic
  snapshot fetcher; a refetch with no upstream change leaves the tree
  byte-identical.
- **[hooks/pre-compact.sh](hooks/pre-compact.sh)**: a Claude Code PreCompact
  hook. It logs each compaction and tells the summary what to keep, so a
  session that is compacted can carry on. The behavior file treats
  compaction as the net under a handoff; see Context strategy in
  [SETUP.md](SETUP.md).
- **[away-mode/](away-mode/SKILL.md)**: away mode, for Claude Code. A session
  keeps working while I am away for hours or days: it parks what needs me
  instead of waiting for it, and hands me one list of defaults and parked
  items when I am back. The skill holds the procedures, and
  **[hooks/away-mode.sh](hooks/away-mode.sh)** keeps the state, one folder per
  project that all its sessions share, gives each session the rules while away
  mode is on, refuses the question tool and plan mode, and holds a turn open
  when nothing is set to wake the session.
  [hooks/away-mode.test.sh](hooks/away-mode.test.sh) runs
  it in throwaway projects. See Optional: away mode in
  [SETUP.md](SETUP.md).

### Build workflow: judgment and volume where they belong

A long build outgrows one context window, so the build loop is split:
judgment (planning, review) stays hot on the main loop, implementation
volume goes to fresh builders at the roster's pinned model and effort, and
breadth review runs on external harnesses, under OS-level confinement (see
Sandboxing). The in-session `claude-reviewer` agent, used when no external
lane is available or in place of an opted-in Claude lane that srt cannot
wrap, runs under Claude Code's own permission checks instead.

- **[delegate-build/](delegate-build/SKILL.md)**: the split build workflow,
  invoked explicitly for builds that span more than one session. Plan and
  review on the main loop, build on fresh subagents at the model and effort
  pinned in roster.conf, breadth-review on whichever external lanes are
  installed (a GPT lane through Codex, a Kimi lane through OpenCode, a Gemini
  lane through Antigravity on trial, an opt-in sandboxed Claude lane). Lanes
  are named by model family, since the model inside a lane and its access path
  both change. The split buys context continuity, not a token saving: measured
  on a one-session task, it cost more than a solo run for equal quality.
  SKILL.md is the harness-neutral core (roles, phases, order shape, lane
  policy); [claude-code.md](delegate-build/claude-code.md) and
  [codex.md](delegate-build/codex.md) hold each harness's mechanics:
  dispatch, lane invocation, model gate, approvals. The main loop is Claude
  Code (`/delegate-build`, which requires Fable or Opus) or Codex
  (`$delegate-build`), with Codex agents pinned from the `CODEX_*` keys; from
  Codex the GPT lane is the main loop's own lineage and is not offered.
  [review-2026-07-27.md](delegate-build/review-2026-07-27.md) is the
  adversarial review from its first validation run (written when the skill
  was still named opus-build);
  [sandbox/](delegate-build/sandbox/) confines the headless review lanes.
- **[copilot-loop/](copilot-loop/SKILL.md)**: the PR review loop with GitHub
  Copilot, run to spend as few billed Copilot rounds as possible. Where lanes
  are available (Claude Code and Codex), a lane has read every line of the
  head before the first review; each round is read
  whole (inline comments and the review body, where a finding on a file
  Copilot excludes, such as a `bin/` script, has shown up with no inline
  comment), fixed by class, and checked by a fix review on the no-cost lanes
  before the next request; a stop rule ends the loop. It reuses
  delegate-build's lanes and records each PR's round count to the Director
  log. The data behind it is in
  [notes/copilot-review-gap-2026-10.md](notes/copilot-review-gap-2026-10.md).
- **[agents/delegate-builder.md](agents/delegate-builder.md)**,
  **[agents/claude-reviewer.md](agents/claude-reviewer.md)**,
  **[agents/researcher.md](agents/researcher.md)** and
  **[agents/scout.md](agents/scout.md)**: the pinned-model build, review,
  research and scouting agents it dispatches to.
  `bin/roster-render --codex <dir>` also generates Codex copies of the
  builder, scout and researcher (not committed; `bin/install --codex`
  installs them; see [SETUP.md](SETUP.md)).
- **[commands/iterate.md](commands/iterate.md)**: the discovery-driven loop
  for fuzzy-scope work (frame, build, evaluate, decide). Its premise: in
  discovery work the spec is an output, written at convergence rather than
  guessed up front.
- **[bin/codex-broker-stop](bin/codex-broker-stop)**: stops the Codex broker a
  GPT review lane leaves behind in a worktree (`--gone` for worktrees already
  removed). It leaves alone a broker that has a client connected when it
  checks. macOS only.
- **[bin/measure-session](bin/measure-session)**: reads a Claude Code session
  transcript and reports its list-price cost by model, main loop versus
  subagents (`cost`), or where the main loop's tokens went by phase (`phases`).

### Trim

- **[trim/statusline.js](trim/statusline.js)**: status line script. On a
  machine that uses away mode it also keeps the account's usage reading, which
  the away-mode script prints.
- **[trim/compact-point.js](trim/compact-point.js)**: works out where
  auto-compaction fires from the environment and the user settings file, and
  in a session checks that against the percentage Claude Code reports. The
  status line and `bin/doctor` both read it.
- **[trim/statusline.test.sh](trim/statusline.test.sh)**: renders the status
  line against crafted payloads and asserts the colour band, what the bar
  is measured against and the usage reading it keeps. Run it directly;
  `STATUSLINE=/path/to/other.js` points it at another build for comparison.

## Sandboxing

Agents here run under OS-level confinement (macOS Seatbelt), scoped by trust
and supervision rather than model goodwill:

- The delegate-build **Kimi reviewer**, an open-weight model running headless
  through OpenCode (which has no OS sandbox of its own), is wrapped in
  Anthropic's [`@anthropic-ai/sandbox-runtime`](https://www.npmjs.com/package/@anthropic-ai/sandbox-runtime)
  by [delegate-build/sandbox/kimi-review.sh](delegate-build/sandbox/kimi-review.sh):
  repo readable but not writable, writes confined to OpenCode's own state
  dirs and temp space, network confined to the Kimi API, OpenCode's model
  catalogs, and loopback (OpenCode 2's local server needs it). Fails closed when srt is missing rather than degrading to an
  unsandboxed run. A checkout in temp space is protected too: each of the
  three wrappers adds the repo it starts in to the blocked paths, unless that
  repo is or holds a folder the lane itself has to write to
  ([lane-settings.mjs](delegate-build/sandbox/lane-settings.mjs), checked by
  [lane-settings.test.sh](delegate-build/sandbox/lane-settings.test.sh)).
- The **Gemini reviewer**, Google's Antigravity CLI running headless, is wrapped
  the same way by
  [delegate-build/sandbox/gemini-review.sh](delegate-build/sandbox/gemini-review.sh):
  writes confined to temp space, outbound network confined to three Google API
  hosts and loopback (with listening on any interface, which `srt` opens
  together with loopback, as it does for Kimi), and the CLI's own
  file-writing tool denied. It needs two `srt` switches the other lanes do not:
  access to macOS's trust service, which `srt` documents as a possible
  exfiltration path, and pseudo-terminals, a rule that also reaches your other
  open terminals. An empty report counts as a failed run, because the CLI can
  exit 0 with no output when a tool is refused.
- The **GPT reviewer**, reached through Codex from a Claude Code main loop,
  runs OS-sandboxed read-only because its request says review-only: the lane
  is the plugin's `/codex:rescue` command, shipped by OpenAI rather than
  defined here, whose agent otherwise adds `--write` and runs workspace-write.
  The plugin's dedicated review commands are user-invocable only, so the skill
  frames the rescue agent as review-only by prompt. Those defaults are pinned
  in the delegate-build skill's [claude-code.md](delegate-build/claude-code.md)
  so a plugin update that widens them gets surfaced, not silently absorbed.
- The **Claude reviewer** gets the same treatment by
  [delegate-build/sandbox/claude-review.sh](delegate-build/sandbox/claude-review.sh),
  which is the standard Phase 4 Claude path. Sandboxing a reviewer while build
  subagents write files unsandboxed sounds inconsistent, but it is just least
  privilege: builders need write access to do the job and reviewers never do.
- From a **Codex** main loop, workers inherit its workspace-write sandbox (Codex
  cannot give a worker a narrower one), so the scout and researcher are
  read-only by instruction only. The Kimi, Gemini and Claude wrapper scripts run
  escalated through Codex's own approval prompt, because srt cannot start
  inside Codex's own sandbox, and re-confine themselves under srt once outside
  it.
- **Everything else** in a Claude Code session, the main loop and the build
  subagents included, runs with Claude Code's own permission prompts. Its
  native Bash sandbox is available and documented in [SETUP.md](SETUP.md), but
  it is opt-in and off in my settings: it trades prompts for a boundary, which
  pays off only when your work mostly stays inside one.

Each review lane's model and effort is pinned from `roster.conf` at the repo
root, the one place either is set (ROSTER.md's escalation row, `/code-review`
at `max`, is not a lane and has no pin). The Kimi, Gemini and Claude wrappers
read `roster.conf` at launch, and for the GPT lane the main loop reads it
through `bin/roster-get` before each dispatch. The in-session
`claude-reviewer` fallback is the exception: it carries rendered pins in its
frontmatter, which change only when `bin/roster-render` runs.
[ROSTER.md](ROSTER.md) explains the roles and which key feeds which lane.

The premise: a git worktree is merge hygiene, not a security boundary. Any
agent that runs `npm install` or a test suite executes third-party code with
your whole account. So the boundary is mechanical wherever a lane runs
headless or on a model without Claude's safety training; permission prompts
only govern sessions a human is actually watching. Where a sandbox is on it
is also an enabler and not only a shield: inside the boundary, commands
auto-run without permission friction.

## Case studies

The design bets above are cheap to assert and hard to test, so when a
project ships the opposite bets at scale, the evidence is worth keeping.

- **[notes/roma-case-study.md](notes/roma-case-study.md)**: Sentient's
  ROMA framework, read against three choices this repo treats as
  load-bearing: verification wired into the path rather than
  configured beside it, mechanical drift audits over prose promises, and
  judgment centralized on one loop rather than distributed through a
  recursive tree. ROMA shipped the opposite of each; the note records
  what that looks like, and credits the ideas of theirs that could
  inspire improvements here.

## Wiring

See [SETUP.md](SETUP.md): everything is symlinks from harness config
directories into this clone. Only Claude Code and those symlinks are
required; every other tool here is optional and retires just the lane that
needs it. [bin/doctor](bin/doctor) reports what is installed and which lanes
that leaves live, which is also the fastest way to see what a partial install
gets you before committing to one.

## Forking

Forking is the distribution model, not a fallback. `bin/install` wires a
clone and `bin/doctor` referees it, but this is not a package: there are no
releases and no compatibility promises, and the parts that make it work
(the persona, ROSTER.md, the preferences in CLAUDE.global.md) are yours to
own from the first day. Install the machinery, fork the identity.

The identity deserves its own word. The `### IDENTITY` section of
AGENT_BEHAVIOR.md gives the agent a working persona (R. Daneel Olivaw,
adapted from Bill Burdick's
[zot/humble-master](https://github.com/zot/humble-master), MIT) and frames
the collaboration as a partnership. It is a deliberate personal choice, not
machinery: nothing else in the repo depends on it, the routing header and
every skill work with any persona or none, and it is the first thing to
rewrite in a fork. Keep the structure, replace the voice.

The transferable ideas are the routing header, the audit skill, the
context-split build workflow, and the roster-verified bindings.

## License

MIT ([LICENSE](LICENSE)). `harness-snapshots/` contains third-party prompt
text redistributed under upstream licenses; see
[its README](harness-snapshots/README.md).
