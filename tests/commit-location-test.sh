#!/usr/bin/env bash
# Feed sample commits to claude/hooks/commit-location.sh and check that it
# refuses each one whose description does not say where the commit lands.
#
#   tests/commit-location-test.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
hook="$repo/claude/hooks/commit-location.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

# Keep the machine's own git config, hooks, and templates out of the test, and
# the variables git sets when a commit hook runs this.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

for r in alpha 'beta two'; do
  git init -q -b main "$tmp/$r"
  git -C "$tmp/$r" commit -q --allow-empty -m start
done
mkdir "$tmp/alpha/sub" "$tmp/plain"
git -C "$tmp/alpha" worktree add -q -b topic "$tmp/alpha/.claude/worktrees/wt" 2>/dev/null
git -C "$tmp/beta two" checkout -q --detach

a="$tmp/alpha"
b="$tmp/beta two"
wt="$a/.claude/worktrees/wt"

at() { printf '# Repo: %s\n# Branch: %s\n# Worktree: %s' "$1" "$2" "$3"; }
at_a="$(at alpha main 'main checkout')"
at_wt="$(at alpha topic wt)"
at_b="$(at 'beta two' "detached at $(git -C "$b" rev-parse --short HEAD)" 'main checkout')"

json() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

# The last argument is the location lines to put on top, or empty for none.
out=""
expect() {
  local want="$1" name="$2" dir="$3" cmd="${5:+$5$'\n'}$4" got=allow
  out="$(printf '{"session_id":"t","cwd":"%s","tool_name":"Bash","tool_input":{"command":"%s","description":"%s"}}' \
    "$(json "$dir")" "$(json "$cmd")" "Do it" | bash "$hook")"
  case "$out" in *'"deny"'*) got=deny ;; esac
  if [ "$got" = "$want" ]; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s: want %s, got %s\n      %s\n' "$name" "$want" "$got" "$out"
    failed=1
  fi
}

expect allow 'main checkout, named'             "$a"  'git commit -m x' "$at_a"
expect allow 'worktree, named'                  "$wt" 'git commit -m x' "$at_wt"
expect allow 'detached head, named'             "$b"  'git commit -m x' "$at_b"
expect allow 'a subfolder is still the repo'    "$a/sub" 'git commit -m x' "$at_a"
expect allow 'push, named'                      "$a"  'git push' "$at_a"

expect deny  'no location'                      "$a"  'git commit -m x' ''
case "$out" in
  *'# Repo: alpha\n# Branch: main\n# Worktree: main checkout'*) echo 'ok      ...and the refusal gives the right one' ;;
  *) printf 'FAIL    ...and the refusal gives the right one: %s\n' "$out"; failed=1 ;;
esac
expect deny  'push with no location'            "$a"  'git push' ''
expect deny  'wrong repo'                       "$a"  'git commit -m x' "$(at beta main 'main checkout')"
expect deny  'wrong branch'                     "$a"  'git commit -m x' "$(at alpha topic 'main checkout')"
expect deny  'main checkout named in a worktree' "$wt" 'git commit -m x' "$(at alpha topic 'main checkout')"
expect deny  'location all on one line'         "$a"  'git commit -m x' '# Repo: alpha Branch: main Worktree: main checkout'
expect deny  'location only in the message'     "$a"  "git commit -m '$at_a'" ''
expect deny  'location below the commit'        "$a"  "git commit -m x"$'\n'"$at_a" ''
expect deny  'lines out of order'               "$a"  'git commit -m x' $'# Branch: main\n# Repo: alpha\n# Worktree: main checkout'

expect allow 'cd, then commit, named'           "$a"  'cd "../beta two" && git commit -m x' "$at_b"
expect deny  'cd, then commit, old location'    "$a"  'cd "../beta two" && git commit -m x' "$at_a"
expect allow 'cd on an earlier line'            "$tmp" $'cd alpha\ngit commit -m x' "$at_a"
expect allow 'two cds'                          "$tmp" 'cd alpha; cd .claude/worktrees/wt; git commit -m x' "$at_wt"
expect allow 'git -C'                           "$tmp" "git -C '$b' commit -m x" "$at_b"
expect deny  'git -C, old location'             "$a"  "git -C '$b' commit -m x" "$at_a"
expect allow 'a cd in a closed subshell'        "$a"  '(cd "../beta two"; ls); git commit -m x' "$at_a"
expect allow 'a cd in the same subshell'        "$a"  '(cd "../beta two"; git commit -m x)' "$at_b"
expect allow 'commit, then push'                "$a"  'git commit -m x && git push' "$at_a"
expect allow 'a commit heredoc'                 "$a"  $'git commit -F - <<\'EOF\'\nUse cd\n\ncd somewhere; then look.\nEOF' "$at_a"

expect deny  'cd to a variable'                 "$a"  'cd "$there" && git commit -m x' "$at_a"
expect deny  'cd to a folder not there yet'     "$a"  'cd nowhere && git commit -m x' "$at_a"
expect deny  'a branch switch first'            "$a"  'git switch -c new && git commit -m x' "$at_a"
expect allow 'a file checkout first'            "$a"  'git checkout -- f && git commit -m x' "$at_a"
expect deny  'two commits in two places'        "$a"  'git commit -m x && cd "../beta two" && git commit -m y' "$at_a"
expect deny  'commit inside bash -c'            "$a"  "bash -c 'git commit -m x'" "$at_a"
expect deny  'GIT_DIR set'                      "$a"  'GIT_DIR=../x/.git git commit -m x' "$at_a"

expect allow 'git status'                       "$a"  'git status' ''
expect allow 'git log about commits'            "$a"  'git log --grep commit' ''
expect allow 'a search for the words'           "$a"  "grep -rn 'git commit' docs" ''
expect allow 'a folder with no repo'            "$tmp/plain" 'git commit -m x' ''

exit "$failed"
