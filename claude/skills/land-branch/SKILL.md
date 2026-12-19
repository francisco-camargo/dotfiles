---
name: land-branch
description: Land a Claude session's worktree branch on the branch the repo's own folder has checked out (rebase, run the checks, then fast-forward, or open a pull request where GitHub requires one), then remove the worktree and branch, and find worktrees that closed sessions left behind. Use when asked to land, merge, or finish a session's work or worktree, or to list or clean up worktrees.
---

# Land a session's branch

Each session works in its own worktree, under `.claude/worktrees/<name>/`, on its own branch.
This skill brings that branch onto `main` in the repo's own folder, the one that holds `.claude/worktrees/`, and cleans up after it.
Where the branch there has another name, use that name for `main` below.

Landing changes `main`.
Land when the user asks for it; otherwise say what would land and ask first.
The merge, or the push and pull request, then brings up its own approval prompt.

Never pass `--force` or `-D`, and never discard changes: the plain commands refuse to delete work, and that refusal is the safeguard.

## 1. See what is there

```sh
~/.claude/skills/land-branch/scripts/list.sh [repo-dir]
```

It prints each worktree's state, branch, and path, and changes nothing.
To clean up only, go to [step 5](#5-offer-to-clear-leftovers).

## 2. Get the branch ready

In the worktree:

1. Run `git status`. Commit what belongs to the work, and ask about anything else. Landing needs a clean tree.
2. Run `git branch -r --list '*/<branch>'`. If it prints anything, the branch was pushed: do not rebase it, and ask the user how to land it.
3. If `git merge-base --is-ancestor main HEAD` succeeds, `main` has not moved: skip the rebase. Otherwise run `git rebase main`, opening the command with the location lines the global `CLAUDE.md` asks for. On a conflict you can settle from both sides' intent, settle it and say how. Otherwise run `git rebase --abort` and ask.
4. Run the repo's checks, the ones its `CLAUDE.md`, README, or `tests/` names. If one fails, fix it here and commit; nothing lands until they pass.

## 3. Land it

Ask GitHub whether `main` takes changes only through a pull request.
Rulesets and the older branch protection can each require one, and each has its own command:

```sh
gh api 'repos/{owner}/{repo}/rules/branches/main' --jq '.[].type'
gh api 'repos/{owner}/{repo}/branches/main/protection' --jq 'keys[]'
```

If the first prints `pull_request` or the second prints `required_pull_request_reviews`, follow [Land by pull request](#land-by-pull-request).

These answers mean that nothing requires one:

- Other output, or none, with no error.
- "Branch not protected" (404) from the second command.
- "Upgrade to GitHub Pro" (403), since GitHub enforces no rules on a private repo on a free plan.
- No GitHub remote.

If both commands say so, follow [Land by local merge](#land-by-local-merge).

On any other error, such as no network or no `gh`, say that you could not check and ask which way to land.
"Not Found" (404) from the second command is one of these: only an admin of the repo can read its branch protection.

### Land by pull request

Leave the local `main` alone until the pull request merges: GitHub refuses a push of it, and it would sit ahead of GitHub's.

1. In the worktree, run `git fetch origin`. If `git merge-base --is-ancestor origin/main HEAD` fails, run `git rebase origin/main` with the location lines, then run the checks again.
2. Show the user `git log --oneline origin/main..HEAD`, and ask if they have not already said to land.
3. Run `git push -u origin <branch>`, then `gh pr create --base main`. Open each command with the location lines the global `CLAUDE.md` asks for.
4. Give the user the link. Ask them to merge with "Create a merge commit": a squash or a rebase gives the commits other hashes, so `git branch -d` can no longer tell whether `main` has the work. It then refuses, or, while `origin/<branch>` still exists, warns and deletes the branch.
5. Once they have merged, leave the worktree with `ExitWorktree` and `action: "keep"`, run `git pull --ff-only` in the repo's own folder, and go to step 4.

Until then, the worktree stays, and `list.sh` shows it as `work`.

### Land by local merge

1. Show the user `git log --oneline main..HEAD`, and ask if they have not already said to land.
2. Leave the worktree with `ExitWorktree` and `action: "keep"`. A session inside a worktree cannot run git in the repo's own folder. Use keep, since remove would delete the branch before it lands.
3. In the repo's own folder, check that `git branch --show-current` prints `main`.
4. Run `git merge --ff-only <branch>`, opening the command with the location lines the global `CLAUDE.md` asks for. They name the repo's own folder, where the merge lands.

If the merge says it cannot fast-forward, another session landed first: go back to step 2 with `EnterWorktree` and the worktree's `path`.
If it says local changes would be overwritten, the repo's own folder has uncommitted edits to the same files: leave them alone and tell the user.

If `ExitWorktree` reports no worktree session, the session started inside the worktree and cannot leave it.
Ask the user to run this skill from a session in the repo's own folder, naming the branch.

## 4. Clean up

Git removes a worktree's ignored files, such as `.env`, without asking.
Run `list.sh` first: if the note names any under `ignored:`, show them to the user and ask before you remove the worktree.

In the repo's own folder:

```sh
git worktree remove .claude/worktrees/<name>
git branch -d <branch>
```

If either refuses, stop and report why.

Do not push `main`; say how many commits it is ahead, and leave pushing to the user.

## 5. Offer to clear leftovers

Closing VS Code leaves a session's worktree behind, along with a lock naming a process that has ended.
Run `list.sh` again and act on each state:

- **`leftover`:** nothing would be lost. Name these and offer to remove them. Once the user agrees, run `git worktree unlock <path>` if the note says "stale lock", then the commands in step 4.
- **`work`:** name the branch and what it holds, and ask whether to land it or leave it. Never remove it.
- **`in-use`:** another session is working there. Leave it alone.
- **`check`:** look at it and report what you find. Where the note names ignored files, removing the worktree deletes them: ask about those by name.

A session closed and due to be resumed can look like a `leftover`, so ask even when nothing would be lost.

## 6. Report

Say which commits landed, which checks ran and how they came out, and which worktrees remain.
