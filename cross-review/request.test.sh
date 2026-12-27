#!/usr/bin/env bash
# Run request.sh in throwaway repositories, with the shell that runs this test.
# No lane is started.
set -u

command -v git >/dev/null 2>&1 || { echo "request.test: git not found" >&2; exit 127; }

dir="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/request-test-XXXXXX")" || exit 1
tmp="$(CDPATH='' cd -P -- "$tmp" && pwd -P)"
trap 'rm -rf -- "$tmp"' EXIT
for v in $(compgen -e); do
  case "$v" in GIT_*) unset "$v" ;; esac
done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

fail=0
pass()  { printf '%-66s OK\n' "$1"; }
flunk() { printf '%-66s **MISMATCH** %s\n' "$1" "${2:-}"; fail=$((fail+1)); }
is()    { if [ "$2" = "$3" ]; then pass "$1"; else flunk "$1" "(got '$2', expect '$3')"; fi; }
has()   { case "$2" in *"$3"*) pass "$1" ;; *) flunk "$1" "(missing: $3)" ;; esac; }
lacks() { case "$2" in *"$3"*) flunk "$1" "(present: $3)" ;; *) pass "$1" ;; esac; }

# run <cwd> <args>...: the request on $out, stderr on $err, status on $rc.
run() {
  local where="$1"
  shift
  out="$(cd -- "$where" && "$BASH" "$dir/request.sh" "$@" 2>"$tmp/err")"; rc=$?
  err="$(cat "$tmp/err")"
}
refused() { # refused <label> <words on stderr> <cwd> <args>...
  local label="$1" words="$2"
  shift 2
  run "$@"
  is "$label: exit 2, nothing on stdout" "$rc:$out" "2:"
  has "$label: says why" "$err" "$words"
}
line_of() { printf '%s\n' "$out" | grep -nF -- "$1" | head -1 | cut -d: -f1; }
commit() { # commit <repo> <file> <content> <message>
  printf '%s\n' "$3" >"$1/$2" && git -C "$1" add -- "$2" \
    && git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q -m "$4"
}
sha() { git -C "$repo" rev-parse "$1"; }

# A path with spaces, everywhere.
repo="$tmp/my repo"; files="$tmp/my files"
mkdir -p "$repo/sub dir" "$files"; git -C "$repo" init -q -b main
commit "$repo" a.txt one first
commit "$repo" a.txt two second
git -C "$repo" branch second
commit "$repo" a.txt three third
first="$(sha HEAD~2)"; second="$(sha HEAD~1)"; third="$(sha HEAD)"
opening='Review-only request: report findings; do not modify files. Use read-only tools, and end with the complete report as your final message. Never run the `director` CLI or any other state-writing command.'

# The smallest request.
run "$repo" --base "$first" --purpose 'Add a thing: $HOME, `ls` and \n stay as written'
is "smallest request: exit 0" "$rc" 0
is "clean tree: nothing on stderr" "$err" ""
is "opens with the review-only framing" "$(printf '%s\n' "$out" | head -1)" "$opening"
has "names the repository" "$out" "started in ($repo)."
has "base as a full SHA" "$out" "Base: $first"
has "head defaults to HEAD, as a full SHA" "$out" "Head: $third"
has "the diff command" "$out" "git diff $first...$third"
has "the purpose, unexpanded" "$out" 'Add a thing: $HOME, `ls` and \n stay as written'
lacks "no fix review by default" "$out" "FIX REVIEW"
lacks "no claims by default" "$out" "contradicts:"
is "order: repository, range, purpose, method" \
  "$([ "$(line_of 'Repository:')" -lt "$(line_of 'Base:')" ] \
    && [ "$(line_of 'Diff:')" -lt "$(line_of 'What the change is for')" ] \
    && [ "$(line_of 'What the change is for')" -lt "$(line_of 'Method: start from the diff')" ] \
    && echo yes)" yes

# method.md, byte for byte: cut it out of the saved request and compare.
(cd -- "$repo" && "$BASH" "$dir/request.sh" --base "$first" --purpose p >"$tmp/request" 2>/dev/null)
start="$(grep -n '^Method: start from the diff' "$tmp/request" | cut -d: -f1)"
tail -n "+$start" "$tmp/request" >"$tmp/method"
is "method.md appears byte for byte" "$(cmp "$tmp/method" "$dir/method.md" 2>&1 && echo same)" same
(cd -- "$repo" && printf 'a claim\n' >"$files/c" \
  && "$BASH" "$dir/request.sh" --base "$first" --purpose p --claims-file "$files/c" >"$tmp/request" 2>/dev/null)
tail -n "+$start" "$tmp/request" | head -n "$(wc -l <"$dir/method.md")" >"$tmp/method"
is "method.md byte for byte, claims after it" "$(cmp "$tmp/method" "$dir/method.md" 2>&1 && echo same)" same

# --head, short and symbolic revisions.
run "$repo" --base "${first:0:10}" --head second --purpose p
has "--head by branch name, resolved" "$out" "Head: $second"
has "short --base, resolved" "$out" "Base: $first"

printf 'From a file.\nSecond line.\n' >"$files/the purpose.txt"
run "$repo" --base "$first" --purpose-file "$files/the purpose.txt"
has "--purpose-file, a path with spaces" "$out" "$(printf 'From a file.\nSecond line.')"
run "$repo/sub dir" --base "$first" --purpose p
has "from a subfolder: the repository root" "$out" "started in ($repo)."

# Fix review.
printf '1. (medium) a.txt:1 wrong word\n2. (low) stale count\n' >"$files/the fixes.txt"
run "$repo" --base "$second" --merge-base "$first" --purpose p --fixes-file "$files/the fixes.txt"
is "fix review: exit 0" "$rc" 0
has "fix review: says so" "$out" "FIX REVIEW"
has "fix review: lists the findings" "$out" "$(printf '1. (medium) a.txt:1 wrong word\n2. (low) stale count')"
has "fix review: a verdict on each" "$out" "fixed / still-open verdict on each"
has "fix review: fix code and its callers" "$out" "code the fix wrote or changed and in callers of what it changed"
has "fix review: the same class elsewhere" "$out" "same defect class elsewhere in the whole change"
has "fix review: names the whole change" "$out" "git diff $first...$third"
is "fix review: findings before the method" \
  "$([ "$(line_of 'Findings the range')" -lt "$(line_of 'Method: start from the diff')" ] && echo yes)" yes

# Commits added after a review that are not fixes.
run "$repo" --base "$second" --merge-base "${first:0:10}" --purpose p
is "--merge-base alone: exit 0" "$rc" 0
has "--merge-base alone: names the whole change" "$out" "git diff $first...$third"
lacks "--merge-base alone: not a fix review" "$out" "FIX REVIEW"
run "$repo" --base "$first" --purpose p
lacks "no --merge-base: no context line" "$out" "For context"
run "$repo" --base "$first" --merge-base "$first" --purpose p
lacks "--merge-base equal to --base: no context line" "$out" "For context"

# Claims.
printf 'This removes nothing.\n' >"$files/pr body.md"
run "$repo" --base "$first" --purpose p --claims-file "$files/pr body.md"
has "--claims-file: asks for contradicted claims" "$out" "every claim in the text below that the code contradicts"
is "claims come after the method" \
  "$([ "$(line_of 'This removes nothing.')" -gt "$(line_of 'Method: start from the diff')" ] && echo yes)" yes

# Refusals.
refused "no --base" "--base is required" "$repo" --purpose p
refused "no purpose" "--purpose or --purpose-file is required" "$repo" --base "$first"
refused "both purposes" "not both" "$repo" --base "$first" --purpose p --purpose-file "$files/the purpose.txt"
refused "empty purpose" "--purpose needs a value" "$repo" --base "$first" --purpose ''
refused "option without a value" "--base needs a value" "$repo" --purpose p --base
refused "unknown option" "unknown argument: --bsae" "$repo" --bsae "$first" --purpose p
refused "unknown base" "unknown revision for --base: nope" "$repo" --base nope --purpose p
refused "unknown head" "unknown revision for --head: nope" "$repo" --base "$first" --head nope --purpose p
refused "base that looks like an option" "unknown revision for --base" "$repo" --base --all --purpose p
refused "unknown merge base" "unknown revision for --merge-base: nope" \
  "$repo" --base "$second" --merge-base nope --purpose p --fixes-file "$files/the fixes.txt"
refused "--fixes-file without --merge-base" "--fixes-file needs --merge-base" \
  "$repo" --base "$second" --purpose p --fixes-file "$files/the fixes.txt"
refused "merge base inside the range" "is not an ancestor of --base" "$repo" --base "$second" --merge-base "$third" --purpose p
refused "base equals head" "empty range" "$repo" --base "$third" --purpose p
refused "base ahead of head" "not an ancestor" "$repo" --base "$third" --head "$second" --purpose p
git -C "$repo" switch -q -c side "$first"
commit "$repo" b.txt side side
side="$(sha HEAD)"
git -C "$repo" switch -q main
refused "base on another branch" "not an ancestor" "$repo" --base "$side" --purpose p
refused "merge base on another branch" "not an ancestor" \
  "$repo" --base "$second" --merge-base "$side" --purpose p --fixes-file "$files/the fixes.txt"
git -C "$repo" switch -q -c cancel "$third"
commit "$repo" a.txt four four
commit "$repo" a.txt three back
refused "commits that cancel out" "empty range" "$repo" --base "$third" --purpose p
git -C "$repo" switch -q main
refused "missing purpose file" "cannot read the file given to --purpose-file" \
  "$repo" --base "$first" --purpose-file "$files/nope"
refused "missing fixes file" "cannot read the file given to --fixes-file" \
  "$repo" --base "$first" --merge-base "$first" --purpose p --fixes-file "$files/nope"
refused "claims file is a folder" "cannot read the file given to --claims-file" \
  "$repo" --base "$first" --purpose p --claims-file "$files"
: >"$files/empty"
refused "empty fixes file" "is empty" "$repo" --base "$first" --merge-base "$first" --purpose p --fixes-file "$files/empty"
printf 'secret\n' >"$files/locked"; chmod 000 "$files/locked"
if [ -r "$files/locked" ]; then
  echo "(unreadable-file case skipped: this user reads mode 000 files)"
else
  refused "file without read permission" "cannot read" "$repo" --base "$first" --purpose p --claims-file "$files/locked"
fi
mkdir "$tmp/plain"
refused "not in a git repository" "not inside a git work tree" "$tmp/plain" --base "$first" --purpose p
refused "inside .git" "not inside a git work tree" "$repo/.git" --base "$first" --purpose p

# Uncommitted changes, and nothing written.
printf 'edit\n' >>"$repo/a.txt"
run "$repo" --base "$first" --purpose p
is "changed file: still exit 0" "$rc" 0
has "changed file: warns on stderr" "$err" "lanes read commits only"
lacks "changed file: no warning on stdout" "$out" "warning"
git -C "$repo" checkout -q -- a.txt
printf 'new\n' >"$repo/new file.txt"
run "$repo" --base "$first" --purpose p
has "untracked file: warns" "$err" "lanes read commits only"
has "untracked file: the lanes are told too" "$out" "with git show $third:<path>"
rm -- "$repo/new file.txt"
run "$repo" --base "$first" --head second --purpose p
is "head not checked out: exit 0" "$rc" 0
has "head not checked out: warns" "$err" "not checked out at --head second"
has "head not checked out: the lanes are told too" "$out" "with git show $second:<path>"
run "$repo" --base "$first" --purpose p
lacks "clean and at head: no such line" "$out" "git show"
# A stale stat cache is what a plain git status would write back to the index.
touch -t 202001010000 "$repo/a.txt"
snapshot() { find "$repo" "$files" -type f ! -path "$files/locked" -exec cksum {} + | sort; }
before="$(snapshot)"
run "$repo" --base "$first" --purpose p
is "writes nothing, the index included" "$(snapshot)" "$before"

# Reached through a symlinked skill folder, and from a hook of another repo.
ln -s "$dir" "$tmp/linked skill"
out="$(cd -- "$repo" && "$BASH" "$tmp/linked skill/request.sh" --base "$first" --purpose p 2>&1)"; rc=$?
is "through a symlink: exit 0" "$rc" 0
has "through a symlink: finds method.md" "$out" "Method: start from the diff"
git -C "$tmp/plain" init -q
out="$(cd -- "$repo" && GIT_DIR="$tmp/plain/.git" GIT_WORK_TREE="$tmp/plain" "$BASH" "$dir/request.sh" --base "$first" --purpose p 2>&1)"; rc=$?
is "inherited GIT_DIR: exit 0" "$rc" 0
has "inherited GIT_DIR is ignored" "$out" "started in ($repo)."

echo
if [ "$fail" -gt 0 ]; then echo "$fail case(s) failed"; exit 1; fi
echo "all cases passed"
