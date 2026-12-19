# Hooks

The [README](../README.md#hooks) lists the gates; this page explains each one.

Each gate below is an entry in `hooks.PreToolUse` in `claude/settings.json`.
A `PreToolUse` hook runs before a Bash or PowerShell tool call and can let it through, force an approval prompt, or refuse it.
The git gate is mostly permission rules, with a hook that labels the prompt; the rest are the hook alone.

To drop a gate, delete its entry in `hooks.PreToolUse`.
To turn a `sed` or uv refusal into a prompt, change `deny` to `decide ask` in its script.

Each gate is a script in `claude/hooks/`, which `install.sh` places at `~/.claude/hooks/`.
Where a script is missing, its gate is off, and a `SessionStart` hook says so when a session starts.

## Rules for every gate

Keep these when you edit a gate.

### Standard shell tools only

Use `bash`, `sed`, `grep`, and `awk`.
Use no `jq`, `node`, or `python`, none of which are reliably installed.
Keep it that way, or a hook will silently stop firing on a machine that lacks the dependency.

### Read the command as a shell does

A gate that refuses must not match words in the raw tool call.
Such a pattern cannot see quotes or where a command ends, so it refuses text that only mentions an edit and misses edits it should catch.
Each fix to the old `sed` pattern traded one of those for the other.

The gates share these files in `claude/hooks/`:

- `read-command.sh` reads the tool call and answers it.
- `split-steps.awk` splits a command into steps and drops comments and heredoc text.
- `programs.awk` names the program each step runs, past `sudo`, `xargs`, `find -exec`, `bash -c`, and the like, with its arguments.

A gate then looks at a program's name and arguments, and nothing else.
Put a new gate's logic in a script that does the same, not in a string in `settings.json`.

### Read all the input

An `awk` that exits early breaks the pipe that feeds it, and under `pipefail` the gate then fails.
Claude Code runs the command when a gate fails, so note what you find and answer at the end.

### Run the test after a change

`tests/hooks-test.sh` runs the `sed` and uv gates against sample commands, and `tests/commit-location-test.sh` checks the lines the git gate adds.
Run both after changing a file they share, and add a case for each command a gate got wrong.

## The git approval gate

This gate asks for your approval before Claude adds, rewrites, or drops commits.
It has three parts:

1. **`permissions.ask`**: a rule for each command that asks first, such as `git commit`, `push`, `merge`, and `rebase`, `git reset --hard`, and `gh pr create`, for Bash and PowerShell alike. Claude Code checks them against each part of a chained command, so they catch `cd /repo && git commit`. `ask` rules beat `allow` rules, so a project cannot grant itself permission later.
2. **`hooks.PreToolUse`**: `claude/hooks/commit-location.sh`, which [shows where a commit lands](#it-shows-the-repo-branch-and-worktree).
3. **`autoMode.soft_deny`**: stops auto mode's classifier from approving a commit itself, and spells out that "save this" or "version this" is not authorization.

To tighten it from "prompt me" to "never, I'll run git myself", move the entries from `permissions.ask` to `permissions.deny`.

The rules match how a command starts, so they miss an option before the subcommand, as in `git -C /repo commit`, and git run through a script or an alias.
They also leave out a plain `git pull`, since a rule for it would ask about `git pull --ff-only` too, and `git reset HEAD~1`, which no rule can tell from unstaging a file.

### It shows the repo, branch, and worktree

With several repos and worktrees open, the approval prompt for a commit does not say which one it lands in.
So the hook puts lines like these on top of the command, where the prompt shows them:

```sh
# Repo: dotfiles
# Branch: worktree-fix-links
# Worktree: fix-links
```

In the repo's own folder, the last line reads `# Worktree: none`, and the repo's row in Source Control is the one to look at.

The location goes in the command because VS Code's prompt always shows that, with its lines kept apart.
It shows a hook's own message on some prompts, but left it out on commits that a `permissions.ask` rule also matched.

### It needs a response of its own

The hook changes the command after auto mode has reviewed it.
Auto mode then drops its review of the other calls Claude sent in the same response, and can refuse them.
When it refused a `cd` this way, the merge and push sent after it ran in the repo the session was still in.
So `claude/CLAUDE.md` tells Claude to send each commit, push, and merge in a response of its own.

### It does not follow shell syntax

The hook labels a command that starts with `git commit`, `git push`, or `git merge`, and looks up the folder the session is in.
A chained command, such as `cd /repo && git commit`, still asks, but without the lines.
In `git commit && cd /other && git push`, the lines are true of the commit alone.
`claude/CLAUDE.md` tells Claude to run each of these as its own command.

An earlier version made Claude write the lines, and refused a command whose lines were wrong.
To judge any command, it had to follow `cd`, subshells, wrappers, and quotes, and every review found more syntax it misread.
Leave an unlabeled prompt unlabeled rather than start that again.

## The sed gate

This gate denies `sed` edits outright.
Unlike the git gate it does not prompt, because the answer is never yes.

sed rewrites a file by regex, and code is full of characters a regex reads as syntax: `.`, `*`, `[`, `$`, `/`.
A pattern that looks literal matches more than it says.
`s/old/new/g` then replaces every match on every line rather than the one that was meant, `-i` writes the result straight over the file, and the command exits 0 either way.
Run by hand that is survivable, because you read the diff before moving on.
Run as one step in a longer task it is not: the mangled line becomes the base for the next several edits, and by the time it surfaces the diff is hard to untangle.

The gate denies a `sed` that has `-i`, `--in-place`, or an `s///` substitution, wherever it runs: after a `git commit`, in a pipe, or through `xargs` or `find -exec`.
It leaves `sed -n '1,50p' file` alone, so paging a file still works.
The refusal names the alternatives, so the response is to use the `Edit` tool or write a short script, not to look for a way around the hook.

### It reads sed's script

Text alone cannot tell an `s` command from the `s/` in a path or a line address, as in `sed -n '/^## Open items/,/x/p'`.
So `claude/hooks/sed-edits.awk` reads sed's options and script as sed does: it skips addresses, labels, and text, and looks for an `s` where a command can stand.

The gate does not see a script that sed reads from a file with `-f`, or one held in a variable.

## The uv gate

This gate denies a bare `python`, `pythonw`, or `py`, and the first of those with any version suffix, such as `python3` or `python3.12`.
Like the sed gate it refuses outright, with no prompt, because the answer never changes: run it through `uv`.

The reason is not taste.
On this machine `python` and `python3` on `PATH` are symlinks to `AppInstallerPythonRedirector.exe`, the Microsoft Store redirector, which opens a Store page and runs nothing.
No Python is installed outside uv; the only real interpreter is the one under `%APPDATA%\uv\python\`.
So `python script.py` cannot succeed here, and trying costs a turn spent reading a failure that looks like a missing file rather than a missing interpreter.

The gate matches those names only where a command runs one of them.
A deny rule such as `Bash(python *)` would also catch `cd src && python app.py`, since Claude Code checks each part of a chained command, but it refuses without saying what to run instead.
The hook's message is what makes it worth a hook.

It leaves alone anything under `uv run`, including `uv run python -c ...`, where `python` is an argument rather than the command.
It also leaves alone an explicit interpreter path such as `.venv/Scripts/python.exe`, which is a choice and not the habit being corrected, and `python` used as an argument or inside a filename: `which python`, `grep -r python src/`, `cat python_notes.md`.
`pytest` passes too, though it shares its first two letters with the `py` launcher.

The refusal names the `uv` forms to use, so the correction arrives in the same turn and the next attempt is `uv run`, not a hunt for the interpreter.

The gate does not cover `pip`.
`pip install` reaches for the same missing interpreter, and `uv pip` or `uv add` replaces it; leaving it out is a matter of scope, not a finding that it is safe.
