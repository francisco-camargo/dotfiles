#!/usr/bin/env bash
# Run the lychee hook without the variables Git sets for a commit.
#
# In a worktree, `git commit` sets GIT_DIR, and the lychee hook then asks this
# repo, rather than its own clone, for its version and its folder.
set -euo pipefail

# The names hold no spaces, so splitting them into arguments is intended.
# shellcheck disable=SC2046
unset $(git rev-parse --local-env-vars)

exec pre-commit run lychee --hook-stage manual --all-files "$@"
