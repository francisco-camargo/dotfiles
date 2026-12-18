#!/usr/bin/env bash
# PreToolUse gate for commands that put commits on a branch, here or on GitHub:
# git commit, push, merge, revert, and cherry-pick, and gh pr create and merge.
# It refuses one unless the command opens with comment lines saying where it
# runs, which the approval prompt shows:
#
#   # Repo: <folder of the main checkout>
#   # Branch: <branch>
#   # Worktree: <name, or "main checkout">
#
# It asks git for the real values, so a wrong location is refused too. Where
# it cannot tell which folder the command runs in, it refuses and says why.
# With the right location, it asks the user to approve the command.
#
# split-steps.awk, beside this file, reads the command's quotes and heredocs.
# tests/commit-location-test.sh covers it; docs/hooks.md explains it.
set -euo pipefail

IFS= read -r -d '' payload || true

# Most calls stop here, before starting any other process.
case "$payload" in
  *git*commit*|*git*push*|*git*merge*|*git*revert*|*git*cherry-pick*|*gh*' pr '*) ;;
  *) exit 0 ;;
esac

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

decide() {
  local reason="$2"
  reason="${reason//\\/\\\\}"
  reason="${reason//\"/\\\"}"
  reason="${reason//$'\n'/\\n}"
  reason="${reason//$'\t'/ }"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}' "$1" "$reason"
  exit 0
}

deny() { decide deny "$1"; }

unsure() {
  deny "Cannot tell where this would land: $1. Run the steps before it in their own call, then run the git or gh command directly."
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
command="${command//$'\r'/}"
dir="$(field cwd)"
dir="${dir//\\//}"
ps=0
[ "$(field tool_name)" != PowerShell ] || ps=1

steps="$(printf '%s' "$command" | LC_ALL=C awk -v ps="$ps" -f "${BASH_SOURCE[0]%/*}/split-steps.awk")" ||
  unsure "this gate could not read the command"

verbs='commit|push|merge|revert|cherry-pick'
part="(\"[^\"]*\"|'[^']*'|[^[:space:]\"'])"
arg="($part+)"
git_re="^(\"([^\"]*[/\\])?git(\.exe)?\"|'([^']*[/\\])?git(\.exe)?'|([^[:space:]\"']*[/\\])?git(\.exe)?)(([[:space:]]+(-[Cc][[:space:]]+$arg|-$part+))*)([[:space:]]+([a-z][a-z-]*)(.*))?$"
gh_re='^([^[:space:]]*[/\])?gh(\.exe)?[[:space:]]+pr[[:space:]]+(create|merge)([[:space:]].*)?$'
dash_c_re="[[:space:]]-C[[:space:]]+$arg(.*)$"
# Words that can stand before the command a step runs.
prefix_re="^(then|do|else|elif|if|while|until|!|\{|time|command|exec|env|nohup|sudo|nice|timeout([[:space:]]+-[^[:space:]]+)*[[:space:]]+[0-9.]+[smhd]?|[A-Za-z_][A-Za-z0-9_]*=$part*)[[:space:]]+(.*)$"
cut_short_re='^([^[:space:]]*[/\])?git(\.exe)?([[:space:]]+-[^[:space:]]+)*[[:space:]]+-[Cc][[:space:]]+[^[:space:]]*$'
cd_re='^(cd|chdir|sl|Set-Location)([[:space:]]+(.*))?$'
shell_re="^([^[:space:]]*/)?((bash|sh|zsh|pwsh|powershell)(\.exe)?[[:space:]](.*[[:space:]])?-[A-Za-z]*[Cc]([a-z]*)?|cmd(\.exe)?[[:space:]]+/[Cc]|eval|xargs)[[:space:]](.*[^[:alnum:]_-])?git(\.exe)?[^[:alnum:]_-](.*[^[:alnum:]_./-])?($verbs)([^[:alnum:]_./-]|$)"

approve="This needs your explicit approval (user settings policy)."

# Record the folder a commit or push runs in.
aim() {
  if [ -n "$target" ] && [ "$target" != "$1" ]; then
    unsure "it commits or pushes in two places"
  fi
  target="$1"
}

target=""
elsewhere=0
doubt=""
cut_short=0
stack=()
while IFS= read -r step; do
  # A step that a substitution interrupted: what follows may be the verb of
  # a git command whose folder only the shell knows.
  case "$step" in
    $'\002'*)
      step="${step#?}"
      if [ "$cut_short" -eq 1 ] && [[ "$step" =~ ^[^[:space:]]*[[:space:]]+($verbs)([[:space:]]|$) ]]; then
        unsure "it picks the repo with a substitution"
      fi
      cut_short=0
      case "$step" in [[:space:]]*) ;; *) continue ;; esac ;;
    '('|')') ;;
    *) [ "${#stack[@]}" -gt 0 ] || cut_short=0 ;;
  esac

  step="${step#"${step%%[![:space:]]*}"}"
  step="${step%"${step##*[![:space:]]}"}"
  while [[ "$step" =~ $prefix_re ]]; do
    case "${BASH_REMATCH[1]}" in GIT_*=*) doubt="it sets ${BASH_REMATCH[1]%%=*}" ;; esac
    step="${BASH_REMATCH[${#BASH_REMATCH[@]}-1]}"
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
    last=$((${#BASH_REMATCH[@]} - 1))
    options="${BASH_REMATCH[8]}"
    verb="${BASH_REMATCH[last-1]}"
    rest="${BASH_REMATCH[last]}"
    # These end a merge, revert, or cherry-pick without committing.
    case "$verb$rest" in
      merge' --abort'|revert' --abort'|cherry-pick' --abort') continue ;;
      merge' --quit'|revert' --quit'|cherry-pick' --quit')    continue ;;
    esac
    case "|$verbs|" in
      *"|${verb:-none}|"*)
        here="$dir"
        case "$options" in *--git-dir*|*--work-tree*) doubt="it sets the repo by hand" ;; esac
        while [[ "$options" =~ $dash_c_re ]]; do
          options="${BASH_REMATCH[2]}"
          enter "${BASH_REMATCH[1]}" || doubt="it uses git -C with a folder this gate cannot follow"
        done
        there="$dir"
        dir="$here"
        [ -z "$doubt" ] || unsure "$doubt"
        aim "$there" ;;
      *)
        case "$verb$rest " in
          checkout*' -- '*|worktree*' list '*) ;;
          checkout\ *|switch\ *|init\ *|clone\ *|worktree\ *)
            doubt="'git $verb' may change the branch first" ;;
          ' ') cut_short=1 ;;
        esac ;;
    esac
  elif [[ "$step" =~ $gh_re ]]; then
    # Told which repo to use, gh shows it in the command and ignores the folder.
    case "${BASH_REMATCH[4]}" in
      *' -R'*|*' --repo'*) elsewhere=1 ;;
      *) [ -z "$doubt" ] || unsure "$doubt"
         aim "$dir" ;;
    esac
  elif [[ "$step" =~ $cut_short_re ]]; then
    cut_short=1
  elif [[ "$step" =~ $shell_re ]]; then
    unsure "it runs git inside another command"
  fi
done <<< "$steps"

if [ -z "$target" ]; then
  [ "$elsewhere" -eq 0 ] || decide ask "$approve"
  exit 0
fi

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

want="# Repo: $repo
# Branch: $branch
# Worktree: $worktree"

case "$command" in
  "$want"$'\n'*) decide ask "$approve" ;;
  *) deny "The user must see where this lands before approving it. Run the same command again with these lines, exactly as written, at the top of the command:
$want" ;;
esac
