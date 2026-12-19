# shellcheck shell=bash
# What every gate in this folder shares: reading the tool call, splitting its
# command, and answering. A gate sources this file, then calls read_payload.

hooks_dir="${BASH_SOURCE[0]%/*}"
payload=""

read_payload() { IFS= read -r -d '' payload || true; }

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

# Answer the tool call with $1, deny or ask, and the reason $2.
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

# Print 1 for a PowerShell call and 0 for a Bash one, as the awk scripts want.
is_powershell() { if [ "$(field tool_name)" = PowerShell ]; then echo 1; else echo 0; fi; }

# Print each program that the shell text $1 runs, one per line, as words with
# \037 between them. $2 is is_powershell's answer.
programs() {
  local line depth="${3:-0}" found
  found="$(printf '%s' "$1" |
    LC_ALL=C awk -v ps="$2" -v nl=$'\003' -f "$hooks_dir/split-steps.awk" |
    LC_ALL=C awk -v ps="$2" -f "$hooks_dir/programs.awk")"
  while IFS= read -r line; do
    case "$line" in
      # Text handed to another shell, as in bash -c '...'.
      $'\001'*) [ "$depth" -ge 3 ] || programs "$(printf '%s' "${line#?}" | tr '\003' '\n')" "$2" $((depth + 1)) ;;
      ?*) printf '%s\n' "$line" ;;
    esac
  done <<< "$found"
}
