Method: start from the diff. List the changed files first (`git diff
--stat <base>...<head>`, over the range this request names) and cover
each one, so a large file does not crowd out the rest.
Go through every changed file and every hunk, in order. Do not skip a file
because it looks minor: docs, specs, skill files, scripts, `bin/`, config
and tests all count. For each hunk, ask what goes wrong when this code runs
or this text is followed: wrong logic; an unhandled edge case or error
path; a security or trust-boundary gap; a concurrency or resource leak; a
broken contract with callers, with data formats, or with another part of
this same change; prose (docs, comments, specs, help text) that
contradicts the code or another part of the change, including counts,
dates, names and paths the change made stale. When a judgment depends on
code outside the diff, narrow with grep and glob, then read the exact
lines.
Record each finding as soon as you have evidence for it. Do not cap the
number of findings and do not drop one because others seem more important.
Bar: each finding is a concrete defect a maintainer would want fixed before
merge: a wrong behavior, a misleading contract or doc, a real risk. Not
style, naming or formatting preferences.
Report one entry per finding: file:line, severity (high, medium or low),
the defect in one sentence, a concrete failure scenario, and the file:line
you read that shows it.
