#!/usr/bin/env bash
# Feed sample commits to claude/hooks/commit-location.sh and check that it
# refuses each one that does not say where it lands, and asks about the rest.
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
  git -C "$tmp/$r" commit -q --allow-empty -m next
done
mkdir "$tmp/alpha/sub" "$tmp/plain"
git -C "$tmp/alpha" worktree add -q -b topic "$tmp/alpha/.claude/worktrees/wt" 2>/dev/null
git -C "$tmp/beta two" checkout -q --detach
git init -q --bare -b main "$tmp/bare.git"

a="$tmp/alpha"
b="$tmp/beta two"
wt="$a/.claude/worktrees/wt"

at() { printf '# Repo: %s\n# Branch: %s\n# Worktree: %s' "$1" "$2" "$3"; }
at_a="$(at alpha main none)"
at_wt="$(at alpha topic wt)"
at_b="$(at 'beta two' "detached at $(git -C "$b" rev-parse --short HEAD)" none)"

json() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# The last argument is the location lines to put on top, or empty for none.
out=""
tool=Bash
expect() {
  local want="$1" name="$2" dir="$3" cmd="${5:+$5$'\n'}$4" got=allow
  out="$(printf '{"session_id":"t","cwd":"%s","tool_name":"%s","tool_input":{"command":"%s","description":"%s"}}' \
    "$(json "$dir")" "$tool" "$(json "$cmd")" "Do it" | bash "$hook")"
  case "$out" in
    *'"deny"'*) got=deny ;;
    *'"ask"'*)  got=ask ;;
  esac
  if [ "$got" = "$want" ]; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s: want %s, got %s\n      %s\n' "$name" "$want" "$got" "$out"
    failed=1
  fi
}

# The location is right.
expect ask   'main checkout, named'             "$a"  'git commit -m x' "$at_a"
expect ask   'worktree, named'                  "$wt" 'git commit -m x' "$at_wt"
expect ask   'detached head, named'             "$b"  'git commit -m x' "$at_b"
expect ask   'a subfolder is still the repo'    "$a/sub" 'git commit -m x' "$at_a"
expect ask   'push, named'                      "$a"  'git push' "$at_a"

# The location is missing or wrong.
expect deny  'no location'                      "$a"  'git commit -m x' ''
case "$out" in
  *'# Repo: alpha\n# Branch: main\n# Worktree: none'*) echo 'ok      ...and the refusal gives the right one' ;;
  *) printf 'FAIL    ...and the refusal gives the right one: %s\n' "$out"; failed=1 ;;
esac
expect deny  'push with no location'            "$a"  'git push' ''
expect deny  'wrong repo'                       "$a"  'git commit -m x' "$(at beta main none)"
expect deny  'wrong branch'                     "$a"  'git commit -m x' "$(at alpha topic none)"
expect deny  'no worktree named, but in one'    "$wt" 'git commit -m x' "$(at alpha topic none)"
expect deny  'location all on one line'         "$a"  'git commit -m x' '# Repo: alpha Branch: main Worktree: none'
expect deny  'location only in the message'     "$a"  "git commit -m '$at_a'" ''
expect deny  'location below the commit'        "$a"  "git commit -m x"$'\n'"$at_a" ''
expect deny  'lines out of order'               "$a"  'git commit -m x' $'# Branch: main\n# Repo: alpha\n# Worktree: none'

# The command changes folder first.
expect ask   'cd, then commit, named'           "$a"  'cd "../beta two" && git commit -m x' "$at_b"
expect deny  'cd, then commit, old location'    "$a"  'cd "../beta two" && git commit -m x' "$at_a"
expect ask   'cd on an earlier line'            "$tmp" $'cd alpha\ngit commit -m x' "$at_a"
expect ask   'two cds'                          "$tmp" 'cd alpha; cd .claude/worktrees/wt; git commit -m x' "$at_wt"
expect ask   'git -C'                           "$tmp" "git -C '$b' commit -m x" "$at_b"
expect deny  'git -C, old location'             "$a"  "git -C '$b' commit -m x" "$at_a"
expect ask   'a cd in a closed subshell'        "$a"  '(cd "../beta two"; ls); git commit -m x' "$at_a"
expect ask   'a cd in the same subshell'        "$a"  '(cd "../beta two"; git commit -m x)' "$at_b"
expect ask   'a cd in a closed substitution'    "$a"  'x="$(cd "../beta two"; ls)" && git commit -m x' "$at_a"
expect ask   'commit, then push'                "$a"  'git commit -m x && git push' "$at_a"

# The gate cannot tell where the commit lands.
expect deny  'cd to a variable'                 "$a"  'cd "$there" && git commit -m x' "$at_a"
expect deny  'cd to a substitution'             "$a"  'cd "$(pwd)" && git commit -m x' "$at_a"
expect deny  'git -C with a substitution'       "$a"  'git -C "$(pwd)" commit -m x' "$at_a"
expect deny  'cd to a folder not there yet'     "$a"  'cd nowhere && git commit -m x' "$at_a"
expect deny  'a branch switch first'            "$a"  'git switch -c new && git commit -m x' "$at_a"
expect ask   'a file checkout first'            "$a"  'git checkout -- f && git commit -m x' "$at_a"
expect deny  'two commits in two places'        "$a"  'git commit -m x && cd "../beta two" && git commit -m y' "$at_a"
expect deny  'commit inside bash -c'            "$a"  "bash -c 'git commit -m x'" "$at_a"
expect deny  'commit in a script fed to bash'   "$a"  $'bash <<EOF\ngit commit -m x\nEOF' ''
expect deny  'commit through xargs'             "$a"  'echo x | xargs git commit -m' "$at_a"
expect deny  'GIT_DIR set'                      "$a"  'GIT_DIR=../x/.git git commit -m x' "$at_a"

# A commit written another way still needs its location.
expect deny  'over two lines'                   "$a"  $'git \\\ncommit -m x' ''
expect deny  'after a tab'                      "$a"  $'git\tcommit -m x' ''
expect deny  'an option with a space in it'     "$a"  'git -c user.name="A B" commit -m x' ''
expect deny  'quoted git'                       "$a"  '"git" commit -m x' ''
expect deny  'a quoted verb'                    "$a"  'git "push"' ''
expect deny  'a verb in single quotes'          "$a"  "git 'commit' -m x" ''
expect deny  'a quoted verb after git -C'       "$a"  'git -C "../beta two" "push"' "$at_a"
expect deny  'a path to git'                    "$a"  '/usr/bin/git commit -m x' ''
expect deny  'under timeout'                    "$a"  'timeout 60 git commit -m x' ''
expect deny  'under a path to env'              "$a"  '/usr/bin/env git push' ''
expect deny  'under a path to timeout'          "$a"  '/usr/bin/timeout -k 5 60 git push' ''
expect deny  'under nohup'                      "$a"  'nohup git commit -m x &' ''
expect deny  'in an if'                         "$a"  'if true; then git commit -m x; fi' ''
expect deny  'in a substitution'                "$a"  'out=$(git commit -m x)' ''
expect deny  'in a quoted substitution'         "$a"  'out="$(git commit -m x 2>&1)"' ''
expect deny  'in backticks'                     "$a"  'out=`git commit -m x`' ''
expect deny  'after a heredoc'                  "$a"  $'cat > f <<EOF\nit\'s\nEOF\ngit commit -m x' ''
expect deny  'after a heredoc, end word with a dash' "$a" $'cat > f <<\'END-MSG\'\nhi\nEND-MSG\ngit push' ''
expect deny  'after a heredoc, end word with a dot' "$a" $'cat > f <<EOF.txt\nhi\nEOF.txt\ngit push' ''
expect deny  'after a heredoc that never ends'  "$a"  $'cat > f <<EOF\nhi\ngit push' ''
expect deny  'after a tab before the end word'  "$a"  $'cat > f <<EOF\n\tEOF\nEOF\ngit push' ''
expect deny  'after an arithmetic shift'        "$a"  $'x=$((1<<n))\ngit push' ''
expect deny  'in a heredoc substitution'        "$a"  $'cat <<EOF\n$(git push)\nEOF' ''
expect deny  'in the first of two heredocs'     "$a"  $'cat <<A - <<\'B\'\n$(git push)\nA\nx\nB' ''
expect deny  'after an apostrophe in a comment' "$a"  $'# don\'t\ngit commit -m x' ''

expect deny  'under sudo with a user'           "$a"  'sudo -u me git push' ''
expect deny  'under nice with a number'         "$a"  'nice -n 5 git push' ''
expect deny  'under env with options'           "$a"  'env -i -u X Y=1 git push' ''
expect deny  'under timeout with options'       "$a"  'timeout -k 5 -s KILL 60 git push' ''
expect deny  'under env in another folder'      "$a"  'env -C "../beta two" git push' "$at_a"
expect deny  'after a redirect'                 "$a"  '>log 2>&1 git push' ''
expect ask   'after a cd that hides errors'     "$a"  'cd sub 2>/dev/null && git push' "$at_a"
expect deny  'in a case with no space'          "$a"  'case x in x)git push;; esac' ''
expect deny  'through find'                     "$a"  'find . -exec git push \;' ''
expect deny  'GIT_DIR exported first'           "$a"  'export GIT_DIR=../x/.git; git commit -m x' "$at_a"
expect deny  'GIT_WORK_TREE exported by name'   "$a"  'GIT_WORK_TREE=../x && export A=1 GIT_WORK_TREE && git commit -m x' "$at_a"
expect ask   'another git variable exported'    "$a"  'export GIT_PAGER=cat; git commit -m x' "$at_a"
expect deny  'git-dir set after a space'        "$a"  'git --git-dir ../x/.git push' "$at_a"
expect deny  'push from a bare repo'            "$tmp/bare.git" 'git push' ''
expect ask   'push from a bare repo, named'     "$tmp/bare.git" 'git push' "$(at bare.git main none)"

# Other commands that put commits on a branch, here or on GitHub.
expect ask   'merge, named'                     "$a"  'git merge --ff-only topic' "$at_a"
expect ask   'merge, then clean up'             "$a"  'git merge --ff-only topic && git worktree remove x && git branch -d topic' "$at_a"
expect deny  'merge with no location'           "$a"  'git merge --ff-only topic' ''
expect deny  'revert with no location'          "$a"  'git revert HEAD' ''
expect deny  'cherry-pick with no location'     "$a"  'git cherry-pick abc' ''
expect allow 'merge --abort'                    "$a"  'git merge --abort' ''
expect deny  'a message that says --abort'      "$a"  'git commit -m "Use --abort here"' ''
expect allow 'git merge-base'                  "$a"  'git merge-base main topic' ''
expect deny  'gh pr create with no location'    "$a"  'gh pr create --fill' ''
expect ask   'gh pr merge, named'               "$a"  'gh pr merge 12 --squash' "$at_a"
expect ask   'gh pr merge in a named repo'      "$a"  'gh pr merge 12 --repo me/other' ''
expect ask   'gh with the repo first'           "$a"  'gh -R me/other pr merge 3' ''
expect ask   'gh pr with the repo first'        "$a"  'gh pr --repo me/other merge 3' ''
expect deny  'quoted gh'                        "$a"  '"gh" pr create --fill' ''
expect deny  'gh with a quoted command'         "$a"  'gh "pr" "create" --fill' ''
expect allow 'gh pr view'                       "$a"  'gh pr view 12' ''

# Commands that rewrite or drop commits.
expect ask   'rebase, named'                    "$wt" 'git rebase main' "$at_wt"
expect deny  'rebase with no location'          "$wt" 'git rebase main' ''
expect deny  'rebase --skip'                    "$a"  'git rebase --skip' ''
expect allow 'rebase --abort'                   "$a"  'git rebase --abort 2>&1' ''
expect allow 'rebase --continue'                "$a"  'git rebase --continue' ''
expect deny  'rebase inside bash -c'            "$a"  "bash -c 'git rebase main'" "$at_a"
expect deny  'am with no location'              "$a"  'git am x.patch' ''
expect deny  'pull with no location'            "$a"  'git pull' ''
expect deny  'pull --rebase'                    "$a"  'git pull --rebase origin main' ''
expect allow 'pull --ff-only'                   "$a"  'git pull --ff-only' ''
expect ask   'reset --hard, named'              "$a"  'git reset --hard' "$at_a"
expect deny  'reset --hard with no location'    "$a"  'git reset --hard origin/main' ''
expect deny  'reset --hard, old location'       "$a"  "git -C '$b' reset --hard" "$at_a"
expect deny  'reset --hard inside bash -c'      "$a"  "bash -c 'git reset --hard'" "$at_a"
expect deny  'reset to another commit'          "$a"  'git reset HEAD~1 > /dev/null' ''
expect deny  'reset to a quoted commit'         "$a"  "git reset -q 'HEAD~1'" ''
expect deny  'reset to a branch elsewhere'      "$tmp" 'git -C alpha reset topic~1' ''
expect deny  'reset to a commit, then --'       "$a"  'git reset HEAD~1 --' ''
expect deny  'reset to a commit, then -- and a redirect' "$a" 'git reset HEAD~1 -- 2>&1' ''
expect deny  'reset to a substitution'          "$a"  'git reset $(git merge-base main topic)' ''
expect deny  'reset to backticks'               "$a"  'git reset `git merge-base main topic`' ''
expect deny  'reset to a variable'              "$a"  'git reset "$old"' ''
expect allow 'reset alone'                      "$a"  'git reset' ''
expect allow 'reset of a file'                  "$a"  'git reset notes.md 2>&1' ''
expect allow 'reset of a file after --'         "$a"  'git reset -q HEAD -- notes.md' ''
expect allow 'reset of a file from a commit'    "$a"  'git reset HEAD~1 notes.md' ''
expect deny  'branch -D with no location'       "$a"  'git branch -D topic' ''
expect deny  'branch with a quoted -D'          "$a"  'git branch "-D" topic' ''
expect deny  'branch -f with no location'       "$a"  'git branch -f topic HEAD~1' ''
expect deny  'branch --delete --force'          "$a"  'git branch --delete --force topic' ''
expect allow 'branch -d'                        "$a"  'git branch -d topic' ''
expect allow 'branch, listed'                   "$a"  'git branch -avv --format="%(refname)"' ''
expect allow 'branch inside bash -c'            "$a"  "bash -c 'git branch -a'" ''

# Text that only mentions a commit is not one.
expect allow 'a commit written to a file'       "$a"  "printf 'git commit -F - <<EOF' >> big; head -c 9 big | tr a b" ''
heredoc=$'git commit -q -m "$(cat <<\'EOF\'\nFix "it"; it\'s done\n\ncd elsewhere\ngit push now works, and git switch too.\nEOF\n)" -- f 2>&1 | tail -n 1'
expect ask   'a message by heredoc'             "$a"  "$heredoc" "$at_a"
expect ask   'a message in quotes'              "$a"  "git commit -m 'a; git switch b' && git push" "$at_a"
expect ask   'a message over several lines'     "$a"  $'git commit -m "Fix\n\ncd elsewhere\ngit push" -- f' "$at_a"
expect allow 'a file written by heredoc'        "$a"  $'cat > a.md <<EOF\nRun:\ngit commit -m x\nEOF' ''
expect allow 'a substitution in a quoted heredoc' "$a" $'cat > a.md <<\'E-F\'\n$(git push)\nE-F' ''
expect allow 'text after a heredoc substitution' "$a" $'cat > a.md <<EOF\n$(date) git push\nEOF' ''
expect allow 'text after a quoted substitution' "$a"  'echo "$(date) git push"' ''
expect allow 'a commit in a comment'            "$a"  $'ls # then\n# git commit -m x' ''
expect allow 'a file named commit-...'          "$a"  'git add -- claude/hooks/commit-location.sh src/push/a.sh' ''
expect ask   'a message of one quoted verb'     "$a"  'git commit -m "push"' "$at_a"
expect allow 'a quoted search for a verb'       "$a"  'git log --grep "push"' ''
expect allow 'an export of GIT_DIR alone'       "$a"  'export GIT_DIR=../x/.git; git status' ''
expect allow 'git status'                      "$a"  'git status' ''
expect allow 'git log about commits'            "$a"  'git log --grep commit' ''
expect allow 'git stash push'                   "$a"  'git stash push -u -m x' ''
expect allow 'git commit-tree'                  "$a"  'git commit-tree abc' ''
expect allow 'a search for the words'           "$a"  "grep -rn 'git commit' docs" ''
expect allow 'a search with ; in quotes'        "$a"  "grep -rn 'x; git commit' docs" ''
expect allow 'a folder with no repo'            "$tmp/plain" 'git commit -m x' ''

tool=PowerShell
expect ask   'PowerShell, named'                "$a"  'git commit -m x' "$at_a"
expect deny  'PowerShell, a quoted path to git' "$a"  '& "C:\Program Files\Git\bin\git.exe" commit -m x' ''
expect deny  'PowerShell, a quoted verb'        "$a"  'git "push"' ''
expect deny  'PowerShell, GIT_DIR set'          "$a"  '$env:GIT_DIR = "../x/.git"; git commit -m x' "$at_a"
expect deny  'PowerShell, GIT_DIR set in braces' "$a" '${env:GIT_DIR}="../x/.git"; git commit -m x' "$at_a"
expect deny  'PowerShell, GIT_DIR set as an item' "$a" 'Set-Item env:GIT_DIR ../x/.git; git commit -m x' "$at_a"
expect deny  'PowerShell, over two lines'       "$a"  $'git `\ncommit -m x' ''
expect deny  'PowerShell, in a tight block'     "$a"  'if ($?) {git push}' ''
expect deny  'PowerShell, in a block after )'   "$a"  'if ($?){git push}' ''
expect deny  'PowerShell, Start-Process'        "$a"  'Start-Process git -ArgumentList push' ''
expect deny  'PowerShell, after a block comment' "$a" $'<# it\'s #>\ngit push' ''
expect allow 'PowerShell, in a block comment'   "$a"  $'<#\ngit push\n#>\nls' ''
expect ask   'PowerShell, braces in a variable' "$a"  'git commit -m ${msg}' "$at_a"
expect ask   'PowerShell, a here-string'        "$a"  $'git commit -m @\'\nFix it\'s\n\ncd elsewhere\ngit push\n\'@' "$at_a"

exit "$failed"
