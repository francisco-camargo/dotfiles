#!/usr/bin/env bash
# Feed sample commands to the sed and uv gates in claude/hooks/ and check which
# they refuse. The git gate has a test of its own, commit-location-test.sh.
#
#   tests/hooks-test.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
settings="$repo/claude/settings.json"
failed=0

ok() { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failed=1; }

# Wrap a command in a payload shaped like the one Claude Code sends.
tool=Bash
payload() {
  local c="$1"
  c="${c//\\/\\\\}"
  c="${c//\"/\\\"}"
  c="${c//$'\n'/\\n}"
  c="${c//$'\t'/\\t}"
  printf '{"session_id":"t","tool_name":"%s","tool_input":{"command":"%s","description":"%s"}}' \
    "$tool" "$c" "Read the files, then the functions with sed -i or python"
}

# An error must fail the test, since Claude Code lets the call through on one.
expect() {
  local want="$1" name="$2" gate="$3" cmd="$4" out got=allow
  out="$(payload "$cmd" | bash "$repo/claude/hooks/$gate.sh" 2>&1)" || got="error: $out"
  case "$out" in
    *'"permissionDecision":"deny"'*) got=deny ;;
    ?*) got="unexpected output: $out" ;;
  esac
  if [ "$got" = "$want" ]; then ok "$name"; else fail "$name: want $want, got $got"; fi
}

# settings.json runs each gate, for both shells.
for gate in commit-location sed-gate uv-gate; do
  if grep -qF "\"command\": \"bash ~/.claude/hooks/$gate.sh\"" "$settings"; then
    ok "settings.json runs $gate.sh"
  else
    fail "settings.json does not run $gate.sh"
  fi
done

# The session-start check, pulled out of settings.json, with its JSON undone.
warning="$(grep -F '"command":' "$settings" | grep -F 'systemMessage' |
  awk '{ sub(/^[ \t]*"command": "/, ""); sub(/",?[ \t\r]*$/, ""); gsub(/\\"/, "\""); print }')"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
case "$(HOME="$home" bash -c "$warning")" in
  '{"systemMessage":"'*'"}') ok 'a session with no gate scripts is told' ;;
  *) fail 'a session with no gate scripts is told' ;;
esac
mkdir -p "$home/.claude"
cp -r "$repo/claude/hooks" "$home/.claude/hooks"
if [ -z "$(HOME="$home" bash -c "$warning")" ]; then
  ok 'a session with them all is not'
else
  fail 'a session with them all is not'
fi

sed_denied() { expect deny "$1" sed-gate "$2"; }
sed_allowed() { expect allow "$1" sed-gate "$2"; }

# Edits, by the options that make them.
sed_denied  'sed -i'                        "sed -i 's/a/b/' f"
sed_denied  'sed -i with no s command'      "sed -i 5d f"
sed_denied  'sed -i with a suffix'          "sed -i.bak 5d f"
sed_denied  'sed -i with a letter suffix'   "sed -ibak 5d f"
sed_denied  'sed -i with an empty suffix'   "sed -i'' 5d f"
sed_denied  'sed -i with a spaced suffix'   "sed -i '' 5d f"
sed_denied  'sed -i among other flags'      "sed -Ei 5d f"
sed_denied  'sed -i after the file'         "sed 5d f -i"
sed_denied  'sed -i in quotes'              "sed '-i' 5d f"
sed_denied  'sed --in-place'                "sed --in-place 5d f"
sed_denied  'sed --in-place with a suffix'  "sed --in-place=.bak 5d f"
sed_denied  'sed --in-place, shortened'     "sed --in-pl 5d f"

# Substitutions, wherever sed finds one.
sed_denied  's alone'                       "sed 's/a/b/' f"
sed_denied  's in a pipe'                   "cat f | sed 's/a/b/'"
sed_denied  's with no quotes'              "sed s/a/b/ f"
sed_denied  's in double quotes'            'sed "s/$old/$new/" f'
sed_denied  's in $ quotes'                 "sed \$'s/a/\\\\t/' f"
sed_denied  's with another delimiter'      "sed 's|a|b|;' f"
sed_denied  's with a colon'                "sed -n 's:a:b:p' f"
sed_denied  's after a line number'         "sed '3s/a/b/' f"
sed_denied  's after a range'               "sed '/x/,/y/ s/a/b/' f"
sed_denied  's after a negated address'     "sed '/x/!s/a/b/' f"
sed_denied  's after the last line'         "sed '\$s/a/b/' f"
sed_denied  's after a flagged address'     "sed '/x/Is/a/b/' f"
sed_denied  's after an address with its own delimiter' "sed '\\,x,s/a/b/' f"
sed_denied  's after a slash in brackets'   "sed '/[/]/s/a/b/' f"
sed_denied  's after a ;'                   "sed '1d;s/a/b/' f"
sed_denied  's in a block'                  "sed '/x/{s/a/b/}' f"
sed_denied  's after a label and a loop'    "sed ':a;N;\$!b a;s/\\n/ /g' f"
sed_denied  's after a y'                   "sed 'y/abc/xyz/;s/a/b/' f"
sed_denied  's on a later line of a script' "sed '1a\\
text
s/a/b/' f"
sed_denied  's in a second -e'              "sed -e 5d -e 's/a/b/' f"
sed_denied  's joined to -e'                "sed -ne's/a/b/p' f"
sed_denied  's in --expression'             "sed --expression='s/a/b/' f"
sed_denied  's after a variable'            'sed "${n}s/a/b/" f'
sed_denied  's after a substitution'        'sed "$(wc -l <f)s/a/b/" f'
sed_denied  's around a substitution'       'sed "s/a/$(date)/" f'

# Edits, by where they sit in the command.
sed_denied  'after &&'                      "cd x && sed -i 5d f"
sed_denied  'after a git commit'            "git commit -m x && sed -i 5d f"
sed_denied  'before a git commit'           "sed -i 5d f && git commit -m x"
sed_denied  'after a search for commits'    "git log --grep commit; sed -i 's/a/b/' f"
sed_denied  'after a file named commit'     "cat ~/git/dotfiles/claude/hooks/commit-location.sh && sed -i 5d f"
sed_denied  'on a later line'               $'f=x\nsed -i 5d f'
sed_denied  'over two lines'                $'sed \\\n  -i 5d f'
sed_denied  'after a heredoc'               $'cat >f <<\'EOF\'\nit\'s\nEOF\nsed -i 5d f'
sed_denied  'after an apostrophe in a comment' $'# don\'t\nsed -i 5d f'
sed_denied  'after a redirect'              "sed 2>/dev/null -i 5d f"
sed_denied  'in a loop'                     'for f in *.md; do sed -i 5d "$f"; done'
sed_denied  'in a subshell'                 "(cd x; sed -i 5d f)"
sed_denied  'in a function'                 "fix() { sed -i 5d f; }"
sed_denied  'in a substitution'             'x="$(sed s/a/b/ f)"'
sed_denied  'in backticks'                  'x=`sed s/a/b/ f`'
sed_denied  'after a substitution'          'sed $(opts) -i f'
sed_denied  'after a variable is set'       "LC_ALL=C sed -i 5d f"
sed_denied  'after a variable set by a substitution' 'X=$(date) sed -i 5d f'
sed_denied  'by path'                       "/usr/bin/sed -i 5d f"
sed_denied  'gsed'                          "gsed -i 5d f"
sed_denied  'under sudo with a user'        "sudo -u me sed -i 5d f"
sed_denied  'under timeout'                 "timeout -k 5 60 sed -i 5d f"
sed_denied  'through xargs'                 "grep -rl a . | xargs -0 -n 1 sed -i 's/a/b/'"
sed_denied  'through xargs -I{}'            "ls | xargs -I{} sed -i 5d {}"
sed_denied  'through find -exec'            "find . -name '*.md' -exec sed -i 5d {} \\;"
sed_denied  'through a second find -exec'   "find . -exec grep -q a {} \\; -exec sed -i 5d {} +"
sed_denied  'inside bash -c'                "bash -c 'cd x; sed -i 5d f'"
sed_denied  'inside bash -lc through xargs' "ls | xargs bash -lc \"sed -i 5d f\""
sed_denied  'in a script fed to bash'       $'bash <<\'EOF\'\nsed -i 5d f\nEOF'

# Reads.
sed_allowed 'sed -n'                        "sed -n '1,5p' f"
sed_allowed 'sed -n with no quotes'         "sed -n 1p f"
sed_allowed 'sed -n to the last line'       "sed -n '40,\$p' f"
sed_allowed 'sed -n to a variable line'     'sed -n "$a,${b}p" src/f'
sed_allowed 'sed -n to a computed line'     'sed -n "1,$(wc -l <f)p" src/f'
sed_allowed 'sed -n of a heading'           "sed -n '/^## Open items/,/^## x/p' f"
sed_allowed 'sed -n of a pattern with s/'   "sed -n '/a\\/s\\/b/p' f"
sed_allowed 'sed -n of words with ; and s/' "sed -n '/x; s.y/p' f"
sed_allowed 'sed -n of a set with a slash'  "sed -n '/[]/ s]/p' f"
sed_allowed 'sed -n, then quit'             "sed -n '5,9p;9q' f"
sed_allowed 'sed -n with a block'           "sed -n '/x/{n;p;}' f"
sed_allowed 'sed -ne twice'                 "sed -ne 1p -e 5p f"
sed_allowed 'sed -n of a file with -i in its name' "sed -n 1,5p git-api.md my-i f-i.txt"
sed_allowed 'sed -n of a path with /s/'     "sed -n 1,5p /etc/s/conf s/a/b"
sed_allowed 'sed -n of a file after --'     "sed -n -- 1p -i"
sed_allowed 'sed that deletes lines'        "git show | sed '/^index/d'"
sed_allowed 'sed that adds text with s/'    "sed '1a x; s/a/b/' f"
sed_allowed 'grep -i beside sed -n'         "sed -n 1,9p f | grep -i s/x/"
sed_allowed 'sed -n, then a flag elsewhere' "sed -n 1p f; git rebase -i main"
sed_allowed 'sed -n by xargs'               "ls | xargs sed -n 1p"

# Text that mentions an edit is not one.
sed_allowed 'in a commit message'           'git commit -m "Deny sed -i edits"'
sed_allowed 'in a commit heredoc'           $'git commit -F - <<\'EOF\'\nGate edits\n\nsed -i now fails.\nEOF'
sed_allowed 'in a message by substitution'  $'git commit -m "$(cat <<\'EOF\'\nIt\'s; done\n\nsed -i fails\nEOF\n)" -- f'
sed_allowed 'in a file written by heredoc'  $'cat >a.md <<EOF\nRun:\nsed -i 5d f\nEOF'
sed_allowed 'in an echo'                    "echo 'a; sed -i 5d f'"
sed_allowed 'in a search'                   "grep -rn 'sed -i' docs"
sed_allowed 'in a comment'                  $'ls # then\n# sed -i 5d f'
sed_allowed 'asking where sed is'           "command -v sed -i; which sed"
sed_allowed 'a word that holds sed'         "parsed -i x; used s/a/b/"
sed_allowed 'in an awk program'             "awk '/x/ { sub(/a/, \"sed -i\"); print }' f"

uv_denied() { expect deny "$1" uv-gate "$2"; }
uv_allowed() { expect allow "$1" uv-gate "$2"; }

uv_denied   'python'                        'python x.py'
uv_denied   'python with a version'         'python3.12 -V'
uv_denied   'py'                            'py -3 x.py'
uv_denied   'python3 after ;'               'cd x; python3 x.py'
uv_denied   'python on a later line'        $'cd x\npython x.py'
uv_denied   'python after a git commit'     'git commit -m x && python x.py'
uv_denied   'python after a file named commit' 'cat ~/git/x/commit-a.md; python x.py'
uv_denied   'python after a variable is set' 'PYTHONPATH=. python x.py'
uv_denied   'python in a substitution'      'x=$(python x.py)'
uv_denied   'python fed by a heredoc'       $'python - <<\'EOF\'\nprint(1)\nEOF'
uv_denied   'python in a pipe'              'cat f | python -m json.tool'
uv_allowed  'uv run python'                 'uv run python x.py'
uv_allowed  'uv run python with a heredoc'  $'uv run python - <<\'PY\'\npython = 1\nPY'
uv_allowed  'python in a commit heredoc'    $'git commit -F - <<\'EOF\'\nUse uv\n\npython x.py fails here.\nEOF'
uv_allowed  'python in a quoted message'    $'git commit -m "Use uv\n\npython x.py fails"'
uv_allowed  'venv interpreter'              '.venv/Scripts/python.exe x.py'
uv_allowed  'asking where python is'        'which python; command -v python3'
uv_allowed  'a search for python'           'grep -r python src/ && cat python_notes.md'
uv_allowed  'pytest'                        'pytest -q'

tool=PowerShell
sed_denied  'PowerShell, sed -i'            "sed -i 5d f"
sed_denied  'PowerShell, sed in a block'    'if ($?) {sed -i 5d f}'
sed_denied  'PowerShell, s in quotes'       'Get-Content f | sed "s/a/b/"'
sed_denied  'PowerShell, sed by a quoted path' '& "C:\Program Files\Git\usr\bin\sed.exe" -i 5d f'
sed_allowed 'PowerShell, sed -n'            "sed -n '1,5p' C:\\s\\f"
sed_allowed 'PowerShell, in a here-string'  $'$x = @\'\nsed -i 5d f\n\'@'
uv_denied   'PowerShell, python'            'cd x; python x.py'
uv_allowed  'PowerShell, uv run python'     'uv run python x.py'

exit "$failed"
