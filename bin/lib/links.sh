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
# <path under ~/.claude>:<old repo-relative target>: the names from before the
# delegate-build rename, and the removed iterate command. bin/install removes
# them; bin/doctor flags them.
stale_links=(skills/opus-build:opus-build
             agents/opus-builder.md:agents/opus-builder.md
             agents/opus-reviewer.md:agents/opus-reviewer.md
             commands/iterate.md:commands/iterate.md)

# True if <link> is a symlink naming exactly "$repo/<old target>", the path an
# earlier install created, and no file is there any more. The target's own
# directory can be gone too (commands/ held only iterate.md), so what is
# resolved, physically, is the clone root left once the old target is taken off
# the end. A link that names anything else (another clone, a file a fork kept)
# is not ours. A leftover directory at the old target does not count as kept:
# git leaves one behind when it holds untracked files.
is_stale_link() { # is_stale_link <link> <repo-relative old target>
  local t d
  [ -L "$1" ] || return 1
  t="$(readlink "$1")"
  case "$t" in
    /*) ;;
    *) d="$(CDPATH='' cd -P -- "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 1
       t="$d/$t" ;;
  esac
  case "$t" in */"$2") ;; *) return 1 ;; esac
  d="$(CDPATH='' cd -P -- "${t%/"$2"}" 2>/dev/null && pwd -P)" || return 1
  [ "$d" = "$repo" ] && [ ! -f "$repo/$2" ]
}
