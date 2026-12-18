#!/usr/bin/env bash
# PreToolUse gate: refuse `git commit` and `git push` unless the call's
# description says where it runs, in lines the approval prompt shows:
#
#   Repo: <folder of the main checkout>
#   Branch: <branch>
#   Worktree: <name, or "main checkout">
#
# It asks git for the real values, so a wrong location is refused too. Where
# it cannot tell which folder the command runs in, it refuses and says why.
# tests/commit-location-test.sh covers it; docs/hooks.md explains it.
set -euo pipefail

IFS= read -r -d '' payload || true

# Most calls stop here, before starting any other process.
case "$payload" in *git*commit*|*git*push*) ;; *) exit 0 ;; esac

# Print one string field of the payload, decoded. A quote inside a JSON string
# has a backslash before it, so `"command":` can only be the field itself.
field() {
  local raw
  raw="$(printf '%s' "$payload" |
    grep -oE "\"$1\"[[:space:]]*:[[:space:]]*\"([^\"\\]|\\\\.)*\"" || true)"
  raw="${raw%%$'\n'*}"
  raw="${raw#*:}"
  raw="${raw#*\"}"
  raw="${raw%\"}"
  # printf decodes every JSON escape Claude Code writes except \".
  printf '%b' "${raw//\\\"/\\x22}"
}

deny() {
  local reason="$1"
  reason="${reason//\\/\\\\}"
  reason="${reason//\"/\\\"}"
  reason="${reason//$'\n'/\\n}"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}' "$reason"
  exit 0
}

unsure() {
  deny "Cannot tell where this commit or push would land: $1. Run the steps before it in their own call, then run git commit or git push directly."
}

# Set $dir to where `cd $1` leads from $dir, or fail.
enter() {
  local to="$1"
  case "$to" in
    \"*\") to="${to#\"}"; to="${to%\"}" ;;
    \'*\') to="${to#\'}"; to="${to%\'}" ;;
  esac
  case "$to" in ''|-*|*'$'*|*'`'*|*'*'*) return 1 ;; esac
  to="${to//\\//}"
  case "$to" in
    '~')    to="$HOME" ;;
    '~/'*)  to="$HOME/${to#??}" ;;
    /*|[A-Za-z]:*) ;;
    *)      to="$dir/$to" ;;
  esac
  [ -d "$to" ] || return 1
  dir="$to"
}

command="$(field command)"
dir="$(field cwd)"
dir="${dir//\\//}"

# One step per line, with each parenthesis on a line of its own.
steps="${command//$'\r'/}"
for sep in '&' '|' ';'; do steps="${steps//"$sep"/$'\n'}"; done
steps="${steps//(/$'\n('$'\n'}"
steps="${steps//)/$'\n)'$'\n'}"

arg="(\"[^\"]*\"|'[^']*'|[^[:space:]]+)"
git_re="^([^[:space:]]*/)?git(\.exe)?(([[:space:]]+(-[Cc][[:space:]]+$arg|-[^[:space:]]+))*)[[:space:]]+([a-z-]+)(.*)$"
dash_c_re="[[:space:]]-C[[:space:]]+$arg(.*)$"
prefix_re='^(then|do|else|if|while|until|!|\{|time|command|exec|env|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*)[[:space:]]+(.*)$'
cd_re='^(cd|chdir|sl|Set-Location)([[:space:]]+(.*))?$'
shell_re='^([^[:space:]]*/)?(bash|sh|zsh|pwsh|powershell|cmd|eval|xargs)(\.exe)?[[:space:]].*git[^[:alnum:]].*(commit|push)'

target=""
doubt=""
stack=()
while IFS= read -r step; do
  step="${step#"${step%%[![:space:]]*}"}"
  step="${step%"${step##*[![:space:]]}"}"
  while [[ "$step" =~ $prefix_re ]]; do
    case "${BASH_REMATCH[1]}" in GIT_*=*) doubt="it sets ${BASH_REMATCH[1]%%=*}" ;; esac
    step="${BASH_REMATCH[2]}"
  done

  if [ "$step" = "(" ]; then
    stack+=("$dir")
  elif [ "$step" = ")" ]; then
    if [ "${#stack[@]}" -gt 0 ]; then
      dir="${stack[${#stack[@]}-1]}"
      unset "stack[${#stack[@]}-1]"
    fi
  elif [[ "$step" =~ $cd_re ]]; then
    enter "${BASH_REMATCH[3]:-}" || doubt="it changes folder with '$step', which this gate cannot follow"
  elif [[ "$step" =~ ^(pushd|popd)([[:space:]]|$) ]]; then
    doubt="it changes folder with '$step'"
  elif [[ "$step" =~ $git_re ]]; then
    options="${BASH_REMATCH[3]}"
    verb="${BASH_REMATCH[7]}"
    rest="${BASH_REMATCH[8]}"
    case "$verb" in
      commit|push)
        here="$dir"
        case "$options" in *--git-dir*|*--work-tree*) doubt="it sets the repo by hand" ;; esac
        while [[ "$options" =~ $dash_c_re ]]; do
          options="${BASH_REMATCH[2]}"
          enter "${BASH_REMATCH[1]}" || doubt="it uses git -C with a folder this gate cannot follow"
        done
        there="$dir"
        dir="$here"
        [ -z "$doubt" ] || unsure "$doubt"
        if [ -n "$target" ] && [ "$target" != "$there" ]; then
          unsure "it commits or pushes in two places"
        fi
        target="$there" ;;
      checkout|switch|init|clone|worktree)
        case "$verb$rest " in
          checkout*' -- '*|worktree*' list '*) ;;
          *) doubt="'git $verb' may change the branch first" ;;
        esac ;;
    esac
  elif [[ "$step" =~ $shell_re ]]; then
    unsure "it runs git inside another command"
  fi
done <<< "$steps"

[ -n "$target" ] || exit 0

# With no repo there, git itself will refuse.
facts="$(git -C "$target" rev-parse --path-format=absolute \
  --show-toplevel --git-dir --git-common-dir 2>/dev/null)" || exit 0
{ IFS= read -r top; IFS= read -r git_dir; IFS= read -r common; } <<< "$facts"

if [ "$git_dir" = "$common" ]; then
  repo="${top##*/}"
  worktree="main checkout"
else
  # A worktree of a bare repo has no checkout folder to name.
  case "$common" in */.git) repo="${common%/.git}" ;; *) repo="$common" ;; esac
  repo="${repo##*/}"
  worktree="${top##*/}"
fi
branch="$(git -C "$target" symbolic-ref --short -q HEAD)" ||
  branch="detached at $(git -C "$target" rev-parse --short HEAD)"

want="Repo: $repo
Branch: $branch
Worktree: $worktree"

description=$'\n'"$(field description)"$'\n'
description="${description//$'\r'/}"
while IFS= read -r line; do
  case "$description" in
    *$'\n'"$line"$'\n'*) ;;
    *) deny "The user must see where this lands before approving it. Run the same command again, with these lines, exactly as written, at the end of its description:
$want" ;;
  esac
done <<< "$want"
