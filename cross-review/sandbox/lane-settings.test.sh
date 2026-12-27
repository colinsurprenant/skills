#!/usr/bin/env bash
# Run lane-settings.mjs in throwaway repos, then the three review wrappers
# against stub CLIs, then the real srt with each lane's settings. No model is
# called. The srt cases are skipped where srt is missing or cannot start, which
# includes any run inside another Seatbelt sandbox.
set -u

for need in node jq git; do
  command -v "$need" >/dev/null 2>&1 || { echo "lane-settings.test: $need not found" >&2; exit 127; }
done

dir="$(CDPATH='' cd -P -- "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# In /tmp whatever TMPDIR says: every lane's settings leave it writable.
tmp="$(mktemp -d /tmp/lane-settings-test-XXXXXX)" || exit 1
tmp="$(CDPATH='' cd -P -- "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
for v in $(compgen -e); do
  case "$v" in GIT_*) unset "$v" ;; esac
done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

fail=0
pass()  { printf '%-66s OK\n' "$1"; }
flunk() { printf '%-66s **MISMATCH** %s\n' "$1" "${2:-}"; fail=$((fail+1)); }
is()    { if [ "$2" = "$3" ]; then pass "$1"; else flunk "$1" "(got '$2', expect '$3')"; fi; }
has()   { case "$2" in *"$3"*) pass "$1" ;; *) flunk "$1" "(missing: $3)" ;; esac; }

new_repo() {
  mkdir -p "$1" && git -C "$1" init -q \
    && git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m MARKER
}
# added <cwd> [settings]: the denyWrite entries the helper adds, joined with
# commas. Sets err to its stderr.
base="$dir/kimi-srt-settings.json"
added() {
  local s="${2:-$base}"
  out="$(cd "$1" && node "$dir/lane-settings.mjs" "$s" 2>"$tmp/err")"; rc=$?
  err="$(cat "$tmp/err")"
  got="$(printf '%s' "$out" | jq -r --slurpfile b "$s" \
    '.filesystem.denyWrite - $b[0].filesystem.denyWrite | join(",")' 2>/dev/null)"
}

# refused <label> <text>: the last run failed, printed no settings, said why.
refused() {
  if [ "$rc" -ne 0 ] && [ -z "$out" ]; then has "$1" "$err" "$2"; else flunk "$1" "(rc $rc)"; fi
}

repo="$tmp/repo"; new_repo "$repo"; mkdir "$repo/sub"
git -C "$repo" worktree add -q "$tmp/linked"; mkdir "$tmp/linked/sub"
new_repo "$tmp/we[i]rd/repo"
mkdir "$tmp/plain"
new_repo "$tmp/other"; git -C "$tmp/other" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m OTHER

added "$repo";        is "repo in temp space" "$got" "$repo,$repo/.git"
is "everything else in the settings is kept" \
  "$(printf '%s' "$out" | jq -S --arg r "$repo" '.filesystem.denyWrite -= [$r, $r + "/.git"]')" "$(jq -S . "$base")"
added "$repo/sub";    is "from a subfolder" "$got" "$repo,$repo/.git"
added "$tmp/linked";  is "linked worktree: the main clone's .git too" "$got" "$tmp/linked,$repo/.git"
if [ -d "$tmp/REPO" ]; then
  added "$tmp/REPO";  is "wrong letter case in the path" "$got" "$repo,$repo/.git"
fi
added "$tmp/plain";   is "no git repo: nothing added" "$rc:$got" "0:"
has "no git repo: said on stderr" "$err" "no git repo"
added "$tmp/we[i]rd/repo";           refused "glob characters in the path: refused" "move the repo"
new_repo "$tmp/badcfg"; echo '[' >>"$tmp/badcfg/.git/config"
added "$tmp/badcfg";                 refused "git fails for another reason: refused" "bad config"
added "$repo/.git";                  refused "inside .git, no work tree: refused" "work tree"
# A newline path whose pieces all exist, so that only the check on git's answer
# can stop it.
nl="$tmp/x"$'\n'"y"; new_repo "$nl"; mkdir -p "$tmp/x" "$nl/y/.git"
added "$nl";                         refused "newline in the path: refused" "does not name"
# A path that puts git's "no repository" line inside its message about the
# config, which names the main clone in full when asked from a linked worktree.
fake="$tmp/z"$'\n'"fatal: not a git repository (or any of the parent directories): .git"$'\n'"z"
new_repo "$fake"; git -C "$fake" worktree add -q "$tmp/fakelinked"; echo '[' >>"$fake/.git/config"
added "$tmp/fakelinked";                       refused "a path that imitates git's message: refused" "bad config"
new_repo "$tmp/moved"; git -C "$tmp/moved" config core.worktree "$tmp/plain"
added "$tmp/moved";                  refused "core.worktree points elsewhere: refused" "does not name"
GIT_CEILING_DIRECTORIES="$repo" added "$repo/sub"
is "inherited GIT_CEILING_DIRECTORIES is ignored" "$got" "$repo,$repo/.git"
GIT_DIR="$tmp/moved/.git" GIT_WORK_TREE="$tmp/plain" added "$repo"
is "inherited GIT_DIR and GIT_WORK_TREE are ignored" "$got" "$repo,$repo/.git"

jq --arg p "$tmp/plain" '.filesystem.allowWrite = [$p]' "$base" >"$tmp/elsewhere.json"
added "$repo" "$tmp/elsewhere.json"; is "repo outside the writable folders: nothing added" "$rc:$got:$err" "0::"
jq --arg p "$repo/sub" '.filesystem.allowWrite = [$p]' "$base" >"$tmp/inside.json"
added "$repo" "$tmp/inside.json";    is "repo around a writable folder: nothing added" "$rc:$got" "0:"
has "repo around a writable folder: said on stderr" "$err" "no write block"
ln -s "$tmp/plain" "$repo/out"
jq --arg p "$repo/out/missing" '.filesystem.allowWrite += [$p]' "$base" >"$tmp/vialink.json"
added "$repo" "$tmp/vialink.json"
is "missing writable folder under a link out of the repo: blocked" "$got" "$repo,$repo/.git"
ln -s "$tmp/nowhere" "$repo/dangling"
jq --arg p "$repo/dangling/x" '.filesystem.allowWrite += [$p]' "$base" >"$tmp/dangling.json"
added "$repo" "$tmp/dangling.json";  refused "writable folder under a dangling link: refused" "does not exist"
echo '{' >"$tmp/broken.json"
added "$repo" "$tmp/broken.json";    refused "broken settings: refused" "JSON"

# The wrappers, with a stub srt that shows the settings and the command it was
# given and exits 7.
mkdir "$tmp/bin" "$tmp/nonode" "$tmp/t"
cat >"$tmp/bin/srt" <<'EOF'
#!/bin/sh
echo "srt ran"; echo "settings from $2"; cat "$2"; printf '%s\n' "$4"
echo "reviewer reads $(git rev-parse --show-toplevel 2>&1), $(git log --format=%s -1 2>&1)"
echo "git variables:" $(env | sed -n 's/^\(GIT_[A-Z_0-9]*\)=.*/\1/p' | sort)
exit 7
EOF
printf '#!/bin/sh\nexit 0\n' | tee "$tmp/bin/claude" >"$tmp/bin/agy"
printf '#!/bin/sh\nexit 1\n' >"$tmp/nonode/node"
chmod +x "$tmp"/bin/* "$tmp/nonode/node"
for lane in kimi gemini claude; do
  w="$dir/$lane-review.sh"
  out="$(cd "$repo" && PATH="$tmp/bin:$PATH" TMPDIR="$tmp/t" "$w" x 2>/dev/null)"; rc=$?
  has "$lane wrapper: srt gets the repo write block" "$out" "\"$repo\""
  is "$lane wrapper: srt's exit status comes through" "$rc" 7
  has "$lane wrapper: the settings come through a pipe, not a file" "$out" "settings from /dev/fd/"
  is "$lane wrapper: only the report is left behind" "$(find "$tmp/t" -type f ! -name '*-review-??????')" ""
  out="$(cd "$repo" && PATH="$tmp/nonode:$tmp/bin:$PATH" TMPDIR="$tmp/t" "$w" x 2>/dev/null)"; rc=$?
  is "$lane wrapper: no settings, no review" "$rc:$out" "70:"
  # As from a git hook of another repo.
  out="$(cd "$repo" && GIT_DIR="$tmp/other/.git" GIT_WORK_TREE="$tmp/other" GIT_INDEX_FILE="$tmp/other/.git/index" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.worktree GIT_CONFIG_VALUE_0="$tmp/other" GIT_DISCOVERY_ACROSS_FILESYSTEM=1 \
    PATH="$tmp/bin:$PATH" TMPDIR="$tmp/t" "$w" x 2>/dev/null)"
  has "$lane wrapper: the reviewer reads the repo it is started in" "$out" "reviewer reads $repo, MARKER"
  is "$lane wrapper: of git's variables only the harmless ones pass" "$(printf '%s\n' "$out" | sed -n 's/^git variables: //p')" \
    "GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_DISCOVERY_ACROSS_FILESYSTEM"
done
out="$(cd "$repo" && PATH="$tmp/bin:$PATH" TMPDIR="$tmp/t" "$dir/claude-review.sh" x 2>/dev/null)"
has "claude wrapper: Claude Code's own sandbox is off in the child" "$out" \
  "--settings '{\"sandbox\":{\"enabled\":false}}'"

# The real srt: the repo is out of reach, temp space is not, git still reads.
if ! command -v srt >/dev/null 2>&1 || ! srt --settings "$base" -c true >/dev/null 2>&1; then
  echo "(srt cases skipped: srt is missing or cannot start here)"
else
  # live <settings json>: what a sandboxed shell in the worktree managed to do.
  # Through a pipe, as in the wrappers.
  live() {
    (cd "$tmp/linked" && srt --settings <(printf '%s' "$1") -c "
      git log --format=%s -1
      touch probe && echo wrote-tree
      touch sub/probe && echo wrote-sub
      touch \"\$(git rev-parse --git-common-dir)/probe\" && echo wrote-git
      touch '$tmp/plain/probe' && echo wrote-temp" 2>/dev/null) | tr '\n' ' '
  }
  for lane in kimi gemini claude; do
    out="$(cd "$tmp/linked" && node "$dir/lane-settings.mjs" "$dir/$lane-srt-settings.json")"
    is "$lane sandbox: linked worktree is out of reach" "$(live "$out")" "MARKER wrote-temp "
  done
  # Without the block every write goes through, so the cases above prove it.
  is "control: the same writes without the block" "$(live "$(cat "$base")")" \
    "MARKER wrote-tree wrote-sub wrote-git wrote-temp "
fi

echo
if [ "$fail" -gt 0 ]; then echo "$fail case(s) failed"; exit 1; fi
echo "all cases passed"
