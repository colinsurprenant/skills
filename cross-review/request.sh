#!/usr/bin/env bash
# Composes one review request for the cross-review lanes, on stdout. Run it in
# the repository under review. It writes nothing, and every lane gets the same
# output (SKILL.md, step 4).
#
# Usage: request.sh --base <rev> [--head <rev>]
#                   (--purpose <text> | --purpose-file <file>)
#                   [--merge-base <rev>] [--fixes-file <file>]
#                   [--claims-file <file>]
#   --base         where the range starts, an ancestor of --head
#   --head         where it ends (default: HEAD)
#   --purpose      what the change is for
#   --merge-base   the base of the whole change, when the range is only its
#                  latest part; an ancestor of --base
#   --fixes-file   makes it a fix review: the findings the range is meant to
#                  fix; needs --merge-base
#   --claims-file  a draft PR description or the like, to check against the code
#
# Exit 0 with the request on stdout, or exit 2 with the reason on stderr and
# nothing on stdout.
set -uo pipefail

die() { printf 'request.sh: %s\n' "$1" >&2; exit 2; }

# The lanes review the checkout they are started in, so the range is resolved
# there too, whatever GIT_DIR or the like a caller set (see
# sandbox/kimi-review.sh).
for v in ${!GIT_@}; do
  case "$v" in
    GIT_CONFIG_GLOBAL|GIT_CONFIG_SYSTEM|GIT_CONFIG_NOSYSTEM|GIT_EXEC_PATH|GIT_DISCOVERY_ACROSS_FILESYSTEM) ;;
    *) unset "$v" ;;
  esac
done

base="" head="HEAD" merge_base="" purpose="" purpose_file="" fixes_file="" claims_file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base|--head|--merge-base|--purpose|--purpose-file|--fixes-file|--claims-file) ;;
    *) die "unknown argument: $1 (the usage is at the top of this script)" ;;
  esac
  [ -n "${2-}" ] || die "$1 needs a value"
  case "$1" in
    --base)         base="$2" ;;
    --head)         head="$2" ;;
    --merge-base)   merge_base="$2" ;;
    --purpose)      purpose="$2" ;;
    --purpose-file) purpose_file="$2" ;;
    --fixes-file)   fixes_file="$2" ;;
    --claims-file)  claims_file="$2" ;;
  esac
  shift 2
done

[ -n "$base" ] || die "--base is required"
[ -n "$purpose$purpose_file" ] || die "--purpose or --purpose-file is required"
[ -z "$purpose" ] || [ -z "$purpose_file" ] || die "give --purpose or --purpose-file, not both"
[ -z "$fixes_file" ] || [ -n "$merge_base" ] || die "--fixes-file needs --merge-base, the base of the whole change"

# Physical path: the skill folder is usually reached through a symlink.
dir="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
method="$dir/method.md"
[ -r "$method" ] || die "method block not found at $method"

top="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git work tree: $PWD"

resolve() { # resolve <option> <rev>: prints the full SHA
  git rev-parse --verify --quiet --end-of-options "$2^{commit}" || die "unknown revision for $1: $2"
}
base_sha="$(resolve --base "$base")" || exit 2
head_sha="$(resolve --head "$head")" || exit 2
git merge-base --is-ancestor "$base_sha" "$head_sha" \
  || die "--base $base is not an ancestor of --head $head"
# By tree, so commits that cancel out count as empty too.
[ "$(git rev-parse "$base_sha^{tree}")" != "$(git rev-parse "$head_sha^{tree}")" ] \
  || die "empty range: $base and $head hold the same files"
merge_base_sha=""
if [ -n "$merge_base" ]; then
  merge_base_sha="$(resolve --merge-base "$merge_base")" || exit 2
  git merge-base --is-ancestor "$merge_base_sha" "$base_sha" \
    || die "--merge-base $merge_base is not an ancestor of --base $base"
fi

# Every file is read before anything is printed, so a refusal leaves stdout empty.
read_file() { # read_file <option> <file>: prints its text
  local text
  [ -r "$2" ] && [ ! -d "$2" ] && text="$(cat -- "$2")" || die "cannot read the file given to $1: $2"
  [ -n "$text" ] || die "the file given to $1 is empty: $2"
  printf '%s' "$text"
}
fixes="" claims=""
if [ -n "$purpose_file" ]; then purpose="$(read_file --purpose-file "$purpose_file")" || exit 2; fi
if [ -n "$fixes_file" ]; then fixes="$(read_file --fixes-file "$fixes_file")" || exit 2; fi
if [ -n "$claims_file" ]; then claims="$(read_file --claims-file "$claims_file")" || exit 2; fi

# Lanes read the files around the diff from the checkout, so when that is not
# the head as committed, the user and the lanes are both told.
# --no-optional-locks: a plain status may rewrite the index.
differs=0
if [ -n "$(git --no-optional-locks status --porcelain --untracked-files=normal)" ]; then
  printf 'request.sh: warning: uncommitted changes in %s; lanes read commits only\n' "$top" >&2
  differs=1
fi
if [ "$(git rev-parse HEAD)" != "$head_sha" ]; then
  printf 'request.sh: warning: %s is not checked out at --head %s; lanes read files from the checkout\n' "$top" "$head" >&2
  differs=1
fi

printf '%s\n' \
  'Review-only request: report findings; do not modify files. Use read-only tools, and end with the complete report as your final message. Never run the `director` CLI or any other state-writing command.' \
  '' \
  "Repository: the git checkout you are started in ($top)." \
  "Base: $base_sha" \
  "Head: $head_sha" \
  "Diff: git diff $base_sha...$head_sha"
if [ "$differs" = 1 ]; then
  printf '%s\n' "The files on disk differ from the head. Read files as committed, with git show $head_sha:<path>, and do not report uncommitted changes."
fi
if [ -n "$merge_base_sha" ] && [ "$merge_base_sha" != "$base_sha" ]; then
  printf '%s\n' "The range is the latest part of a larger change, reviewed up to the base. For context, the whole change is: git diff $merge_base_sha...$head_sha"
fi
printf '%s\n' \
  '' \
  'What the change is for:' \
  "$purpose" \
  ''
if [ -n "$fixes_file" ]; then
  printf '%s\n' 'This is a FIX REVIEW: the base above is the last reviewed head, and the range holds fixes.' \
    '' \
    'Findings the range is meant to fix:' \
    "$fixes" \
    '' \
    'Give a fixed / still-open verdict on each. Then report defects in the code the fix wrote or changed and in callers of what it changed, and the same defect class elsewhere in the whole change.' \
    ''
fi
cat -- "$method"
if [ -n "$claims_file" ]; then
  printf '%s\n' \
    '' \
    'Also report every claim in the text below that the code contradicts:' \
    '' \
    "$claims"
fi
