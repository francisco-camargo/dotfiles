#!/usr/bin/env bash
# PreToolUse hook that shows where a commit, push, or merge lands. It puts these
# lines on top of the command, which the approval prompt shows, and asks:
#
#   # Repo: <the repo's folder>
#   # Branch: <branch>
#   # Worktree: <name, or "none" in the repo's own folder>
#
# It reads only a command that starts with git commit, git push, or git merge,
# and leaves the rest to permissions.ask in settings.json. Do not teach it to
# follow cd or other shell syntax: docs/hooks.md says why.
#
# tests/commit-location-test.sh covers it.
set -euo pipefail

# shellcheck source=claude/hooks/read-command.sh
source "${BASH_SOURCE[0]%/*}/read-command.sh"
read_payload
# Most calls stop here, before starting any other process.
case "$payload" in *git\ commit*|*git\ push*|*git\ merge*) ;; *) exit 0 ;; esac

# The answer replaces the whole input, so keep its other fields. They stay
# encoded as JSON throughout, where a newline is the two characters \n.
input="$(printf '%s' "$payload" |
  grep -oE '"tool_input"[[:space:]]*:[[:space:]]*\{([^"{}]|"([^"\\]|\\.)*")*\}')" || exit 0
[[ "$input" =~ ^\"tool_input\"[[:space:]]*:[[:space:]]*(\{.*\"command\"[[:space:]]*:[[:space:]]*\")(.*)$ ]] || exit 0
before="${BASH_REMATCH[1]}"
command="${BASH_REMATCH[2]}"

# Lines Claude wrote itself may be wrong, so replace them.
while [[ "$command" =~ ^#\ (Repo|Branch|Worktree):.*\\n ]]; do command="${command#*\\n}"; done
[[ "$command" =~ ^git\ (commit|push|merge)([^a-z-]|$) ]] || exit 0

dir="$(field cwd)"
facts="$(git -C "$dir" rev-parse --path-format=absolute \
  --show-toplevel --git-dir --git-common-dir 2>/dev/null)" || exit 0
{ IFS= read -r top; IFS= read -r git_dir; IFS= read -r common; } <<< "$facts"
if [ "$git_dir" = "$common" ]; then
  repo="${top##*/}"
  worktree="none"
else
  repo="${common%/.git}"
  repo="${repo##*/}"
  worktree="${top##*/}"
fi
branch="$(git -C "$dir" symbolic-ref --short -q HEAD)" ||
  branch="detached at $(git -C "$dir" rev-parse --short HEAD)"

lines="# Repo: $repo\\n# Branch: $branch\\n# Worktree: $worktree\\n"
lines="${lines//\"/\\\"}"
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"This needs your explicit approval (user settings policy).","updatedInput":%s%s%s}}' \
  "$before" "$lines" "$command"
