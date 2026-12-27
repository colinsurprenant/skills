# Link tests shared by bin/install and bin/doctor, so the two cannot disagree
# about what counts as this clone's link. Sourced, not run; expects $repo to
# hold this clone's physical root.

# A link counts only if it resolves to exactly its documented target. A link
# to some other file, even one inside this clone, is not ours: install leaves
# it alone, and doctor reports it as the drift it is.
links_to() { # links_to <link> <absolute expected target>
  local t
  [ -L "$1" ] || return 1
  t="$(readlink "$1")"
  case "$t" in /*) ;; *) t="$(dirname "$1")/$t" ;; esac
  [ "$(CDPATH='' cd -P -- "$(dirname "$t")" 2>/dev/null && pwd -P)/$(basename "$t")" = "$2" ]
}

# The links an earlier install created for files this clone no longer has, as
# <path under $HOME>:<old repo-relative target>: the names from before the
# delegate-build rename and before copilot-loop became pr-review-loop, and the
# removed iterate command. bin/install removes them; bin/doctor flags them.
stale_links=(.claude/skills/opus-build:opus-build
             .claude/agents/opus-builder.md:agents/opus-builder.md
             .claude/agents/opus-reviewer.md:agents/opus-reviewer.md
             .claude/commands/iterate.md:commands/iterate.md
             .claude/skills/copilot-loop:copilot-loop
             .agents/skills/copilot-loop:copilot-loop)

# True if <link> is a symlink naming "$repo/<old target>", the path an earlier
# install created, and nothing was kept there. The target is missing, and its
# directory can be too (commands/ held only iterate.md), so the part of the path
# that still exists is resolved physically and the missing names are put back
# after it. A link that names anything else (another clone, a `..` below a
# missing directory) is not ours, and neither is one whose file or skill folder
# a fork kept. A leftover folder with no SKILL.md does not count as kept: git
# leaves one behind when it holds untracked files.
is_stale_link() { # is_stale_link <link> <repo-relative old target>
  local t d name missing=""
  [ -L "$1" ] || return 1
  t="$(readlink "$1")"
  case "$t" in /*) ;; *) t="$(dirname "$1")/$t" ;; esac
  while ! d="$(CDPATH='' cd -P -- "$t" 2>/dev/null && pwd -P)"; do
    name="$(basename "$t")"; t="$(dirname "$t")"
    case "$name" in
      .) ;;
      ..) return 1 ;;
      *) missing="/$name$missing" ;;
    esac
  done
  [ "$d$missing" = "$repo/$2" ] && [ ! -f "$repo/$2" ] && [ ! -f "$repo/$2/SKILL.md" ]
}
