#!/usr/bin/env bash
# PreToolUse gate that refuses sed edits: -i, --in-place, or an s command.
# Reading with sed -n goes through.
#
# tests/hooks-test.sh covers it; docs/hooks.md explains it.
set -euo pipefail

# shellcheck source=claude/hooks/read-command.sh
source "${BASH_SOURCE[0]%/*}/read-command.sh"
read_payload
# Most calls stop here, before starting any other process.
case "$payload" in *sed*) ;; *) exit 0 ;; esac

edits="$(programs "$(field command)" "$(is_powershell)" | LC_ALL=C awk -f "$hooks_dir/sed-edits.awk")"
[ -z "$edits" ] || deny "No editing with sed. An unescaped regex character silently mangles the wrong lines and -i leaves no undo. Use the Edit tool for a known string, or write a short script that you can read back before it runs. Reading with sed -n is still allowed."
