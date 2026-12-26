---
name: audit-directives
description: Audit AGENT_BEHAVIOR.md against the live harness system prompts — fetch fresh Codex/OpenCode prompts, diff them against the committed snapshots, and classify every affected directive as absent, duplicate, or conflict. Use on any Claude Code release or update, on a new Claude model generation, on a Codex CLI version bump, on an OpenCode update, or on demand after editing AGENT_BEHAVIOR.md.
---

# audit-directives — does each directive still earn its keep?

Why this exists: AGENT_BEHAVIOR.md is meant to carry only what the harness
prompts don't already carry. Those prompts change under us. A directive that was
load-bearing last month may now be restated verbatim by the harness (dead weight
in every context window) or contradicted by it (actively harmful — the file's own
routing rule says the harness wins, so a stale directive just loses, loudly).
Neither failure is visible from inside a session. Committed snapshots of the
harness prompts turn that invisible drift into a git diff.

Run every command from the repo root.

## Step 1 — Fetch

`bin/fetch-harness-prompts` (narrow with `--only codex` or `--only opencode`).
Narrowing has a reporting cost: a harness not fetched this run keeps a stale
baseline, so its clean diff in Step 2 is not evidence of no drift — that
harness is NOT AUDITED, and Step 5 must say so.
It writes `harness-snapshots/codex/prompt-1.txt…prompt-N.txt` and
`harness-snapshots/opencode/<model>.txt`, each with a `metadata.json`. Codex
ships prompts per model family — audit the file(s) marked `"active": true` in
`codex/metadata.json` (keyed to the model in `~/.codex/config.toml`, listed as
`configured_model`), not prompt-1, which is merely the largest. A model may
carry TWO actives — a base prompt and a personality-template variant differing
by one placeholder; audit both, noting they are near-identical. If metadata
says `"active_source": "heuristic"`, the flag is a marker-based guess (no or
unmatched configured model) — treat the active choice as unverified and say so
in the report. Output carries no timestamps, so a refetch with no upstream
change diffs clean (for OpenCode this holds when metadata's `ref` is a version
tag; a default-branch ref moves on its own).

If the fetch fails, report the failure plainly and continue the audit against
whatever is already committed. A stale snapshot is worth auditing; a skipped
audit is not.

## Step 2 — Detect drift

`git add -N harness-snapshots/ && git diff HEAD -- harness-snapshots/`

(`add -N` makes brand-new files — a first baseline, a prompt file a release
added — show up in the diff; plain `git diff` silently skips untracked files.
Diff against `HEAD`, not the index: `add -N` on the directory also stages the
removal of deleted files, so a prompt a release dropped vanishes from a plain
`git diff` — seen on OpenCode 2, which dropped the file K3 used to receive.)

The diff IS the change detector. The audit's scope is the changed files only —
a harness whose files are unchanged has nothing to audit, provided its
snapshot was refreshed this run. Unchanged-after-refetch and unfetched are
different facts; only the first means no drift. Read the diff hunks,
not just the file list: what the harness *added* is what can now duplicate or
contradict a directive.

If the user explicitly asked for a full audit, ignore the diff and audit
everything.

## Step 3 — Claude Code (no fetching — this is the point)

No script can retrieve the Claude Code system prompt. It doesn't need to: you are
running inside Claude Code and its system prompt is in your context. Read it
there.

Sanity markers: AGENT_BEHAVIOR.md's Claude Code routing line says the harness
already covers faithful reporting and parallel tool calls. The live prompt's
harness prose, after the snapshot's exclusions below, should contain each
sentence that claim rests on, verbatim. Check it with those exclusions
applied: AGENT_BEHAVIOR.md itself quotes the reporting sentence, so an
unfiltered prompt can pass after the harness dropped it.

    Report outcomes faithfully: if tests fail, say so with the output
    Independent tool calls can run in parallel in one response.

If any is **missing**, treat the entire Claude Code prompt as changed and
audit it in full, and check whether the routing line's claim still holds: the
prompt may have reworded the sentence rather than dropped it. (Two earlier
markers left the prompt this way, and each rule moved to SHARED: the
comment-idiom sentence, gone from the Opus 5.5 prompt by 2026-11-27, and
"For actions that are hard to reverse or outward-facing, confirm first",
gone from the Opus 5.6 and Sonnet 5.6 prompts by 2026-12-22 on Claude Code
2.1.356. The Fable 5.2 prompt still had the second on 2026-12-16, so it is
no longer a marker on any model.)

Either way, diff first and refresh the baseline last: the order below says
when the refresh happens, after a full audit too, and the one case where
nothing is written.
Claude Code drift still becomes a diff, just not a git one:
`harness-snapshots/claude-code/` is gitignored and local-only (Anthropic
doesn't publish this prompt, and the snapshot embeds machine-specific paths),
so the baseline is the previous local snapshot, not a committed one. It holds
one folder per model, `harness-snapshots/claude-code/<model>/`, named by the
model's canonical name: the model id from the environment without a provider
prefix (`anthropic/`, `us.anthropic.`), a bracket suffix (`[1m]`), a version
suffix (`-v1:0`) or a date suffix (`-20250929`, `@20250929`). So
`anthropic/claude-fable-5-2[1m]` and `claude-fable-5-2` share the folder
`claude-fable-5-2/`. A usable folder name is a plain name: letters, digits,
`.`, `-` and `_`, starting with a letter, as every Claude model name is. Any
other name is ruled out, and so is a model folder that exists as anything but
a real directory (a symbolic link, a file): read nothing from it, file
nothing under it, and say so in the report.
The prompt varies with the model, so a session on one
model neither diffs against another model's baseline nor overwrites it. Each
folder holds:

- `system-prompt.txt` — the live system prompt's
  harness prose, verbatim. EXCLUDE: tool/function schemas (except the Agent
  tool's description, next file) and the tool-system preamble,
  system-reminder rosters (skills, agent types, MCP instructions),
  the gitStatus session block, and the appended AGENT_BEHAVIOR.md sections
  (`### IDENTITY` / `### CRITICAL BEHAVIOR`) — including those would make the
  audit compare the file against itself. If a sentence contains harness tool
  markup you cannot emit literally, normalize it (e.g. backtick the tag name)
  and record that.
- `agent-tool.txt` — the Agent tool's
  `description` text, verbatim, without its parameter schema. It is the one
  tool description kept: Claude Code's delegation guidance lives there, and
  it bears on MAIN LOOP: DELEGATION (on 2026-11-27 its "When in doubt, don't
  spawn" conflicted with that section's lean toward delegating, a conflict the
  prose snapshot could not show).
- `metadata.json` — `{"excludes": [...],
  "model": "<exact model id from the environment>", "normalizations": [...]}`.
  No timestamps.

In this order:

1. **Old layout first.** Snapshot files that sit directly in
   `harness-snapshots/claude-code/` date from before the per-model folders.
   Move them into the folder their metadata.json names (its `model`, as a
   canonical name). If that folder already exists, or the metadata is missing
   or unreadable, or it gives no name or one ruled out above, leave the files
   where they are and say so in the report. This move is the one time a run
   creates a folder for a model it is not running on.
2. **Compare.** Write the live prompt's prose and the Agent tool's
   description to temp files and `diff` each against the snapshot in this
   session's model folder. That diff scopes this audit the same way Step 2
   scopes the others — but only if every sanity sentence was found and the
   folder's metadata.json names this session's model, by canonical name: the
   prompt varies with model and session settings, so a cross-model diff is
   noise, not drift. A line that differs only in how the model id is spelled
   is not drift either.
3. **No usable baseline?** Whenever there is no such snapshot to diff against,
   or the conditions in 2 do not all hold, this run is the baseline — audit
   the full prompt. That covers a model with no folder yet, a name or folder
   ruled out above, a folder that lacks one of the three files, and a
   metadata.json that is unreadable, names no model or names another one.
4. **Refresh last.** Only once Step 5's report is written, replace this
   model's folder with the three files, creating it when there was none.
   Until then the old baseline stays as it was, so a run that stops early is
   diffed again the next time. For a name or folder ruled out above, write
   nothing; the report has already said so.

Apart from the move in 1, never read, change or remove another model's
folder.

One sentence is checked on every run, whatever the diff shows: the sentence
in the MAIN LOOP: SESSION LIFECYCLE bullet that says auto-compaction is on
as a safety net. Where a fork has rewritten it to say off, check it the
same way in the other direction. The prompt cannot settle that sentence: its
context-management paragraph (a long conversation is summarized, no need to
hand off mid-task) was there with auto-compaction off (observed 2026-11-29,
Claude Code 2.1.332), so it does not follow the setting. Check whether
auto-compaction is on in the session's effective configuration. What decides
it includes `autoCompactEnabled` in the user settings file (on when absent),
any settings scope that outranks it, and `DISABLE_AUTO_COMPACT` or
`DISABLE_COMPACT` in the environment. The sentence stands when it says what the configuration is, and
is stale when it says the opposite. Stale in this repository's wording means
auto-compaction has been turned off: a full context then stops the session,
and the whole bullet needs rewriting for that case, not only its first
sentence. The rest
of the bullet is an ordinary directive, judged in Step 4 like any other.

## Step 4 — Classify

For each changed harness, pull the directives that actually route to it:

| AGENT_BEHAVIOR.md section | Applies to |
| --- | --- |
| `SHARED — all models, all harnesses` | every harness |
| `MODEL: CLAUDE FABLE/MYTHOS` | Claude Code, Fable or Mythos main loop |
| `MODEL: CLAUDE OPUS` | Claude Code, Opus main loop |
| `MAIN LOOP: DELEGATION` | Claude Code, Fable, Mythos or Opus main loop |
| `MAIN LOOP: SESSION LIFECYCLE` | Claude Code, every main loop |
| `HARNESS: OUTSIDE CLAUDE CODE` | Codex, OpenCode (and any other non-Claude-Code harness) |

`IDENTITY` is persona, not a behavioral rule competing with a harness prompt —
out of scope.

Give every such directive one of three verdicts against the harness prompt text:

- **absent** — the harness prompt doesn't cover it. The directive earns its keep. Keep it.
- **duplicate** — the harness prompt now covers it. Redundant; candidate for removal.
- **conflict** — the harness prompt says otherwise. Flag it. The harness wins by
  the file's own routing rule, so the directive needs rewording or removal.

Judge against what the harness prompt actually says, not what you remember it
saying. Every non-absent verdict needs a quote.

A SHARED directive is removable only when it is **duplicate on every harness**
— duplicate on one and absent on another means keep. Per-harness sections need
only their own harness's verdict.

On Claude Code a verdict covers the model the session runs on and no other,
because the prompt differs by model. So a duplicate verdict on a directive
that routes to more than one Claude model (everything in `SHARED`,
`MAIN LOOP: DELEGATION` and `MAIN LOOP: SESSION LIFECYCLE`, and
`MODEL: CLAUDE FABLE/MYTHOS` across its two models) makes it a candidate for
removal on this model only. Say so wherever the removal is proposed: the
directive may still earn its keep on a model this run did not audit, and the
user decides whether an audit on those models comes first.

## Step 5 — Report

Every harness gets an entry, always: audited ones a table (directive →
verdict → evidence quote from the harness prompt), the rest one explicit
line — "no drift (refetched, diff clean)" or "NOT AUDITED (baseline not
refreshed this run)". A harness silently missing from the report reads as
clean, which is exactly the confusion this line exists to prevent. The same
holds inside Claude Code: name the model this run audited, since every Claude
Code verdict in the report is for that model alone. Give each other Claude
model that AGENT_BEHAVIOR.md's routing names one line, "NOT AUDITED (no
session on that model this run)"; it covers the sections that routing gives
the model, `SHARED` included.

Then propose concrete AGENT_BEHAVIOR.md edits — and **never apply them without
explicit user approval**. Finish by offering to commit the refreshed
codex/opencode snapshots (the gitignored claude-code/ snapshot stays local).

## Step 6 — State the limits (always, in the report)

- This catches **textual collision only**, not behavioral drift.
- A clean run means "no contradictions found" — it does **not** mean "these
  directives are good."
- It cannot detect a directive that quietly stopped earning its keep: one the
  model now follows by default, or that never changed behavior at all.
- Behavioral (Tier 2) discrimination needs real runs with and without the
  directive. Out of scope here. Don't imply otherwise.

## Operational notes

- Codex's "Sandbox and approvals" section is injected at runtime from config, not
  baked into the binary. Its absence from a snapshot is expected, not drift.
- OpenCode selects its prompt file by model id, in
  `packages/core/src/plugin/optimize.ts`: on OpenCode 2.5.1 no rule there
  matches Kimi, so a Kimi 3.1 Pro session receives the base `system.txt`, with
  `${OPENCODE_TOOL_GUIDANCE}` filled in from `system-prompt.ts`, as it did on
  2.4.1 (verified live by section headings, 2026-11-24; K3 on 2.1.0 likewise).
  2.4.1's rule for `kimi.txt` matched only ids containing "kimi", which
  `k3.1-pro` does not; 2.4.3 dropped that file, and 2.6.0 appends a Kimi
  paragraph to the base prompt by model family. Read the mapping first, then audit
  the file the session actually gets; if the provider or OpenCode version
  changes, re-verify with an introspection probe asking the session to copy its
  system instructions verbatim, from the first character to `# Your Model`,
  and match the answer against the snapshot files (on 2.5.1, 2026-12-22, the
  copy held 11 of `system.txt`'s 12 fixed lines word for word, while a probe
  asking only for the headings left out all three real ones). A
  first sentence alone does not identify the file: on 2.5.1 `system.txt`,
  `gpt.txt`, `gpt-6.2.txt` and `gpt-astra.txt` open identically and differ only
  in their sections (`system.txt` has only Harness, Communication and Working
  in codebases; the others add at least Intermediate Commentary, Final Answer
  and Delegation). A match that fits more than one
  snapshot is unverified; say so in the report. The session also gets
  runtime sections no snapshot holds (on 2.4.1 `# Your Model` and
  `# Code Mode`; 2.1.0 also listed `## Available tools`); on 2.1.0 their only
  sentence that bears on a directive was `worktree_remove`'s "Only set this
  when the user has confirmed forced removal." (not re-checked on 2.4.1). Run the probe through the sandboxed lane,
  `delegate-build/sandbox/kimi-review.sh "<probe>"`: a plain `opencode run`
  on 2.x executes in the background service, outside any sandbox. With Claude
  Code's Bash sandbox on, the wrapper has to start outside it:
  `delegate-build/claude-code.md`, Phase 4, says how.
- [CL4R1T4S](https://github.com/elder-plinius/CL4R1T4S) can corroborate
  model-level prompt language (claude.ai surfaces), but carries no current
  Claude Code harness prompt and is AGPL-3.0 — cross-check against it if
  useful, never vendor from it.
- Known dead ends — do not re-walk them:
  - WebFetch paraphrases its sources; it will hand you a plausible summary of a
    prompt instead of the prompt. `curl` the raw HTML/text instead.
  - `strings | grep` on the Codex binary.
  - Searching the Homebrew OpenCode bundle for prompt text.
