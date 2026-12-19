#!/usr/bin/env bash
# Build a scratch repo with worktrees in each state and check what the
# land-branch skill's list.sh says about them.
#
#   tests/land-branch-test.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
list="$repo/claude/skills/land-branch/scripts/list.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

# Keep the machine's own git config, hooks, and templates out of the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

cd "$tmp"
git init -q -b main scratch
cd scratch
git commit -q --allow-empty -m start
printf '%s\n' .env .venv/ >>.git/info/exclude
echo shared >.env

add() { git worktree add -q -b "$1" "$tmp/$1" 2>/dev/null; }

# A process that has ended, and one that outlives the test. On Windows the
# lock holds the Windows pid, which Git Bash keeps apart from its own.
native_pid() { if [ -r "/proc/$1/winpid" ]; then cat "/proc/$1/winpid"; else echo "$1"; fi; }
sleep 300 & live=$!
trap 'kill "$live" 2>/dev/null || true; rm -rf "$tmp"' EXIT
dead=99999999

add clean
add untracked;  echo x >"$tmp/untracked/new file"
add ahead;      git -C "$tmp/ahead" commit -q --allow-empty -m more
add copied;     echo shared >"$tmp/copied/.env"
add edited;     echo mine >"$tmp/edited/.env"
add built;      mkdir "$tmp/built/.venv"; echo x >"$tmp/built/.venv/f"
add stale;      git worktree lock --reason "claude session stale (pid $dead)" "$tmp/stale"
add stale-work; echo x >"$tmp/stale-work/f"
git worktree lock --reason "claude session stale-work (pid $dead)" "$tmp/stale-work"
add live;       git worktree lock --reason "claude session live (pid $(native_pid "$live"))" "$tmp/live"
add by-hand;    git worktree lock --reason "on a USB drive" "$tmp/by-hand"
git worktree add -q --detach "$tmp/detached" 2>/dev/null

out="$("$list")"

expect() {
  local name="$1" want="$2"
  if printf '%s\n' "$out" | grep -Eq "$want"; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s: no line matches %s\n' "$name" "$want"
    failed=1
  fi
}

expect 'the main checkout comes first'       '^main checkout +main '
expect 'a clean, landed branch is leftover'  '^leftover +clean +\[\]'
expect 'an untracked file is work'           '^work +untracked +\[1 uncommitted\]'
expect 'a commit main lacks is work'         '^work +ahead +\[1 not on main\]'
expect 'an ignored copy of a file is leftover' '^leftover +copied +\[\]'
expect 'an ignored file that differs is flagged' '^check +edited +\[ignored: \.env\]'
expect 'an ignored folder is flagged'        '^check +built +\[ignored: \.venv/\]'
expect 'a dead process leaves a stale lock'  '^leftover +stale +\[stale lock\]'
expect 'a stale lock does not hide work'     '^work +stale-work +\[stale lock, 1 uncommitted\]'
expect 'a running process means in use'      '^in-use +live +\[pid'
expect 'a lock with no process is respected' '^in-use +by-hand +\[locked: on a USB drive\]'
expect 'a worktree with no branch is flagged' '^check +\(no branch\)'

[ "$failed" -eq 0 ] || printf '\n%s\n' "$out"
exit "$failed"
