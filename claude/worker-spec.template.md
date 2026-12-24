# Worker spec: <one-line task name>

Fill every section. `fleet spawn` refuses a spec missing Boundary, Termination or Output:
specification defects, not model mistakes, cause most multi-agent failures, and "does not
know when it is done" is among the most common.

## Goal

What outcome is wanted, in one or two sentences. State the intent, not the steps.

## Boundary

- Writable paths: <the worker's own jj workspace, e.g. ~/wkspace/worktree/feature/xyz>
- Do NOT touch: <paths owned by other workers, the main checkout, unrelated modules>
- Out of scope: <adjacent work this worker must leave alone>
- Scratch space: `~/wkspace/worktree/<type>/<name>.fleet/`, beside your jj workspace (jj
  snapshots files inside it). Spec, result.md, logs and baselines go there; never loose in
  the `~/wkspace` root, never another session's `/tmp` scratchpad (it blocked a worker).
- If a baseline snapshot is wanted, stage it in that `.fleet/` dir yourself and name the
  path here; the worker cannot copy it into place.

### What is known to work

Read this list rather than a list of bans: a ban is written only after something died, so
the forbidden set is always one worker behind.

- Files: create and edit with `Write` and `Edit`, read with `Read`. These cannot gate; a
  Bash read can (`readlink`, a `for` loop, an on-PATH binary invoked by name all did).
- Bash, for the cases that genuinely need a shell: `jq`, `cat`, `grep`, `sed`, `find`,
  `head`, `tail`, `wc`, `mkdir`, `diff`, `echo`, `ls`, `sleep`, `unzip -p`, `nix`
  (`build`, `develop`, `eval`, `flake check`, `search`), `nvim --headless`, `jj` except
  `jj git push`, read-only `git` (`show`, `log`, `diff`, `status`, also through
  `git -C <path>`), and `curl` to `localhost` or `127.0.0.1` only.
- Bash only on paths inside your workspace or `/home/nixos/wkspace`; never on
  `~/.claude`, `~/.cache`, `/nix/store`. An allowlisted command on a path outside the
  session's directories stalls where `Read` on the same path does not. Top-level shell
  expansion (`${HOME}`) stalls too.
- Outside that set it stalls, including `rm`, `od`, `yq`, `curl` to any other host,
  `gh pr edit`, and `python3` outside `tools/` — inline `python3 -c` stays off the
  allowlist on purpose, as it would make arbitrary code unreviewable; use `jq`. Copy and
  move with `Write` (or `cat`); do not depend on `cp` either way. For a trailing-newline
  check use `tail -c 1 <file> | wc -l`, not `od`.

### Shapes that gate although the command name is allowlisted

- **A braced array read of bash's capitalised pipeline-status variable**, even in a bare
  `echo`, prompts under `acceptEdits` (it does not in an interactive `auto` session, so an
  interactive check cannot clear it). Nor does a second-line `echo $?`: a multi-line
  command is compound and prompts too. Run `<cmd> > <logfile> 2>&1` as ONE line; the Bash
  tool reports a non-zero exit itself as an error ("Exit code N"), so no error means 0.
  Then `grep`/`tail` the log in a separate call. Never `echo $?`.
- **Parentheses inside a quoted string: UNMEASURED.** Avoid them until someone measures
  it under `acceptEdits`.

### Waiting

- Start a long command with `run_in_background: true` and end the turn; its exit
  notification wakes you. To wait for a specific line, arm `Monitor`. Do not fill the gap
  with Bash `echo waiting` or repeated `tail`/`grep` of job output —
  `claude/blocking-wait-nudge.sh` flags both.
- A growing log does not mean progress (`nix develop` link warnings were once read as
  such). Judge the job by its exit status or a line that means done or failed.
- Always use `jj describe -m`. Without `-m`, jj opens an editor a worker cannot close;
  `JJ_EDITOR=false` in `settings.json` now makes that fail at once instead.

## Termination condition

The worker is done when this is objectively true — a command that exits 0, a file that
exists with given content, a test that passes. Not "when the feature feels complete".

    e.g. `nix flake check` exits 0 AND `home-manager switch --flake .#nixos@wsl` succeeds

Never make a gated action the done-condition: a background worker has no human to answer
a permission prompt and will block forever. A command gates by matching `permissions.ask`
(`nix flake update`), by the push guard hook (`jj git push`, `git push`, `gh pr create` and
other PR writes outside the push allowlist, `gh pr merge` always), by matching no `allow`
pattern at all (`gh pr edit`), by touching a path outside the session's
directories (cwd + `additionalDirectories`), or by a shape the matcher rejects although
its name is allowlisted — see Boundary. Widening the allowlist is not the fix: the gate
exists so a human approves pushes. Stop the worker at "change described with `jj describe
-m`, result file written"; the orchestrator runs the gated steps.

## Output

- Write the result to: <absolute path, e.g. ~/wkspace/worktree/<type>/<name>.fleet/result.md>
- Format: what the meta agent should find there — decisions made, files changed,
  commands run with their actual output, and anything left undone.

Report outcomes faithfully. If something failed, say so and paste the output.

## Verification

The exact command(s) the meta agent will re-run to confirm the termination condition.

## Context

Only what the worker cannot discover on its own: constraints, prior decisions, gotchas.
Do not paste files here — the worker can read them.
