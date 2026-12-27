# Setup

This repo is a menu, not a bundle. Claude Code plus a handful of symlinks is
the whole required install; everything else (Codex, OpenCode, Kimi,
Antigravity, sandboxing, the status line) is optional and installs on its own.
A tool you don't have retires the one lane that needs it and changes nothing
else. A few settings ride along with the behavior file, which assumes
auto-compaction is on as a safety net: see Context strategy below.

Platform note: the sandboxed review lanes use macOS Seatbelt through
Anthropic's sandbox runtime, so those are macOS only. Every other part of the
repo is platform independent.

## Clone

Everything is delivered by symlinks from harness config directories into this
repo. Clone it anywhere; the links below are location-independent (the
CLAUDE.md `@`-import is relative and resolves through the symlink's real
path):

    git clone https://github.com/colinsurprenant/skills
    REPO="$PWD/skills"    # or wherever you cloned it
    cd "$REPO"

## Install

    bin/install            # required Claude Code links, then doctor
    bin/install --all      # plus the Codex (links and agent files), OpenCode, and Copilot CLI setup
    bin/install --copilot  # or any subset: --codex, --opencode, --copilot

It first runs `bin/roster-render`, which rewrites the `model:` and `effort:`
lines of `agents/*.md` in the clone from `roster.conf`, so the agent links land
on current files.

Idempotent and non-clobbering: a link already resolving to its documented
target is left alone, and anything else found at a target path, a stray
file or a link to the wrong place, is reported and kept, never replaced. The manual sections below are the same links spelled out,
kept for transparency and for partial installs.

Exit status: a link that cannot be created (for example a parent directory that
cannot be made) is a failure row and exits non-zero, and so does a failed agent
render. A refused link, one whose path is occupied by something else, is judged
by the doctor report's required rows for the always-on Claude Code set, but
under an explicitly requested flag (`--codex`, `--opencode`, `--copilot`,
`--all`) it exits non-zero as well. Otherwise the exit status is doctor's.

`--codex` does more than link: besides the `AGENTS.md` link it links
`cross-review` into `~/.agents/skills`, then `delegate-build` and
`pr-review-loop` beside it, and renders three Codex agent files
(`delegate-builder.toml`, `scout.toml`, `researcher.toml`, pinned from the
`CODEX_*` keys in `roster.conf`) into `~/.codex/agents` as regular files, since
Codex refuses symlinked agent files.
The delegate-build link is what marks the agent files as this clone's: if it
is refused or cannot be created, `--codex` renders no agent files and exits
non-zero. If the `cross-review` link is refused or cannot be created, `--codex`
adds neither `delegate-build` nor `pr-review-loop`. The Claude Code
`delegate-build` and `pr-review-loop` links likewise wait on the Claude Code
`cross-review` link, since both run their lanes through cross-review. A plain
`bin/install` only refreshes the agent files it generated earlier, and only
when `~/.agents/skills/delegate-build` links into the clone it runs from. If
generated files exist but that link is missing or points at another clone, it
prints one "not refreshed" row, touches nothing and does not fail; if none
exist it says nothing. It never creates Codex files or the `~/.agents` links.

## Update

    git pull
    bin/install

Content updates need only the pull: skill and agent bodies resolve through
the symlinks at invocation time, so pulled edits are live immediately (only
the name and description listings snapshot at session start). The exception
is the Codex agent files: they are generated copies, so a pulled change to an
agent body or a `CODEX_*` pin reaches Codex on the next `bin/install`, which
refreshes the ones it generated earlier (when `~/.agents/skills/delegate-build`
links into this clone; see Install). Rerunning `bin/install` also covers a
pull that introduces a new Claude Code link; with no Codex agent files to
refresh it is a no-op otherwise, and it ends with the doctor report. A new
Codex link (such as `~/.agents/skills/cross-review`) needs one
`bin/install --codex`, since a plain run never creates Codex links; until
then doctor shows it as an unmet optional row. OpenCode and Copilot CLI links
work the same way, with their own flags.

`copilot-loop` was renamed `pr-review-loop` and the review lanes moved into a
new `cross-review` skill, so after a pull that crosses this, run `bin/install`
(it links both, and removes the old link unless your fork kept that skill), and rerun `bin/install --codex` if you
use Codex.

The build skill and its agents were renamed to model-agnostic names
(`opus-build` is now `delegate-build`, `opus-builder` is `delegate-builder`,
`opus-reviewer` is `claude-reviewer`, and a `scout` agent was added). After a
pull that crosses the rename, `bin/install` removes each old link that still
names its old target in this clone, silently leaves anything else at those
paths alone, and creates the new ones. If you linked by hand, remove the old three
yourself:

    rm ~/.claude/skills/opus-build ~/.claude/agents/opus-builder.md ~/.claude/agents/opus-reviewer.md

The `iterate` command was removed. After a pull that crosses the removal,
`bin/install` removes its old link by the same rule; if you linked by hand:

    rm ~/.claude/commands/iterate.md

## Check what you have

    bin/doctor

Reports which tools are installed, which symlinks resolve into this clone, and
which review lanes are live. Run it again after any step below.
Its optional Codex rows cover the `~/.agents/skills/cross-review`,
`~/.agents/skills/delegate-build` and `~/.agents/skills/pr-review-loop` links
and each generated agent file, checked whole against `roster.conf` and the
`agents/*.md` bodies (drift names `bin/install --codex` as the fix). With
`codex` on PATH and none of those links nor any generated file, they collapse
to one row saying the skills are not installed for Codex; without `codex` on
PATH, the link rows stay and the agent-file rows give way to one row saying
Codex is not installed.
`bin/doctor --deep` also sends one real prompt through each of the Kimi and
Gemini lanes (so a model that is listed but crashes on use shows up) and
checks the GPT and Codex pins against `codex debug models`. It needs network,
spends a little plan usage on the two prompts, and usually takes under a
minute. Unmet optional checks are informational: they tell you which lane is
retired, not that something is broken. The exit status scores only the
required checks, so a Claude-only install exits 0.

## Required: Claude Code

    mkdir -p ~/.claude/skills ~/.claude/agents ~/.claude/hooks
    ln -s "$REPO/CLAUDE.global.md"            ~/.claude/CLAUDE.md
    ln -s "$REPO/audit-directives"            ~/.claude/skills/audit-directives
    ln -s "$REPO/cross-review"                ~/.claude/skills/cross-review
    ln -s "$REPO/delegate-build"              ~/.claude/skills/delegate-build
    ln -s "$REPO/agents/delegate-builder.md"  ~/.claude/agents/delegate-builder.md
    ln -s "$REPO/agents/claude-reviewer.md"   ~/.claude/agents/claude-reviewer.md
    ln -s "$REPO/agents/researcher.md"        ~/.claude/agents/researcher.md
    ln -s "$REPO/agents/scout.md"             ~/.claude/agents/scout.md
    ln -s "$REPO/hooks/pre-compact.sh"        ~/.claude/hooks/pre-compact.sh
    ln -s "$REPO/away-mode"                   ~/.claude/skills/away-mode
    ln -s "$REPO/hooks/away-mode.sh"          ~/.claude/hooks/away-mode.sh
    ln -s "$REPO/pr-review-loop"              ~/.claude/skills/pr-review-loop

delegate-build and pr-review-loop run their lanes through cross-review, so
their links belong only beside a `cross-review` link into this same clone.
`bin/install` checks that before making them; these commands do not, so make
those two only when the `cross-review` link above points here.

The `hooks/pre-compact.sh` link does nothing until a settings entry names it:
see Context strategy below. The `hooks/away-mode.sh` link is the same: see
Optional: away mode.

If you already have a `~/.claude/CLAUDE.md`, the first link fails rather than
clobbering it: fold your content into your fork of `CLAUDE.global.md`
(replacing the standing rules it carries with your own), then move the old file
away and link. To keep your own file instead, import the behavior file from it
with a line such as `@/path/to/skills/AGENT_BEHAVIOR.md` (a space in the path
needs a backslash before it). `bin/install` and `bin/doctor` look only for the
link, so both then keep reporting it as unmet and exit 1.

`CLAUDE.global.md` `@`-imports `AGENT_BEHAVIOR.md`, which delivers the
behavior file to every session and non-fork subagent, from any entry point.
Skill and agent bodies resolve through the symlinks at invocation time:
edits land live, no session restart needed (only the name/description
listings are snapshotted at session start).

## Optional: Codex CLI, OpenCode, and Copilot CLI

All three consume `AGENT_BEHAVIOR.md` whole: Codex and OpenCode through
their `AGENTS.md` mechanism (neither processes `@`-imports, which is why
the file is self-contained), Copilot CLI through its user-level
`copilot-instructions.md`, loaded in every session regardless of cwd
(verified against Copilot CLI 1.0.80; it does expand relative `@`-imports,
which the file does not use). Link only the ones you use:

    ln -s "$REPO/AGENT_BEHAVIOR.md" ~/.codex/AGENTS.md
    ln -s "$REPO/AGENT_BEHAVIOR.md" ~/.config/opencode/AGENTS.md
    ln -s "$REPO/AGENT_BEHAVIOR.md" ~/.copilot/copilot-instructions.md

Copilot notes: the global file is additive alongside any repo-level
instruction files (Copilot defines no precedence between instruction
sources), and a running session does not pick up changes; they apply from
the next session. To confirm the wiring once, run `/instructions` inside a
session and look for "Home copilot-instructions.md" under the User group.

## Optional: delegate-build on Codex

`bin/install --codex` also makes delegate-build runnable from a Codex main
loop: it links the skill into `~/.agents/skills/delegate-build` (with
`cross-review`, which holds the review lanes, and `pr-review-loop`, which uses
them, beside it) and renders three agent files, `delegate-builder.toml`,
`scout.toml` and `researcher.toml`, into `~/.codex/agents`. They are generated from the `CODEX_*` keys in
`roster.conf` plus the bodies of `agents/*.md`, so the instructions have one
source. Codex refuses symlinked agent files, which is why these are real files,
refreshed by a plain `bin/install` after a pull (only ones it generated
earlier, and only when `~/.agents/skills/delegate-build` links into the clone
you run it from; it never creates them). The manual equivalent:

    mkdir -p ~/.agents/skills
    ln -s "$REPO/cross-review"   ~/.agents/skills/cross-review
    ln -s "$REPO/delegate-build" ~/.agents/skills/delegate-build
    "$REPO/bin/roster-render" --codex ~/.codex/agents
    ln -s "$REPO/pr-review-loop" ~/.agents/skills/pr-review-loop

Since 0.176.0, Codex shows the model each skill's name and path without its
description, so a skill meant to start on its own, like `pr-review-loop`, has
only its name to be picked by. To send the descriptions again, set this in
`~/.codex/config.toml` (checked on 0.179.0):

    [features]
    omit_skill_descriptions = false

As in the Claude Code set, `bin/install --codex` makes the `delegate-build` and
`pr-review-loop` links only when the `cross-review` link points into this clone,
and renders the agent files only when the `delegate-build` link does; these
commands do not check, so run each only when the link it waits on does.

`bin/roster-render --codex <dir> [--check] [--refresh]` renders into any
directory you name, and `--claude <dir> [--check]` does the same for the four
Claude agents, which is how a staged run gets pinned copies; add `--check` to
verify a directory without writing. A symlink at a target path, or a file the
renderer did not generate, is an error in a write and in `--check`, and is
skipped silently under `--refresh`, which only touches files it generated
(that is what plain `bin/install` runs). The agent file format was verified
against Codex CLI 0.179.0.

Start the main loop with `codex --sandbox workspace-write --ask-for-approval
on-request` and invoke the skill as `$delegate-build`. The main loop must be
GPT-6 Astra or a newer Astra, and it cannot see its own model slug, so unless
you named the model in the session it asks you to confirm it before
announcing; on any other model it skips itself. With a sandbox active, under
approval policy `never` (or a granular policy with sandbox approvals off) it
stops before Phase 1, since commits and the lane wrappers need escalation;
under full access with no sandbox it proceeds, since nothing needs escalation.
Workers inherit the main loop's sandbox, so the scout and researcher are
read-only by their instructions only.
[delegate-build/codex.md](delegate-build/codex.md) covers the workflow's side
and [cross-review/codex.md](cross-review/codex.md) the rest: approvals,
escalating the lane wrappers out of Codex's sandbox, and why the GPT lane is
not offered from Codex.

## Optional: status line

Needs `node`. In `~/.claude/settings.json`, the one place that needs a literal
path to your clone:

    "statusLine": {
      "type": "command",
      "command": "node '/path/to/skills/trim/statusline.js'"
    }

The context bar reports raw tokens against the point where compaction fires
when auto-compaction is on and its window is known, and against the
model's full window otherwise. The colours at 100K, 200K and 300K mark cost.
The last band, a blinking skull, means a handoff is due and compaction is
next: it starts at the handoff nudge when one is set, and at 80% of the
compaction point when none is. With auto-compaction off it starts at 500K and
marks a hard wall. With auto-compaction on, no window size configured and no
usable percentage yet (see below), the script has no point to measure
against: it shows the same display, although Claude Code will compact
somewhere under that wall. In every case the skull
starts no earlier than the last colour and no later than 95% of what the bar
measures against, and on a small window the colours are capped as well, at
70%, 80% and 90% of it.

The script works the compaction point out by itself, since the status line
input does not name it. It reads the environment and the user settings file
only (`~/.claude/settings.json`, or the one under `CLAUDE_CONFIG_DIR` when
that is set), and checks the window it finds there against the session. From
Claude Code 2.1.336 on, the percentage in the input is measured against the
window Claude Code really applies, whatever settings scope, flag or default
it comes from. When that percentage does not fit the configured window, or
none is configured, the window is worked out from the percentage instead and
the size is shown with a `~`, as in `200k / ~367k context`. The percentage is
a whole number, so such a size is good to about 5% at the start of a session
and 1% halfway, and it is not used under 10%. Whether auto-compaction is on
still comes from the environment and the user file alone. If a higher scope
turns it off, the bar can still show a compaction point where there is none:
the one of the configured window, or one just under the full window.
It also estimates: the Claude Code docs give no rule for where compaction
fires inside the window, only two examples that both sit about 33K under it,
and the script subtracts that.

## Context strategy

`AGENT_BEHAVIOR.md` assumes auto-compaction is on, as a safety net. Its
"Session lifecycle" bullet tells every main loop in Claude Code, whatever its
model, that the preferred cut is still a handoff to a fresh session, that a
flagged context means writing a handoff at the next boundary, and what to do
after a compaction. If you run with auto-compaction off, a full context
stops the session instead, and the bullet no longer fits: rewrite it in your
fork so that a flagged context means handing off before the wall. Keep its
last sentence for as long as a manual `/compact` is still possible.

The reasoning: I end a long session with a handoff to a fresh one, and keep
compaction under it for the times nobody is there to pick the moment. The
rules, most important first:

1. Keep bulk out of the main session. Delegation does this: see MAIN LOOP:
   DELEGATION in `AGENT_BEHAVIOR.md`.
2. Hand off at a workstream boundary, and before leaving a session idle.
3. Read context size as cost, not as a quality limit.
4. Leave auto-compaction on as the net, and have the handoff written before
   it can fire. A session that was compacted says so at its next turn end
   and asks for a fresh one.

Why:

- **Facts live outside the session**: Director (a separate
  session-coordination CLI of mine, not part of this repo) keeps decisions
  and open items in an append-only log, so they survive a compaction, a
  `/clear` or a harness restart.
- **Recorded facts do not cascade**: a second compaction works on a window
  that already holds the first summary, so what was summarized once can be
  summarized again, further from the source each time. A log entry is
  written once, by the session that had the full context, and stays as
  written: whatever a later session is shown of it is cut from the original,
  not from an earlier summary. The handoff note is the exception: each
  handoff rewrites it, so whatever must outlive the next one belongs in a
  log entry.
- **Size is priced**: every turn re-sends the whole context, and a session
  resumed after its prompt cache expired pays to write all of it again. That
  is why rule 2 includes going idle.
- **A stall costs more than a summary**: with auto-compaction off, a session
  that fills its context while I am away stops until I am back. With it on,
  the session writes its handoff when the context is flagged and keeps
  building. If a compaction then fires, the handoff and the log hold the
  facts, and the summary is steered to keep the rest.

Whether a large context degrades the model by itself is not something this
relies on either way.

These settings in `~/.claude/settings.json` carry it:

    "autoCompactEnabled": true,
    "idleCompaction": false,
    "autoCompactWindow": 750000,
    "env": {
      "DIRECTOR_HANDOFF_NUDGE_TOKENS": "600000"
    }

- `autoCompactEnabled` is on by default. It is spelled out here because the
  behavior file depends on it. `DISABLE_AUTO_COMPACT` or `DISABLE_COMPACT`
  in the environment turns compaction off whatever this key says.
- `idleCompaction` off keeps Claude Code from compacting a session because
  it sat idle.
- `autoCompactWindow` sets where the net sits, in tokens, 100000 at least. A
  `modelSettings.<model id>` line with its own `autoCompactWindow` takes
  precedence over the top-level key in the same file, and the
  `CLAUDE_CODE_AUTO_COMPACT_WINDOW` variable over both. With none of them,
  or with `"auto"` on the per-model line, Claude Code picks the window
  itself. `bin/doctor` then does not know the point, and the status line
  shows an approximate one once a session has used 10% of the window.
  Compaction fires a little under the window: the two examples in the Claude
  Code docs put it about 33K below.
- `DIRECTOR_HANDOFF_NUDGE_TOKENS` is Director's opt-in reminder once a
  session passes that many tokens. Keep it under the point where compaction
  fires, so the handoff is written first, and leave it out if you don't run
  Director. On a model whose context is smaller than the window, compaction
  fires near the top of that context, which can be before a nudge set for
  the window. Director reads the value as a whole number of tokens: digits
  only, no `600k`.

A settings scope that outranks the user file can change any of these, so
look there if a session compacts somewhere else. So can a
`CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` variable left in a shell: for every session
started from that shell, a value from 1 to 100 moves the cut to that
percentage of the window, when that is under the default point. A settings
`env` block that sets the same variable wins over the shell. `bin/doctor`
reports the variable, and reports a nudge that does not come before the
compaction. It works from the user settings file, so it cannot see a model
with a context smaller than the window. Where `CLAUDE_CONFIG_DIR` is set,
the settings file meant throughout this section is the one in that
directory.

The hook is the last piece. `bin/install` links it at
`~/.claude/hooks/pre-compact.sh`, and this entry in `~/.claude/settings.json`
turns it on, with your home directory spelled out and the path in single quotes
of its own:

    "hooks": {
      "PreCompact": [
        {
          "hooks": [
            {
              "type": "command",
              "command": "'/Users/you/.claude/hooks/pre-compact.sh'"
            }
          ]
        }
      ]
    }

Before each compaction, manual or automatic, it appends a line to
`~/.claude/compaction.log` (the trigger, the directory, the session; the file
sits under `CLAUDE_CONFIG_DIR` when that is set) and
prints a short list of what the summary has to keep: who the session is,
what it was doing and what comes next, what is in flight, what it waits on,
and the instructions it was given that are recorded nowhere else. Claude Code
uses that output as instructions for the summary. The two lines about
Director are printed only where the `director` command is installed and
`DIRECTOR_DISABLE` does not switch it off. The hook
never blocks a compaction. The docs do not say how its output combines with a
"Compact Instructions" section in a project's own `CLAUDE.md`. In one manual
`/compact` on Claude Code 2.1.350 the summary held both: the hook's list and
the closing line the section asked for. The session had mentioned that line
before compacting, so the run does not show the section acting on its own,
and it is one run on one version. If you rely on both, run a manual
`/compact` and read the summary.

## Optional: away mode

Away mode keeps a Claude Code session working while I am away for hours or
days. The session works inside limits I set before leaving, parks what needs
me instead of waiting for it, and gives me one list when I am back: every
default it took, with how to undo it, and every item it parked, with its
options and a recommendation. It loosens nothing. What needed my go still
needs it.

It is for Claude Code only, version 2.1.330 or later. A session with nobody
at the terminal needs a timed prompt to bring it back, and Codex and OpenCode
do not document one. Before 2.1.330 a recurring scheduled task expires after
seven days, which is sooner than the session's heartbeat renews itself.

The parts:

- **The project's folder**, `~/.away-mode/<key>/`, holds the whole state and
  sits outside the project. Away mode is on for the project while the folder
  has a `current/` in it with the absence file: the risk line, the standing
  goes, the queue and the cadence for one absence. All the sessions of a
  project share it. The worktrees of one repository are one project, and two
  clones of it are two. Outside git the project is the directory the session
  started in. A session stays with the project it started in, also when its
  shell moves to another one.
- **The script**, `hooks/away-mode.sh`, is the only thing that changes that
  folder (`status`, `rules`, `prepare`, `on`, `off`, `note`). The same script is the
  hook: it gives each session the rules while away mode is on, and prints
  nothing otherwise, so the feature costs no context while it is off.
- **The skill**, `away-mode`, holds the procedures: prepare an absence, turn
  it on, the heartbeat, the return, turn it off. Start with "prepare an
  absence" in a session of the project.

`bin/install` links the skill and the hook. The hook runs only for the
events a settings file registers it under, and the feature needs all four.
Put them in `~/.claude/settings.json`, so that every project has them:
inside the `hooks` object, beside `PreCompact` if you have it, with your
home directory spelled out and the path in single quotes of its own. A single
quote inside the path is `'\''` to the shell, which JSON writes as `'\\''`. A
project's own
`.claude/settings.json` takes the same entries for that project alone.

    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "'/Users/you/.claude/hooks/away-mode.sh'"
          }
        ]
      }
    ],
    "SubagentStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "'/Users/you/.claude/hooks/away-mode.sh'"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "AskUserQuestion|EnterPlanMode|ExitPlanMode",
        "hooks": [
          {
            "type": "command",
            "command": "'/Users/you/.claude/hooks/away-mode.sh'"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "'/Users/you/.claude/hooks/away-mode.sh'"
          }
        ]
      }
    ]

Claude Code normally picks up edits to hooks in a settings file while it
runs, and `/hooks` lists what a session has. Relaunch a session that was
running when the entries went in all the same: whether `/plan` goes through
`ExitPlanMode` is decided when a session starts. What each entry does while an absence file is in force:

- `SessionStart` prints the rules at a new session, after a resume, after
  `/clear` and after a compaction. Leave its matcher out: a matcher that
  names only some of those leaves a session without its rules after the
  others.
- `SubagentStart` gives a sub-agent the three rules that bind it. Claude
  Code's built-in `web-fetch` sub-agent runs only the hooks of managed
  settings, so it does not get them.
- `PreToolUse` refuses the question tool and plan mode, with a reason that
  tells the session to take a recorded default or to park the choice.
- `Stop` gives the rules to a session that was already running when away mode
  went on, at the end of its next turn. After that it blocks a turn from
  ending, once, when the session has no away heartbeat among its scheduled
  tasks. It reads those from a list Claude Code sends, and does not block when
  the list is missing, or in a headless `claude -p` run.

The hook needs `jq`. Without it, it loads no rules and guards nothing, and
says so in the session.

Two side effects of the entries, both from the Claude Code docs. With
`ExitPlanMode` in a hook matcher when a session starts, `/plan` enters plan
mode instead of opening its sidebar. And the four hooks run in every session on the machine: in a
project with no absence in force each one looks for a folder and exits.

### Why the folder is outside the project

The absence file carries the standing goes, so where it comes from matters. A
file inside a checkout can arrive with a clone, a pull or a checkout, and git
replaces an ignored file without asking when a branch tracks one of the same
name. Nothing in a repository is read here, so nothing in one can turn away
mode on, change an absence or end it.

That is so unless the home directory is itself a git checkout. If yours is,
keep `.away-mode` out of it, and expect every folder below it that has no
repository of its own to count as one project.

It is also said of files only. A project's own Claude Code settings can set variables
and run hooks of their own once I trust the folder, and no script can guard
against that.

The script trusts whatever can write in `~/.away-mode`, as it trusts me. If
the folder is deleted during an absence, the sessions read that as off and stop
using the standing goes.

### Permission prompts

The hook covers the question tool and plan mode. It does not cover a
permission prompt, and nobody answers one during an absence. In the
`default`, `acceptEdits` and `plan` modes a prompt waits, and some actions
still prompt in `bypassPermissions`. In `auto` mode,
Claude Code goes back to prompting after its classifier blocks three actions
in a row, or twenty in a session. After three in a row the first prompt times out after
two minutes and the session carries on, but outside Code Mode the next one
in the same run waits for an answer.

`permissions.denyInsteadOfPrompting` is the setting for this. Set to `true`
in the user settings file, or in a settings file passed with `--settings`
when the session is launched, it makes Claude Code refuse a call that would
prompt, and the session parks it under its rule 4. It needs Claude Code
2.1.319 or later, and a project's own settings cannot set it. With it on,
Claude Code also leaves out the question tool, and the plan tools except
for a teammate in an agent team, so the `PreToolUse` entry has little left
to refuse. In `auto` mode a turn then ends after twenty calls in a row that
the classifier blocked or a safety check refused, and the heartbeat brings
the session back. I read this in the docs for
Claude Code 2.1.353 (Permission modes, "When auto mode falls back", and the
settings reference).

In the user settings file it holds for my other sessions too, so I want it only
while I am away. The skill recommends it when it prepares an absence, sets it
when away mode goes on, and at the off tells me that it is still on, which
projects are still away, and asks whether it goes out. In one check on 2.1.356,
sessions that were already running picked it up without a relaunch, and had
their prompts and the plan tools back once it was out. The question tool
stayed listed in a session that was already running, so there the `PreToolUse`
entry is still what refuses it.

An unattended session runs three commands of the script by itself. Allow them in
`~/.claude/settings.json`, so that none can wait on a prompt. `on` and
`off` stay out of it: I am there for those.

    "Bash(~/.claude/hooks/away-mode.sh status *)",
    "Bash(~/.claude/hooks/away-mode.sh rules *)",
    "Bash(~/.claude/hooks/away-mode.sh note *)"

With Claude Code's sandbox on, `~/.away-mode` also belongs in
`sandbox.filesystem.allowWrite`.

### The usage ceiling

Claude Code gives a subscriber's status line the share used of each rate-limit
window, and no hook's input carries it (docs, December 2026). So
`trim/statusline.js` writes it to `~/.away-mode/usage`, once that folder
exists, and `away-mode.sh status` prints it with its age. The absence file can
name a ceiling, such as 80% of the seven-day window. At or over it the
sessions start nothing new until the window resets or the number is under it
again, so that an absence leaves me what I need when I am back.

It needs `trim/statusline.js` as the status line. Without it `status` says
`not known`, or shows a last reading that gets older, and one more than an hour
old holds nothing. The numbers are the account's, so my own sessions count
too. All interactive sessions on the machine keep them in the one file, each
after a response of its own and never on a mere redraw, so the reading is from
the last response and the age is its age. It is meant for one account per
machine. Not every window is always there: on 2.1.356 my account showed the
seven-day one alone. Codex, Kimi and Antigravity have limits of their own,
which nothing here reads.

### The login

A login has an end date, and using Claude Code does not move it. Once it has
ended every request fails, so an absence that outlasts the login stops every
session that uses it, and I would find out at the return.
`claude auth status --text` gives the date, often as a range, and `/login`
starts a new login. The skill compares the earliest date with my return when it
prepares an absence. A login I made in December 2026 was good for about four
weeks.

For longer than that there is `claude setup-token`. It prints a token that
lasts a year and changes nothing else: every session of the absence has to be
started with the token in `CLAUDE_CODE_OAUTH_TOKEN`, and a `/login` in one of
them puts that session back on a login. To check, run
`claude auth status --text` in the shell the sessions are started from: the
line with the end date is there for a login only. With the token there is no
Remote Control, and no claude.ai connectors.

All but the four weeks is from the Claude Code docs (Authentication). They do
not say whether a session that is already running recovers after a new login,
so I log in before I leave.

### Checking it

`bin/doctor` has an "Away mode" section: the two links, `jq`, which of the
four entries the user settings file holds, the permission setting above, and
whether away mode is on for the project it is run from. An entry is reported
as a gap when its matcher leaves out part of what the hook is there for,
when the handler that names the hook runs in the background or on a
condition, and when `disableAllHooks` is on. A `SubagentStart` matcher
counts only when it plainly lets every agent type through. Doctor looks for
the hook's name in the command, and reads the user settings file only: it
does not show that the command works, and entries in a project's own
settings, a local settings file and managed settings are outside what it
sees.

`hooks/away-mode.test.sh` runs the script in throwaway projects: its commands,
several sessions turning away mode on, writing and turning it off at once,
worktrees and clones, the hook at each event, and the size of the printed
rules against the 10,000 characters Claude Code allows a hook.

Not documented by Claude Code, so the rules cover both outcomes: what a
compaction and a `/clear` do to a session's scheduled tasks. The rules tell a
session to list its timers after either one and to arm what is missing, and
the `Stop` entry catches a session that did not. In one drill on Claude Code
2.1.353 a task made with `CronCreate` was still listed after a manual
`/compact` and after a `/clear`. In the same drill a sub-agent got its rules
from `SubagentStart` and no `SessionStart` ran for it. Each of these is one run
on one version.

A headless `claude -p` run started inside a project that is away gets the
rules too, with a line saying that the heartbeat is not for it, and its turn
ends as usual. The hook knows such a run by `CLAUDE_CODE_ENTRYPOINT`, which
Claude Code sets to `sdk-cli` for it. I saw that on 2.1.358, and the docs do
not describe the variable. Should it change, the run is blocked once at its
turn end like any other, and can end on a message about the heartbeat instead
of its answer: before this exception one run of a one-line question took nine
turns and did.

### Not in this version

A stall check between sessions, an outage watcher and a digest. A project with
its own procedure for one of these writes it into its absence file. Turning
away mode on or off by remote message is not in this version either, and no
absence file can add it.

## Optional: review lanes

The `cross-review` skill runs whichever of these are installed and reports the
ones it skipped; delegate-build and pr-review-loop go through it. None is
required; with none of them the review falls back to the in-session
`claude-reviewer` agent (Claude Code only) or is skipped. Lanes
are named by model family (Claude, GPT, Kimi, Gemini); the model inside a lane is
pinned in `roster.conf` and can change without renaming the lane. The path
that reaches it is fixed in code (the Codex plugin, the sandboxed `claude` and
`agy` wrappers), except Kimi's provider, which is part of its `roster.conf` slug.

| Lane | Needs | Notes |
| --- | --- | --- |
| GPT (via Codex) | the `openai/codex-plugin-cc` Claude Code plugin, plus the `codex` CLI on PATH, logged in | read-only only because the request says review-only. The lane dispatches the plugin's own `/codex:rescue` command, not one defined here: the plugin's dedicated `/codex:review` commands are user-invocable only, so cross-review frames the fix-capable rescue agent as review-only by prompt; without that framing the rescue agent adds `--write` and runs workspace-write |
| Kimi (via OpenCode) | `opencode` 2.x, a Kimi provider, and `srt` | model and optional reasoning variant pinned from `roster.conf` at the repo root; change the slug there if your provider spells it differently, and add that provider's API host to `network.allowedDomains` in `cross-review/sandbox/kimi-srt-settings.json`, or the sandbox blocks it. OpenCode 2's local server needs loopback, so the sandbox lets the reviewer listen on any interface and connect out to localhost, which reaches every service listening there. The sandbox keeps the reviewer off your files and the open internet; it is not a boundary against a deliberate escape through a local service. It does block the OpenCode service password and the Claude Code IDE and Antigravity session tokens, the three known routes to an unsandboxed agent |
| Gemini (via Antigravity, on trial) | `agy` on PATH, signed in once interactively, a Google AI plan that includes the pinned model, and `srt` | model pinned from `roster.conf` at the repo root, as an id from `agy models` that carries the effort. Written and tested against `agy` 1.6.4. The sandbox confines writes to temp space, and outbound network to three Google API hosts and localhost; the localhost and listening limits described for Kimi apply here too. `agy` needs two `srt` switches the other lanes do not. `enableWeakerNetworkIsolation` lets it check TLS certificates through macOS's trust service, which `srt` documents as a possible way for data to leak out. `allowPty` gives it the pseudo-terminal it runs commands in, and `srt`'s rule for that also reaches your other open terminals. The wrapper never uses your prepaid AI credits: past the plan's quota the lane stops. The lane sends the code it reads to Google. With telemetry on for your account, Google may use those sessions to improve its models and its staff may read them, so check **Enable Telemetry** under `/config` in `agy` before you point it at private code |
| Claude (sandboxed, opt-in) | `claude` on PATH and `srt` | model and effort pinned from `roster.conf` at the repo root |

Each of the four review lanes takes its model and effort from `roster.conf`
at the repo root, the one place either is set. (ROSTER.md's escalation row,
the built-in `/code-review` at `max`, is not a lane and has no pin.) The lanes
read it at launch, so an edit there is live with no reinstall. The agent files
are the exception: the `model:` and `effort:` lines in `agents/*.md` change
only when `bin/roster-render` runs, and the Codex agent files are copies, both
refreshed by `bin/install`. [ROSTER.md](ROSTER.md) explains the roles and
which key feeds which lane, and `bin/doctor` prints the pins each lane will
use. Every sandboxed wrapper takes `--dry-run`, which prints the command it
would run without running it, so a pin can be checked on a machine without
srt.

From a Codex main loop, the Kimi, Gemini and Claude lanes run the same
wrappers through `~/.agents/skills/cross-review/sandbox/`, each escalated
out of Codex's sandbox because srt cannot start inside it. The GPT lane is
that loop's own lineage and is not offered, and there is no in-session Claude
fallback.

The three sandboxed lanes refuse to run without the sandbox runtime rather than
degrading to an unsandboxed run:

    npm i -g @anthropic-ai/sandbox-runtime

Those wrappers also neutralize Director, a separate session-coordination CLI
of mine that is not part of this repo. If you don't have it, that wiring costs
nothing and can stay as it is. The combo-log note that a delegate-build run or
a standalone cross-review writes runs `director emit` when Director is on PATH
and otherwise goes at the end of the run's summary; the swap procedure in
[ROSTER.md](ROSTER.md) also runs `director emit`.

## Optional: Claude Code Bash sandbox

Off in my own settings, so treat it as opt-in rather than recommended. It
trades permission prompts for a Seatbelt boundary: sandboxed commands run
without prompting, anything escaping the sandbox prompts individually. That
trade is worth it when you want commands to auto-run inside a boundary, and it
gets in the way when your work routinely reaches outside one. Try it, and turn
it off if the escapes outnumber the saved prompts:

    "sandbox": {
      "enabled": true,
      "excludedCommands": [
        "docker *", "gh *",
        "git push", "git push *",
        "git pull", "git pull *",
        "git fetch", "git fetch *",
        "git -C *"
      ],
      "filesystem": {
        "allowWrite": ["~/.director"]
      }
    },

`excludedCommands` covers the documented macOS incompatibilities (docker's
daemon architecture, gh's Go TLS verification under Seatbelt) plus network
git: SSH cannot negotiate through the sandbox proxy, and the `git -C *`
entry is the backstop for command shapes the plain patterns miss. Grow
`allowWrite` from evidence: the standing out-of-workspace writers you
actually hit (`~/.director` is my session-coordination log, drop it if you
don't run Director).

This sandbox and the review lanes' own cannot nest. The Kimi, Gemini and Claude
lanes start `srt` themselves and the GPT lane runs in the Codex plugin's own
sandbox, and neither can start inside this one. With this setting on,
cross-review asks to run each lane's command outside it. A lane you refuse is
skipped, and so is every external lane if you set
`sandbox.allowUnsandboxedCommands` to `false` without covering the lane commands
in `excludedCommands`. `bin/doctor --deep` starts the Kimi and Gemini lanes, so
run it from your own terminal: inside this sandbox it reports both as down.

## Harness snapshots

`bin/fetch-harness-prompts` refreshes `harness-snapshots/{codex,opencode}/`
from the installed Codex binary and the sst/opencode repo; narrow it with
`--only codex` or `--only opencode` if you have just one. The fetcher needs
Python 3.11+ and dies when a requested harness is absent, so on a Claude-only
install a non-zero exit here is the expected steady state: the
`audit-directives` skill reports the failed fetch and audits against the
committed snapshots instead.
`harness-snapshots/claude-code/` is generated from inside a live session by
the `audit-directives` skill, one folder per model, and intentionally left
untracked; see
[harness-snapshots/README.md](harness-snapshots/README.md).
