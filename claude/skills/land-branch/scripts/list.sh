#!/usr/bin/env bash
# List a repo's worktrees and say which hold work and which are left over.
#
#   list.sh [repo-dir]   default: current directory
#
# Prints one line per worktree: its state, branch, what it holds, and path.
# The first line, "repo", is the repo's own folder, which is no worktree.
#   in-use    a running process holds its lock
#   work      uncommitted files, or commits the repo folder's branch lacks
#   leftover  neither, so removing it loses nothing
#   check     no branch, git cannot read it, or it holds ignored files that the
#             repo's folder has no same copy of: look before touching it
# "stale lock" means the process that locked it is gone. Changes nothing.
set -euo pipefail

case "${1:-}" in
  -h|--help) awk 'NR == 1 { next } /^#/ { print; next } { exit }' "${BASH_SOURCE[0]}"; exit 0 ;;
  -*)        echo "unknown option: $1" >&2; exit 2 ;;
esac
repo="${1:-.}"
list="$(git -C "$repo" worktree list --porcelain)"

# Git Bash's kill sees only its own processes, so ask Windows there.
alive() {
  if command -v tasklist >/dev/null 2>&1; then
    MSYS_NO_PATHCONV=1 tasklist /NH /FI "PID eq $1" 2>/dev/null |
      grep -Eq "[[:space:]]$1[[:space:]]"
  else
    ps -p "$1" >/dev/null 2>&1
  fi
}

# Name the ignored files in worktree $1 that would be lost with it. Git removes
# them without a word. An ignored folder counts as lost, since comparing one such
# as .venv/ would take too long.
only_here() {
  local entry names="" count=0
  while IFS= read -r -d '' entry; do
    case "$entry" in '!! '*) entry="${entry#???}" ;; *) continue ;; esac
    case "$entry" in
      */) ;;
      *) ! cmp -s "$1/$entry" "$main/$entry" || continue ;;
    esac
    count=$((count + 1))
    [ "$count" -gt 3 ] || names="${names:+$names, }$entry"
  done < <(git -C "$1" status --porcelain -z --untracked-files=all --ignored=matching)
  [ "$count" -le 3 ] || names="$names, and $((count - 3)) more"
  printf '%s' "$names"
}

base=""
main=""
first=1
path=""
branch=""
locked=0
reason=""

report() {
  [ -n "$path" ] || return 0
  # Git always lists the repo's own folder first.
  if [ "$first" -eq 1 ]; then
    first=0
    base="$branch"
    main="$path"
    printf '%-8s  %s  %s\n' repo "${base:-(no branch)}" "$path"
    return 0
  fi

  local state="" note="" pid="" dirty ahead ignored
  if [ "$locked" -eq 1 ]; then
    pid="$(printf '%s\n' "$reason" | grep -o 'pid [0-9][0-9]*' | grep -o '[0-9]*$' || true)"
    if [ -z "$pid" ]; then
      state=in-use
      note="locked: ${reason:-no reason given}"
    elif alive "$pid"; then
      state=in-use
      note="pid $pid is running"
    else
      note="stale lock"
    fi
  fi

  if [ -z "$state" ]; then
    if [ -z "$base" ] || [ -z "$branch" ] ||
      ! dirty="$(git -C "$path" status --porcelain 2>/dev/null)"; then
      state=check
    else
      ahead="$(git -C "$repo" rev-list --count "refs/heads/$base..refs/heads/$branch")"
      ignored="$(only_here "$path")"
      state=leftover
      if [ -n "$ignored" ]; then
        state=check
        note="${note:+$note, }ignored: $ignored"
      fi
      if [ -n "$dirty" ]; then
        state=work
        note="${note:+$note, }$(printf '%s\n' "$dirty" | grep -c .) uncommitted"
      fi
      if [ "$ahead" -gt 0 ]; then
        state=work
        note="${note:+$note, }$ahead not on $base"
      fi
    fi
  fi
  printf '%-8s  %s  [%s]  %s\n' "$state" "${branch:-(no branch)}" "$note" "$path"
}

while IFS= read -r line; do
  case "$line" in
    "worktree "*)
      report
      path="${line#worktree }"; branch=""; locked=0; reason="" ;;
    "branch refs/heads/"*) branch="${line#branch refs/heads/}" ;;
    locked)                locked=1 ;;
    "locked "*)            locked=1; reason="${line#locked }" ;;
  esac
done <<< "$list"
report
