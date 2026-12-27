---
name: cross-review
description: Have models from other vendors review a committed change, read-only, and weigh what they find. Use when the user asks for a cross-vendor review, a second opinion from other models or the review lanes, or when the delegate-build or pr-review-loop skill calls it. NOT on your own initiative, since each lane sends the code it reads to that vendor under the user's account.
---

# cross-review — models from other vendors read the change

A lane is a reviewer from one model family: GPT, Kimi, Gemini, or Claude on
opt-in. Each reads a committed change, confined so that it cannot modify it,
and reports findings. Run the steps in order.

## 1. The mechanics file

Before anything else, read the mechanics file for your harness, beside this
SKILL.md: `claude-code.md` in Claude Code, `codex.md` in Codex. It holds the
paths and the call for each lane, which this file leaves out. In any other
harness there is no mechanics file: ask the user which lanes to run, or skip
the lane steps and say so.

## 2. The range

Lanes read commits only, so commit before every lane review. Default: the
merge base with the target branch (a PR's target, else the default branch) to
HEAD; on a fix review, the last lane-reviewed head to HEAD. If uncommitted
changes belong in the review, say so and ask before committing them. A calling
skill that commits its own work needs no such ask.

## 3. Which lanes run

Every INSTALLED no-cost lane runs once on each reviewed head (the Claude lane
only if the user opted in). The lane of this loop's own lineage is opt-in
where the mechanics file offers a path to it, and otherwise skipped with kind
`<lane>:own-lineage`.

`roster.conf` at the root of this skill's repository is the single place
models and efforts are set. `bin/doctor` reports which lanes are live; it is
not on PATH, so the mechanics file gives the path that resolves it. An absent
tool is a legitimate lane skip only as a VERIFIED fact: before calling a lane
absent, run the check in THIS session (doctor, or the lane's own `command -v`
/ plugin lookup) and name it.

Before the lanes start, announce the roster in plain text, naming the head SHA
and its base: the merge base with the target branch on a breadth pass, the
last lane-reviewed head on a fix review. Every lane request carries both. In
the announcement, name every skipped lane and its kind: "not installed",
"installed but the harness is down", "own-lineage" and "denied" (its run was
refused by the approval step) are different facts.
Dropping an INSTALLED no-cost lane is a judgment call the user can veto, never
silent scaling. If no external lane is available, say so and offer the
in-session fallback the mechanics file names, if it names one (Anthropic-billed,
ask first), or skip the review.

The lanes:

- **GPT**: the mechanics file says how to invoke it, pin it and confine it.
- **Kimi (via OpenCode)**: the wrapper pins the model (and optional `#variant`
  effort) from `roster.conf` and runs OpenCode 2's `opencode run --standalone`
  under srt: writes confined to OpenCode's state dirs and temp space, network
  to the Kimi API and model catalogs, plus listening on any interface and
  connecting out to loopback (OpenCode 2's private server needs it, so the
  lane does not contain a deliberate escape through a local service; the
  OpenCode service password and the Claude Code IDE and Antigravity session
  tokens stay unreadable), repo
  read-only: every wrapper write-protects the checkout it is started in, temp
  space included, so start it there. The exception is a checkout that is or
  holds a folder the lane itself writes to (OpenCode's state dirs, `~/.claude`
  for Claude; a dotfiles repo in `$HOME` holds both): that folder stays
  writable, and the wrapper says so on stderr. A wrapper that cannot set the
  block up exits 70 with the reason, and no review ran. If srt is missing the
  wrapper refuses;
  report it and let the user decide, never fall back to a bare
  `opencode run`. "Error starting FSEvents stream" is benign sandbox noise.
  On OpenCode 2 a refused permission returns an error to the reviewer and the
  run goes on (1.x's run-killing auto-reject is gone), but still instruct it,
  as the request's opening does: read-only tools, and it MUST end with the
  deliverable. The wrapper tees stdout to a temp report file (path on stderr
  at launch), so a finished review survives a killed run.
- **Gemini (via Antigravity)**, on trial since 2026-12-25: the wrapper pins the
  model from `roster.conf` (the id carries the effort) and runs Google's `agy -p`
  under srt: writes confined to temp space, network to three Google API hosts,
  plus listening on any interface and connecting out to loopback, repo read-only
  as for Kimi, agy's file-writing tool denied as well, prepaid AI credits never used. Three
  limits: a deliberate escape through a local service is not contained (as for
  Kimi); srt's trustd switch, which agy needs for TLS, is a possible
  exfiltration path by srt's own documentation; and srt's pseudo-terminal
  switch, which agy needs for every command, reaches the user's other open
  terminals. It sends the code it reads to Google under the user's own account
  settings. If srt is missing the wrapper refuses; report it and let the user
  decide, never fall back to a bare `agy -p`, which edits files without asking.
  A refused tool can make agy exit 0 with no output: the wrapper turns that into
  a failure, so report the lane as down, never as "no findings". It tees stdout
  like Kimi, and ends the saved report with agy's notices and any failed exit
  status: a refused tool named there means the report may be partial, so say so.
  A run killed from outside (a timeout, a stopped task) gets no such ending:
  treat what it saved as partial.
- **Claude (OPT-IN — costs Anthropic tokens)**: the wrapper runs headless
  `claude -p` under srt, pinned to the model and effort in `roster.conf`,
  read-only at two layers (tool allowlist + OS boundary; when the repo is
  `~/.claude` itself or holds it, that folder is where the lane keeps its state,
  so only the allowlist holds there), all MCP
  disabled, the same two-layer Director kill as the Kimi lane. Its rubric is the body of
  `agents/claude-reviewer.md`, and it tees stdout like Kimi. If srt is missing,
  take the in-session fallback the mechanics file names and say so; with none,
  the lane is unavailable, and say so. It bills Anthropic tokens, so it is not
  in the default roster: offer it when the user wants an Anthropic-grade pass.

## 4. Compose the request once

Run `request.sh`, beside this file, in the repository under review, and send
its output to a temp file. Every lane gets that same file.

    req="$(mktemp "${TMPDIR:-/tmp}/cross-review-request-XXXXXX")"
    <path to request.sh> --base <base> --purpose "<what the change is for>" > "$req" && echo "$req"

When it refuses (exit 2), there is no request: fix what it names, and start no
lane before it has succeeded.

- `--head <rev>` when the range does not end at HEAD (lanes read files from the
  checkout, so check that commit out first), and `--purpose-file
  <file>` in place of `--purpose` for a longer text.
- `--merge-base <rev>` names the base of the whole change, when the range is
  only its latest part: commits added after a review, fixes or not.
- `--fixes-file <file>` makes it a fix review, and needs `--merge-base`. The file lists the findings the
  range is meant to fix, every lane's and not only its own. The request then
  asks for a fixed / still-open verdict on each, since base and head alone
  cannot certify a closure or separate a regression from an unrelated new
  issue; for defects in the code the fix wrote or changed, and in callers of
  what it changed; and for the same defect class elsewhere in the change.
- `--claims-file <file>` appends a draft PR description or the like and asks
  for every claim the code contradicts.

The request carries `method.md` verbatim, breadth pass and fix review alike.
Add no word cap, top-N or "most severe only" to it: bound the form, never the
count. Copilot's PR review excludes `bin/` by default, so a lane is the only
line-level reviewer that code gets. Why: in a 2026-10 sample of 45 PRs, lanes
asked for a capped, ranked report returned 1 to 9 findings each, and Copilot
then found on the same heads most of what it reported in round one without
any lane having raised it (13 of 21 where the logs recorded the overlap). In
a backtest on 12 of those PRs, one uncapped `gpt-6.1-sol` pass with this
method, before the two additions below, caught 47% of Copilot's round-one
findings, against 29% for a capped ranked pass. The file-list line and the
stale-facts clause were added after the backtest, aimed at its two
misses, and are untested. Sources:
`notes/copilot-review-gap-2026-10.md` in this skill's repository.

## 5. Run the lanes

Run the lanes in parallel. Nothing edits the checkout while one reads it, so
no fixes land between lanes.

## 6. Read and triage

Read every report whole, then triage all lanes together. Check each finding
against the code, and accept or reject it with a reason. A finding outside the
change (pre-existing code or behavior the change does not touch) is named, not
fixed.

## 7. Called directly by the user

Report the findings (who raised each, your verdict and why), then stop. Fix
only when asked.

After fixes, run a fix review: `--fixes-file`, base the last reviewed head,
`--merge-base` the base of the whole change: the first review's
`--merge-base`, or its base when it had none.
At most three fix reviews, then ask.

Then record one combo-log note for the review, in the shape `ROSTER.md` (at
the root of this skill's repository) gives, with `build=none orders=0`:
`director emit --type note --area combo-log "<the record>"`. Emit it with the
report when you accepted nothing; otherwise once the user has declined the
fixes, or after the last fix review. If `director` is not on PATH or the write
is refused, put the record at the end of your report, under a `combo-log`
heading.

## 8. Called by another skill

That skill decides when to run, what to fix, the bounds and the record; steps
1 to 6 are how the review runs.
