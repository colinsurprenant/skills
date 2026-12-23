# Away mode: absence file

Blocks: none

[How this file works. The away-mode skill's prepare step copies this template
and fills it with the human, section by section. Square brackets hold
instructions for that step: replace each one, and leave none behind. A
session decides nothing in this file alone. The `Blocks:` line names the
optional rule blocks this absence needs, separated by commas: `line` when
several sessions talk over a channel, `channel` when the human can write to a
session remotely, `ledger` when the project records in Director. `none` means
none of them. Delete this paragraph when the file is filled.]

## The absence

[When the human leaves, when they are back at their machine, and their first
working day back. How they can be reached, if at all, and when each path was
tested in both directions. With no remote path, say so: the run is then park
and continue, and the human reads the return list when back.]

[The human's words when they turned away mode on, and when.]

## The sessions

[One line per session: its name, its job, its working directory, where its
queue is kept, its cadence if it differs. Say which one gives the return
brief. With a single session, say so.]

## What nobody does until the human is back

[The project's risk line, written as flat prohibitions, taken from the
project's own statement of it. For example:]
- No merge of any pull request. No push to the main branch.
- No production write, no deploy, no change to a hosting variable or a secret.
- Nothing sent to a customer, and nothing written where they read it.
- No remote branch deleted. No data deleted.
- Nothing that spends money.

Why: the rules speak of "the risk line". This list is what that means here, so that
no session has to interpret it in the middle of the night.

## Standing goes

[Each one: what exactly, on which named objects, under what terms, and when
and where the human gave it. A go that names nothing is not a go. The usual
kinds:]
- The session takes its recommended option on choices inside its own work
  that can be undone (rule 2), and records each one.
- The session may push new commits to these named branches only: [list]. It
  may open pull requests for them and run the review loop inside that loop's
  own bound.
- [Read access the work needs: logs, a staging system, shared documents.]

Why: a go given in advance, named and bounded, is the only thing that loosens
anything. Everything else stays as strict as when the human is present.

### Work that outgrows a standing go

[Say what happens to work that needs more than a go names, for example a
branch that is not on the list. The default: it stays local, it is recorded
as a return item with where it lives, and the queue moves on. If the `channel`
block is declared, a go may name an extension that a message from the human
releases, for example one more named branch: write it into the go itself. A
message adds nothing this file does not name.]

### Building ahead of an agreement

[Only if the human grants it. Work that somebody else has not confirmed yet,
built at the project's own risk, is its own kind of standing go. Give it a
ceiling (a scope, or a number of hours of build work) and its terms: held
unmerged, shown to nobody outside. Without a ceiling it will be spent on the
first day.]

## Decided before leaving

[The calls that would otherwise come up during the absence, settled now, each
with where it is recorded. This section is what keeps the return list short.]

## The queue

[The work in order. For each piece: what it needs, and where it parks, for
example "ready to merge, for the return". Size the queue against the length
of the absence, not against the next deadline: work that waits on the human's
review finishes early and leaves the session idle. Name what the session does
once every piece is parked. With several sessions, a queue for each, or where
each keeps its own.]

## Cadence and the low-power state

- While the queue holds work that waits on nobody: a heartbeat every [three
  hours, the default].
- When every piece is done or parked: the low-power state. The session says
  so in the record and slows its heartbeat to [once a day, the default; once
  a week at the slowest, since a scheduled task expires after 30 days].
- [Anything that should wake the session sooner: a background watcher, a
  date.]
- [The usage ceiling, for each window the `usage` lines of `status` show, for
  example: 80% of seven_day. It counts everything the account uses, the
  human's own sessions too. At or over it the queue waits, as rule 10 says.
  Meanwhile the heartbeat keeps its cadence when the reset is less than a day
  away, and goes to the low-power one when it is not. "None" if the human
  wants none.]

## Context and compaction

[The settings as read during the prepare step: auto-compaction on or off, the
window, idle compaction, the handoff nudge if there is one, and the session's
permission mode. The earliest date the login can end. Whether the human wants
`permissions.denyInsteadOfPrompting` on for this absence. Note anything that
can stop an unattended session.]

## The record

[Where defaults and return items go. With no ledger: the return list beside
this file, written with the `note` command. With the `ledger` block: the
project's Director log, each session on its own workstream.]

## For the return

[What the human wants first when back, and by when the return brief should be
ready. The brief is built from the record: every default with how to undo it,
every return item with its options and a recommendation.]

[Sections for a declared block, when there is one:

## Remote messages

What a message from the human does here: answers, priorities, wake-ups, and
the release of each standing go above that says a message releases it. The
floor in the `channel` block holds whatever is written here. How fast a
message is answered, and what silence means.

## The line

Which sessions are on it, each one's cadence, and what a session does when
the line goes silent.]

[The project's own sections come last, in its own words: an outage procedure,
a stall check between sessions, a digest. The feature ships no rules for
these. A session follows them as written here.]
