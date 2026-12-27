# Sandboxing

Agents here run under OS-level confinement (macOS Seatbelt), scoped by trust
and supervision rather than model goodwill:

- The cross-review skill's **Kimi reviewer**, an open-weight model running
  headless through OpenCode (which has no OS sandbox of its own), is wrapped in
  Anthropic's [`@anthropic-ai/sandbox-runtime`](https://www.npmjs.com/package/@anthropic-ai/sandbox-runtime)
  by [kimi-review.sh](kimi-review.sh):
  repo readable but not writable, writes confined to OpenCode's own state
  dirs and temp space, network confined to the Kimi API, OpenCode's model
  catalogs, and loopback (OpenCode 2's local server needs it). It fails closed
  when srt is missing rather than degrading to an unsandboxed run. A checkout in temp space is protected too: each of the
  three wrappers adds the repo it starts in to the blocked paths, unless that
  repo is or holds a folder the lane itself has to write to
  ([lane-settings.mjs](lane-settings.mjs), checked by
  [lane-settings.test.sh](lane-settings.test.sh)).
- The **Gemini reviewer**, Google's Antigravity CLI running headless, is wrapped
  the same way by
  [gemini-review.sh](gemini-review.sh):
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
  in the cross-review skill's [claude-code.md](../claude-code.md)
  so a plugin update that widens them gets surfaced, not silently absorbed.
- The **Claude reviewer** gets the same treatment by
  [claude-review.sh](claude-review.sh),
  which is the standard Claude lane path. Sandboxing a reviewer while build
  subagents write files unsandboxed sounds inconsistent, but it is just least
  privilege: builders need write access to do the job and reviewers never do.
- From a **Codex** main loop, workers inherit its sandbox, normally
  workspace-write (Codex cannot give a worker a narrower one), so the scout and
  researcher are read-only by instruction only. The Kimi, Gemini and Claude
  wrapper scripts run escalated through Codex's own approval prompt, because srt cannot start
  inside Codex's own sandbox, and re-confine themselves under srt once outside
  it.
- **Everything else** in a Claude Code session, the main loop and the build
  subagents included, runs with Claude Code's own permission prompts. Its
  native Bash sandbox is available and documented in [SETUP.md](../../SETUP.md), but
  it is opt-in and off in my settings: it trades prompts for a boundary, which
  pays off only when your work mostly stays inside one.

Each review lane's model and effort is pinned from `roster.conf` at the repo
root, the one place either is set (ROSTER.md's escalation row, `/code-review`
at `max`, is not a lane and has no pin). The Kimi, Gemini and Claude wrappers
read `roster.conf` at launch, and for the GPT lane the main loop reads it
through `bin/roster-get` before each dispatch. The in-session
`claude-reviewer` fallback is the exception: it carries rendered pins in its
frontmatter, which change only when `bin/roster-render` runs.
[ROSTER.md](../../ROSTER.md) explains the roles and which key feeds which lane.

The premise: a git worktree is merge hygiene, not a security boundary. Any
agent that runs `npm install` or a test suite executes third-party code with
your whole account. So the boundary is mechanical wherever a lane runs
headless or on a model without Claude's safety training; permission prompts
only govern sessions a human is actually watching. Where a sandbox is on it
is also an enabler and not only a shield: inside the boundary, commands
auto-run without permission friction.
