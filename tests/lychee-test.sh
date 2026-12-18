#!/usr/bin/env bash
# Commit from a scratch worktree through scripts/lychee.sh, with a stand-in for
# pre-commit that looks up its own version and folder as the lychee hook does.
#
#   tests/lychee-test.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

# Keep the machine's own git config, hooks, and templates out of the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# The hook's own clone, at a release tag.
git init -q -b main "$tmp/tool"
git -C "$tmp/tool" commit -q --allow-empty -m release
git -C "$tmp/tool" tag lychee-v1.2.3
mkdir "$tmp/tool/scripts" "$tmp/bin"

cat >"$tmp/bin/pre-commit" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "args: $*"
cd "$TOOL/scripts"
echo "tag: $(git describe --tags --exact-match 2>/dev/null || echo none)"
echo "folder: $(basename "$(git rev-parse --show-toplevel)")"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$tmp/bin/pre-commit"
export TOOL="$tmp/tool" PATH="$tmp/bin:$PATH"

git init -q -b main "$tmp/scratch"
cd "$tmp/scratch"
git commit -q --allow-empty -m start
git worktree add -q -b wt "$tmp/wt" 2>/dev/null
cd "$tmp/wt"

# Commit with the given command as the pre-commit hook.
commit_through() {
  printf '#!/usr/bin/env bash\nexec %s\n' "$1" >"$tmp/scratch/.git/hooks/pre-commit"
  chmod +x "$tmp/scratch/.git/hooks/pre-commit"
  status=0
  out="$(git commit --allow-empty -m change 2>&1)" || status=$?
}

check() {
  if [ "$2" = "$3" ]; then
    printf 'ok    %s\n' "$1"
  else
    printf 'FAIL  %s: got %s, want %s\n%s\n' "$1" "$2" "$3" "$out"
    failed=1
  fi
}
field() { printf '%s\n' "$out" | sed -n "s/^$1: //p"; }

commit_through pre-commit
check 'without the wrapper, the tag is lost' "$(field tag)" none

commit_through "'$repo/scripts/lychee.sh'"
check 'the hook finds its own tag'     "$(field tag)" lychee-v1.2.3
check 'the hook finds its own folder'  "$(field folder)" tool
check 'it runs the manual lychee hook' "$(field args)" 'run lychee --hook-stage manual --all-files'
check 'a passing check lets the commit through' "$status" 0

export STUB_EXIT=1
commit_through "'$repo/scripts/lychee.sh'"
check 'a failing check stops the commit' "$status" 1

exit "$failed"
