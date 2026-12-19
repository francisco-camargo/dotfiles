#!/usr/bin/env bash
# Feed sample commands to claude/hooks/commit-location.sh and check that it
# labels a commit, push, or merge with where it lands, and leaves the rest alone.
#
#   tests/commit-location-test.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
hook="$repo/claude/hooks/commit-location.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

# Keep the machine's own git config out of the test, and the variables git sets
# when a commit hook runs this.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

a="$tmp/alpha one"
wt="$a/.claude/worktrees/wt"
mkdir -p "$a/sub" "$tmp/plain"
git init -q -b main "$a"
git -C "$a" commit -q --allow-empty -m start
git -C "$a" worktree add -q -b topic "$wt" 2>/dev/null

# Commands here are written as they stand inside JSON.
call() {
  printf '{"session_id":"t","cwd":"%s","tool_name":"Bash","tool_input":{"command":"%s","description":"Say \\"hi\\" {now}","timeout":5}}' \
    "$1" "$2" | bash "$hook" 2>&1
}

check() {
  local name="$1" want="$2" got="$3"
  if [ "$got" = "$want" ]; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s\n  want %s\n  got  %s\n' "$name" "$want" "$got"
    failed=1
  fi
}

# labels NAME DIR "REPO|BRANCH|WORKTREE" COMMAND [COMMAND WITHOUT OLD LINES]
labels() {
  local r b w
  IFS='|' read -r r b w <<< "$3"
  check "$1" "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"This needs your explicit approval (user settings policy).\",\"updatedInput\":{\"command\":\"# Repo: $r\\n# Branch: $b\\n# Worktree: $w\\n${5:-$4}\",\"description\":\"Say \\\"hi\\\" {now}\",\"timeout\":5}}}" \
    "$(call "$2" "$4")"
}
ignores() { check "$1" "" "$(call "$2" "$3")"; }

labels 'a commit'            "$a"     'alpha one|main|none' 'git commit -m \"x {y}\" -- f'
labels 'a bare commit'       "$a"     'alpha one|main|none' 'git commit'
labels 'a push'              "$a"     'alpha one|main|none' 'git push -u origin main'
labels 'a merge'             "$a"     'alpha one|main|none' 'git merge --ff-only topic'
labels 'from a subfolder'    "$a/sub" 'alpha one|main|none' 'git commit -m x'
labels 'in a worktree'       "$wt"    'alpha one|topic|wt'  'git commit -m x'
labels 'a heredoc message'   "$a"     'alpha one|main|none' "git commit -F - <<'EOF'\\nOne \\\\ two\\n\\tthree\\nEOF"
labels 'wrong lines go'      "$wt"    'alpha one|topic|wt' \
  '# Repo: other\n# Branch: main\n# Worktree: none\ngit commit -m x' 'git commit -m x'

if command -v cygpath >/dev/null 2>&1; then
  labels 'a Windows folder'  "$(cygpath -w "$a" | awk '{ gsub(/\\/, "\\\\"); print }')" \
    'alpha one|main|none' 'git commit -m x'
fi

# Windows cannot store a branch by this name, so only HEAD names it.
git -C "$a" symbolic-ref HEAD 'refs/heads/say"hi'
labels 'a quote in a branch' "$a"     'alpha one|say\"hi|none' 'git commit -m x'
git -C "$a" checkout -q --detach topic
labels 'a detached HEAD'     "$a"     "alpha one|detached at $(git -C "$a" rev-parse --short HEAD)|none" 'git commit -m x'

ignores 'another command'    "$a" 'ls -la'
ignores 'git merge-base'     "$a" 'git merge-base main topic'
ignores 'git status'         "$a" 'git status'
ignores 'a mention in text'  "$a" 'grep -rn \"git commit\" docs'
ignores 'a folder change'    "$a" 'cd sub && git commit -m x'
ignores 'no repo'            "$tmp/plain" 'git commit -m x'

exit "$failed"
