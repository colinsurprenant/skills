# skills

My setup for writing software with coding agents. It is built around Claude
Code, and also supports Codex CLI, OpenCode and GitHub Copilot CLI. It adds a
shared set of working rules, skills for long builds, pull request review and
unattended sessions, and code review by models from several vendors.

It is a personal configuration, published so that you can use it as it is, fork
it, or take the parts you like. There are no releases and no compatibility
promises.

## What you get

| Part | What it does | How you use it |
| --- | --- | --- |
| [Behavior file](AGENT_BEHAVIOR.md) | One set of working rules for all four harnesses | Loads by itself in every session |
| [delegate-build](delegate-build/SKILL.md) | Runs a long build: the main session plans and reviews, fresh agents write the code, and models from other vendors review it | `/delegate-build`, or `$delegate-build` in Codex |
| [copilot-loop](copilot-loop/SKILL.md) | Takes a pull request through GitHub Copilot's review in as few billed rounds as possible | `/copilot-loop`, or ask the agent to handle the Copilot review |
| [away-mode](away-mode/SKILL.md) | Keeps Claude Code sessions working while you are away, and gives you one list of what it decided and what needs you | Needs [some settings](SETUP.md#optional-away-mode) first, then ask Claude to prepare an absence |
| [audit-directives](audit-directives/SKILL.md) | Checks the behavior file against the harnesses' own system prompts, and finds rules that are now redundant or in conflict | `/audit-directives` |
| [Agents](agents) | A builder, a code reviewer, a researcher and a scout, each with its model and effort set in [roster.conf](roster.conf) | The skills call them, and Claude can too |
| [Status line](trim/statusline.js) | Shows how full the context is and, when it can tell, how close a compaction is | Needs [one setting](SETUP.md#optional-status-line) |

## Before you install

- **It applies everywhere.** The installer makes my rules your global
  `~/.claude/CLAUDE.md`, so they load in every Claude Code session, in every
  project.
- **It comes with my persona and preferences.** The agent is told to act as
  R. Daneel Olivaw, Asimov's robot, and to follow my habits for shell and git
  commands. To change that first, see [Make it yours](#make-it-yours).
- **It installs links, not copies.** They point into your clone, so put the
  clone somewhere permanent.

You need Claude Code, `git` and `bash`. Everything else is optional, and a tool
you don't have only turns off the part that needs it. The sandboxed review
lanes run on macOS only.

## Install

1. Clone the repository and run the installer:

       git clone https://github.com/colinsurprenant/skills
       cd skills
       bin/install

2. Read the report it ends with. It lists what is installed and what is
   missing. Unmet optional checks are fine. Only a summary line that counts
   `REQUIRED unmet` checks means something needs fixing.

3. Start a new Claude Code session and type `/`. `delegate-build`,
   `copilot-loop`, `away-mode` and `audit-directives` should be in the list.

The installer never replaces a file you already have. You can run it again at
any time, and `bin/doctor` prints the report without installing anything.

### If you already have a `~/.claude/CLAUDE.md`

The installer leaves your file alone, installs everything else, and ends with an
error, because my behavior file is not loaded. Choose one:

- **Keep your file and add my rules to it.** Put this line in it, with the path
  to your clone:

      @/path/to/skills/AGENT_BEHAVIOR.md

  The report will keep counting `~/.claude/CLAUDE.md` as unmet, which you can
  ignore.
- **Use mine.** Move the parts you want to keep into `CLAUDE.global.md` in your
  fork, move your old file away, and run `bin/install` again.
- **Do without my rules.** The skills still install. `delegate-build` is the one
  that counts on them: it assumes its builders already follow them.

### Codex, OpenCode and Copilot CLI

    bin/install --codex      # the behavior file, delegate-build and copilot-loop
    bin/install --opencode   # the behavior file
    bin/install --copilot    # the behavior file
    bin/install --all        # all three

Each of these also does the Claude Code install.

### Optional parts

These need a setting or another tool. [SETUP.md](SETUP.md) has the steps.

| Part | What it needs |
| --- | --- |
| [Review lanes](SETUP.md#optional-delegate-build-review-lanes) for `delegate-build` and `copilot-loop` | For each vendor, its command-line tool and your own account: Codex for GPT, OpenCode for Kimi, Antigravity for Gemini. The Kimi, Gemini and sandboxed Claude lanes also need Anthropic's sandbox runtime. |
| [Away mode](SETUP.md#optional-away-mode) | Hook entries in `settings.json`, and `jq` |
| [Status line](SETUP.md#optional-status-line) | One entry in `settings.json`, and `node` |
| [Compaction hook](SETUP.md#context-strategy) | One entry in `settings.json` |

### Update

    git pull
    bin/install

### Uninstall

From your clone, list the links that point into it:

    find ~/.claude ~/.codex ~/.config/opencode ~/.copilot ~/.agents -maxdepth 2 -type l -lname "$(pwd -P)/*" 2>/dev/null

Then run the same command with `-delete` at the end. If you used `--codex`, also
delete the three generated files, `delegate-builder.toml`, `researcher.toml` and
`scout.toml`, from `~/.codex/agents`. Last, remove any status line or hook
entries you added to `~/.claude/settings.json`.

## How the main parts work

### delegate-build

A long build outgrows one context window. `delegate-build` keeps the plan and
the review in your main session and gives the coding to fresh agents:

1. The main session settles open questions with you and writes the work orders.
2. Fresh builder agents carry them out.
3. The main session checks the results against the acceptance criteria.
4. Review lanes read the change. A lane is a reviewer from one model family:
   GPT, Kimi, Gemini (on trial) or, if you ask for it, Claude. Whichever ones
   you have installed run.
5. Valid findings are fixed and reviewed again, for at most three cycles.

In Claude Code it needs Fable or Opus as the main model.

**It costs more than one session working alone.** On a task that fits in one
session it cost about four times as much for equal quality. On a task that
spanned two sessions it cost 2.8 times as much, with no clear gain in
correctness but much stronger tests. That is one build each way, and a build
lasting several days has not been measured. Use it when a build will not fit in
one session, not to save money.

### copilot-loop

Copilot bills every review round, and later rounds often find problems in the
fixes for earlier ones. So the review lanes read the whole change before Copilot
does, and read every fix before the next round is requested. The loop stops when
a review raises nothing you accept above low severity, or after three rounds.
The data behind it is in
[notes/copilot-review-gap-2026-10.md](notes/copilot-review-gap-2026-10.md).

### The behavior file and its audit

[AGENT_BEHAVIOR.md](AGENT_BEHAVIOR.md) has a shared core, plus sections for
particular harnesses and models. A rule stays only while a harness that reads it
does not already enforce it. Harness prompts change, so
[harness-snapshots/](harness-snapshots/README.md) keeps copies of them, and
`audit-directives` compares the file with the current ones. It covers Claude
Code, Codex and OpenCode, not Copilot CLI.

### Sandboxing

The review lanes that run without anyone watching are confined by the operating
system: they can read the repository but not change it, and their network access
is limited. The GPT lane uses Codex's own sandbox; the Kimi, Gemini and Claude
lanes use Anthropic's sandbox runtime, and refuse to run without it. Your main
session and the builder agents are not sandboxed; they run under Claude Code's
own permission prompts.
[delegate-build/sandbox/README.md](delegate-build/sandbox/README.md) covers each
lane, its limits and the reasoning.

## Make it yours

Fork the repository, clone your fork, and change these before you install:

- **The persona:** the `### IDENTITY` section of
  [AGENT_BEHAVIOR.md](AGENT_BEHAVIOR.md). Nothing else depends on it, so you can
  rewrite it or delete it. Mine is adapted from Bill Burdick's
  [zot/humble-master](https://github.com/zot/humble-master) (MIT).
- **Personal preferences:** everything below the import line in
  [CLAUDE.global.md](CLAUDE.global.md).
- **Models and effort:** [roster.conf](roster.conf), the one place they are set.
  [ROSTER.md](ROSTER.md) explains each role. Run `bin/install` after a change.

## Also in this repository

- [bin/doctor](bin/doctor): the installation report. `--deep` also sends a real
  prompt through the Kimi and Gemini lanes.
- [bin/measure-session](bin/measure-session): what a Claude Code session cost at
  list prices, and where its tokens went.
- [bin/codex-broker-stop](bin/codex-broker-stop): stops the Codex background
  process that a GPT review leaves running in a worktree. macOS only.
- [hooks/pre-compact.sh](hooks/pre-compact.sh): tells Claude Code what to keep
  when it compacts a session.
- [notes/roma-case-study.md](notes/roma-case-study.md): what another agent
  framework, built on the opposite choices, shows about the ones made here.

Some skills also write records to
[Director](https://github.com/colinsurprenant/director), a separate tool of mine
that keeps decisions and open work across sessions. They work without it.

## License

MIT ([LICENSE](LICENSE)). `harness-snapshots/` contains third-party prompt text
redistributed under upstream licenses; see
[its README](harness-snapshots/README.md).
