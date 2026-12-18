# Plan: parallel Claude sessions on one repo

## Goal

Several Claude Code sessions can work on one repo at once, each in its own git worktree on its own branch, and each lands its work on `main` without disturbing the others.
The standing instructions and a skill say how to start, land, and clean up a session, so it works the same in every repo.

## Why

Two sessions in one working tree edit the same files, stage each other's changes, and commit half-finished work.
A worktree gives each session its own files and index while sharing one `.git`, so branches, history, and hooks stay common.

## What to find out first

Claude Code has its own worktree support: a `--worktree` (`-w`) flag on `claude`, the `EnterWorktree` and `ExitWorktree` tools, and `isolation: "worktree"` for subagents.
Before writing any instructions, try them in a scratch repo and record here:

- Where the worktree goes (expected: `.claude/worktrees/<name>/` inside the repo) and what branch it makes.
- Whether Claude adds that directory to an ignore file, or leaves it to show up as untracked.
- What happens to the worktree and branch when the session ends, with and without uncommitted changes.
- Whether a `.worktreeinclude` file copies gitignored files, such as `.env` or `.claude/settings.local.json`, into the worktree.
- Whether a worktree shares the main checkout's project memory and permissions, or starts empty.
- How the VS Code extension and the desktop app start a session in a worktree, compared with the CLI.
- Whether pre-commit hooks run in a worktree, since `.git/hooks` lives in the shared git directory.

If the built-in support covers starting and cleaning up, the work below is a convention and a landing skill; if not, it is also a script that wraps `git worktree add`.

### Found so far

Tried in a scratch repo on another machine:

- VS Code's Source Control view lists a worktree as a child row under its repo, with its own Staged Changes and diff, once `git.detectWorktrees` is true. That setting defaults to false.
- A worktree under `.claude/worktrees/` shows as untracked in the main checkout, so every repo needs that path ignored.

## Until then

Sessions that share one working tree share one index, so one session's `git commit` takes the files another staged.
Until each session has its own worktree, and wherever sessions still share a tree:

- `git add`, `git rm`, and `git mv` need approval, as `git commit` does, so staging and committing are separate prompts.
- A session runs `git status` before committing, and stops if files it did not touch are staged.
- A session commits by path, `git commit -m "..." -- <paths>`, so the commit takes only its own files.
- A session never unstages or resets what it did not stage.

## The working loop

1. Start: a session gets a worktree on a fresh branch cut from `main`, named for the task.
2. Work: commit small and often on that branch, under the usual commit rules.
3. Land: rebase the branch on the latest `main`, run the repo's checks, and fast-forward `main` to it. The branch was never pushed, so rebasing it breaks no rule.
4. Clean up: remove the worktree and delete the branch.

Landing goes through the existing commit and push prompts, so nothing reaches `main` without the user's approval.

## Known hazards

- **Shared files:** two sessions that both edit `TODO.md` or one plan will conflict at landing. One plan per session keeps most work apart; `TODO.md` edits stay small and rebase cleanly.
- **Per-worktree setup:** each worktree needs its own `.venv` (`uv sync`) and any other ignored build output.
- **This repo's install:** `install.sh` run from a worktree would point `~/.claude/` at the worktree's files. Run it only from the main checkout.
- **Windows path length:** a worktree nested under `.claude/worktrees/` lengthens every path in it.

## Steps

- [ ] Try Claude Code's worktree support in a scratch repo and write the answers into "What to find out first".
- [ ] Gate `git add`, `git rm`, and `git mv` behind approval in `claude/settings.json`: the `permissions.ask` rules, the git gate hook, and the auto mode rule, with cases in `tests/hooks-test.sh`.
- [ ] Replace "stage, then commit in the next call" in the "Commits" section of `claude/CLAUDE.md` with the rules under "Until then".
- [ ] Commit by path in the planning and memory-audit skills.
- [ ] Make Git ignore `.claude/worktrees/` in every repo: keep a global excludes file at `git/ignore`, and have `install.sh` place it at `~/.config/git/ignore`, which Git reads when `core.excludesFile` is unset.
- [x] Set `"git.detectWorktrees": true` in this machine's VS Code settings, so each worktree shows in Source Control.
- [x] Have `install.sh` remind the user to set `git.detectWorktrees` by hand, and list it in `docs/install.md` as a setting this repo does not manage.
- [ ] Add `"git.detectWorktrees": true` to what [VS Code settings](vscode-settings.md) carries over, so every machine gets it.
- [ ] Add a "Parallel sessions" section to `claude/CLAUDE.md`: when to use a worktree, branch naming, and the working loop.
- [ ] Write a `land-branch` skill: rebase the session branch on `main`, run the checks, fast-forward `main`, then remove the worktree and branch.
- [ ] Run two sessions on this repo at once, each on its own plan, and land both.

## Docs to update

- [ ] `README.md`: add the skill to "What's here" and "Skills".
- [ ] `docs/standing-instructions.md`: mention the "Parallel sessions" section if it lists the file's sections.
- [ ] `TODO.md`: drop this plan's line once done.

## Updates to send

None.

## Open questions

- Whether landing should fast-forward `main` locally or open a pull request. I lean towards local fast-forward for solo repos, since a pull request adds a round trip with no reviewer.
- Whether to add a Stop hook that runs `git status` after each reply, to list every file a session changed, including changes made through Bash (`perl -pi`, `awk > file`) that no Edit diff shows. With one session, reviewing each commit makes it redundant; with several, nobody watches each one. I lean towards a check in `land-branch` instead: refuse to remove a worktree with uncommitted or untracked files, since that is the point where a stray change would be lost.
- Whether to keep worktrees inside the repo (Claude's default) or beside it, such as `../<repo>.worktrees/<name>/`. I lean towards Claude's default, unless path length bites on Windows.

## Done when

Two sessions worked on this repo at once, each in its own worktree that showed as its own row in VS Code's Source Control view, and both landed on `main` with no stray files, worktrees, or branches left: `git worktree list` shows only the main checkout and `git branch` shows only `main`.
