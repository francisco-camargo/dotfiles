# Plan: parallel Claude sessions on one repo

## Goal

Several Claude Code sessions can work on one repo at once, each in its own git worktree on its own branch, and each lands its work on `main` without disturbing the others.
The standing instructions and a skill say how to start, land, and clean up a session, so it works the same in every repo.

## Why

Two sessions in one working tree edit the same files, stage each other's changes, and commit half-finished work.
A worktree gives each session its own files and index while sharing one `.git`, so branches, history, and hooks stay common.

## What to find out first

Claude Code has its own worktree support: a `--worktree` (`-w`) flag on `claude`, the `EnterWorktree` and `ExitWorktree` tools, and `isolation: "worktree"` for subagents.
Before writing any instructions, try them and record here.
Still to find out:

- How the desktop app starts a new session in a worktree, if it comes into use here.

If the built-in support covers starting and cleaning up, the work below is a convention and a landing skill; if not, it is also a script that wraps `git worktree add`.

### Found so far

Tried in a scratch repo on another machine:

- VS Code's Source Control view lists a worktree as a child row under its repo, with its own Staged Changes and diff, once `git.detectWorktrees` is true. That setting defaults to false.
- A worktree under `.claude/worktrees/` shows as untracked in the repo folder, so every repo needs that path ignored.

Tried on 2026-12-18 in a scratch repo on this machine, by moving a running VS Code session in with `EnterWorktree`:

- The worktree goes in `.claude/worktrees/<name>/`, on a new branch `worktree-<name>`. The repo had no remote, so it branched from local `main`; the `worktree.baseRef` setting defaults to `fresh`, which branches from `origin/<default-branch>`.
- Claude Code adds nothing to an ignore file. The global `git/ignore` keeps the folder out of the repo folder's changes.
- `git worktree list` marks the worktree `locked` while a session is in it.
- The worktree shows as a child row in Source Control, with its own branch, commit box, and changes; the repo folder's row stays clean.
- Pre-commit hooks run in the worktree, from the shared `.git/hooks`.
- A session in a worktree refuses git commands aimed at the repo folder, such as `git -C <main> status`. Landing has to leave the worktree before it touches `main`.
- `ExitWorktree` with `remove` refuses while the branch has uncommitted files or commits not on `main`, and lists them; it deletes them only when told to discard. A clean remove deletes the worktree and its branch, and leaves an empty `.claude/worktrees/`.
- A `.worktreeinclude` at the repo root copies the ignored files it lists, such as `.env`, into a new worktree, even when the `.worktreeinclude` itself is uncommitted. The copies are plain files, so an edit in the worktree does not reach the repo folder.
- `.claude/settings.local.json` is copied into every new worktree, whether `.worktreeinclude` lists it or not.
- Ignored copies do not stop a remove: `ExitWorktree` deleted a worktree holding them with no prompt.

Tried the same day with the CLI, `claude -w <name>`, in the same scratch repo.
This machine has no `claude` on `PATH`; the VS Code extension's bundled `claude.exe` ran it.

- `-w` refuses to start in a folder whose trust dialog has not been accepted. Run `claude` there once and accept it first.
- A session started in a worktree obeys the permission rules in the copied `.claude/settings.local.json`: it refused a command that file denies. A session moved in with `EnterWorktree` keeps the settings it loaded at launch instead.
- A session in a worktree uses the repo folder's project memory, `~/.claude/projects/<repo folder>/memory/`, so what it saves outlives the worktree.
- Ending a session in an unchanged worktree removes the worktree and its branch without asking.
- Ending one with uncommitted changes asks whether to keep or remove the worktree, with keep chosen by default. Remove deletes the worktree, its branch, and the changes, and leaves the repo folder untouched.

Tried the same day from the VS Code extension's panel, version 2.1.352:

- The extension has no setting or command for starting a session in a worktree. Asking for one in the first message works: the session calls `EnterWorktree` itself.
- With VS Code open on a folder that holds several repos, the message has to name the repo, and the session has to `cd` into it first.
- Closing VS Code asks nothing and leaves the worktree and its branch behind, even with no changes. The worktree stays `locked` by a process that no longer runs, so cleaning up has to clear that lock, once it has checked that the process is gone.
- Entering a worktree of a repo whose trust dialog has not been accepted brings up a warning with "No" highlighted. Starting Claude Code in that repo once, and accepting the dialog, should stop it.

## Committing in a shared tree

Sessions that share one working tree share one index, so one session's `git commit` takes the files another staged.
A worktree per session fixes that, but a session started in the repo folder still shares it, so these rules hold in every session:

- A session runs `git status` before committing, and stops if files it did not touch are staged.
- A session commits by path, `git commit -m "..." -- <paths>`, so the commit takes only its own files. Git then reads them from disk, not from the index, so the session first checks that they hold no unstaged edits.
- A session never unstages or resets what it did not stage.

Committing by path has one catch on Windows: it drops the executable flag from a new script staged with `git add --chmod=+x`.
Commit such a script without paths, after `git status` shows that nothing else is staged.

Making `git add` prompt, as `git commit` does, was considered and dropped: it shows which files a session stages but keeps nothing apart, and costs a second prompt on every commit.

## The working loop

1. Start: a session gets a worktree on a fresh branch cut from `main`, named for the task.
2. Work: commit small and often on that branch, under the usual commit rules.
3. Land: rebase the branch on the latest `main`, run the repo's checks, and fast-forward `main` to it, or open a pull request where GitHub requires one. The branch was never pushed, so rebasing it breaks no rule.
4. Clean up: remove the worktree and delete the branch.

The [git approval gate](../docs/hooks.md#the-git-approval-gate) asks before the merge, as it does before a commit or a push, so a session's work reaches `main` only with the user's approval.

## Known hazards

- **Shared files:** two sessions that both edit `TODO.md` or one plan will conflict at landing. One plan per session keeps most work apart; `TODO.md` edits stay small and rebase cleanly.
- **Per-worktree setup:** each worktree needs its own `.venv` (`uv sync`) and any other ignored build output.
- **This repo's install:** `install.sh` run from a worktree would point `~/.claude/` at the worktree's files, so it refuses. Run it from the repo folder.
- **Link check:** the `lychee` hook fails on a commit of Markdown from a worktree, unless the repo has repo-template's `scripts/lychee.sh`.
- **Windows path length:** a worktree nested under `.claude/worktrees/` lengthens every path in it.

## Steps

- [x] Set `"git.detectWorktrees": true` in this machine's VS Code settings, so each worktree shows in Source Control.
- [x] Have `install.sh` remind the user to set `git.detectWorktrees` by hand, and list it in `docs/install.md` as a setting this repo does not manage.
- [x] Make Git ignore `.claude/worktrees/` in every repo: keep a global excludes file at `git/ignore`, and have `install.sh` place it at `~/.config/git/ignore`, which Git reads when `core.excludesFile` is unset.
- [x] Try Claude Code's worktree support in a scratch repo, from a session in VS Code: enter a worktree, check it shows as its own row in Source Control, and write the answers into "What to find out first".
- [x] Write a `land-branch` skill: rebase the session branch on `main`, run the checks, fast-forward `main`, then remove the worktree and branch. Have it also find worktrees left by closed sessions, and offer to remove the ones with nothing to lose.
- [x] Set `worktree.baseRef` to `head` in `claude/settings.json`, so a worktree starts from local `main` and has the commits not pushed yet.
- [x] Add a "Parallel sessions" section to `claude/CLAUDE.md`: every session that changes files in a repo uses a worktree, with branch naming, the working loop, and the rules under "Committing in a shared tree".
- [x] Run two sessions on this repo at once, and land both.
- [x] Add `"git.detectWorktrees": true` to what [VS Code settings](vscode-settings.md) carries over, so every machine gets it, and have that plan drop the reminder from `install.sh` once it places `settings.json`.
- [x] Gate commits, pushes, merges, and pull requests on naming the repo, branch, and worktree.
- [x] Have `land-branch` ask GitHub whether `main` needs a pull request, and open one where it does, as in francisco-camargo.
- [ ] Copy repo-template's link check fix into each repo that still lacks it; `repo-template-check` finds them.
- [ ] Run `git pull` and `./install.sh` on each other machine. Without the install, the gates' scripts are missing there, and each session says so.
- [ ] On the machine that holds them, fit the weekly-recap, period-recap, fix-line-endings, and teams-recap-notes skills to the commit rules: name the location, and commit by path. fix-line-endings runs `git add --renormalize .`, which stages the whole repo.

## Docs to update

- [x] `README.md`: add the skill to "What's here" and "Skills".
- [x] `docs/standing-instructions.md`: mention the "Parallel sessions" section if it lists the file's sections. It does not.
- [ ] `TODO.md`: drop this plan's line once done.

## Updates to send

None.

## Open questions

- Whether to add a Stop hook that runs `git status` after each reply, to list every file a session changed, including changes made through Bash (`perl -pi`, `awk > file`) that no Edit diff shows. With one session, reviewing each commit makes it redundant; with several, nobody watches each one. I lean towards a check in `land-branch` instead: refuse to remove a worktree with uncommitted or untracked files, since that is the point where a stray change would be lost. `ExitWorktree` already refuses that, so `land-branch` may need only to use it.
- Whether to keep worktrees inside the repo (Claude's default) or beside it, such as `../<repo>.worktrees/<name>/`. I lean towards Claude's default, unless path length bites on Windows.

## Done when

Two sessions worked on this repo at once, each in its own worktree that showed as its own row in VS Code's Source Control view, and both landed on `main` with no stray files, worktrees, or branches left: `git worktree list` shows only the repo folder and `git branch` shows only `main`.
