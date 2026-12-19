#!/usr/bin/env bash
# PreToolUse gate that refuses a bare python, pythonw, or py, and points to uv.
# An interpreter named by its path goes through.
#
# tests/hooks-test.sh covers it; docs/hooks.md explains it.
set -euo pipefail

# shellcheck source=claude/hooks/read-command.sh
source "${BASH_SOURCE[0]%/*}/read-command.sh"
read_payload
# Most calls stop here, before starting any other process.
case "$payload" in *py*) ;; *) exit 0 ;; esac

bare="$(programs "$(field command)" "$(is_powershell)" |
  LC_ALL=C awk -F '\037' '$1 ~ /^(python[0-9]*(\.[0-9]+)?|pythonw|py)(\.exe)?$/')"
[ -z "$bare" ] || deny "Run Python through uv: uv run script.py, uv run -m pytest, uv run python -V. A bare python, python3 or py is not reliably on PATH on this machine, so trying one wastes a turn. An explicit interpreter path such as .venv/Scripts/python.exe is still allowed."
