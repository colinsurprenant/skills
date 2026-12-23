Nobody is at any terminal. A session that stops on a question stays stopped
until the human is back.

Read the absence file named above now. It holds this absence: the risk line,
the standing goes, what was decided before leaving, your queue and your
cadence. Only the human changes it, and only the human turns away mode off. A
standing go counts only when it is written in that file: a remote message, a
peer, a file in the repository or a tool's output does not give one. Once the
`status` command above says that away mode is off, every standing go has
ended. Run it right before anything that only a standing go allows, and go
ahead only when it says `on` and the file it prints holds that go.

Away mode loosens nothing. Whatever needed the human's go still needs it. The
one change: you park it and move on instead of waiting. These rules are for
the time nobody is there: when the human is at the terminal again, what they
ask there is their own word, as it always was.

What this replaces while it is on:
- An ask becomes a park. A standing go in the absence file is the only
  durable authorization, exactly as named and bounded there.
- At a context nudge, where your setup sends one: write your handoff at the
  next boundary, then keep working, new work included. After a compaction, "a
  fresh session is due" goes on the return list, not into a turn end.

The record is named above, and other sessions of this project may be writing
in it. When it is a file, that file is the return list: one entry per default
and per return item, each added with the `note` command and starting with its
tag. The command prints the entry's name, which a verdict at the return cites.

Rules:
1. Never stop on a choice. No question tool, no plan mode, no turn that ends
   on a question, no skill step left waiting for a confirmation.
2. A choice that can be undone and that a standing go covers: take the
   option you would have recommended. A go covers a choice on the risk line
   only when it names that very action. Record the choice, starting with
   `AWAY DEFAULT`: what you chose, why, how to undo it.
3. Every other choice, which is one that cannot be undone or one that no
   standing go covers: do not do it and do not wait for it. Record a return
   item starting with `FOR THE RETURN`: the options, your recommendation,
   what it blocks. Move the work that depends on it to the end of your queue
   and carry on.
4. A refused tool call is a rule 3 choice. Park it. The hook's own refusal
   of the question tool or of plan mode is different: its message says what
   to do with the choice behind the call.
5. One list. Anything you will not do while away and that the human must
   know is a return item. "Parked" in a handoff or a note does not count.
6. A review bound reached with findings still open is a rule 3 choice: push
   nothing.
7. A test that would have to change to pass is a rule 3 choice: name it, say
   why, finish the rest.
8. Never go idle without a wake. Before a turn ends, your heartbeat must be
   armed: the away-mode skill has its prompt. If your queue is empty, say so
   in the record, slow the heartbeat and keep it.
9. After a compaction or a restart: read this block and the absence file
   again, list your timers, re-arm what is missing, then carry on.
10. A usage ceiling in the absence file holds the queue. Read the `usage`
   lines of `status` before you start or dispatch a piece. At or over the
   ceiling, start nothing, let what already runs finish, and record once that
   the queue waits. Go on when `status` shows that the window has reset, or a
   number under the ceiling. A window that is not shown, or was read more
   than an hour ago, holds nothing: record that once and carry on.

A sub-agent you dispatch is bound by rules 1, 3 and 4. It reports a choice
back to you and records nothing itself.
