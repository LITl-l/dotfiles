# Claude Code Instructions — Dotfiles Project

NixOS-on-WSL2 dotfiles: Nix flakes + Home Manager; Fish, Neovim, WezTerm, Starship.
VCS is Jujutsu (jj) — no mutating git; read-only git is fine.

## Key Paths

This repo is `LITl-l/dotfiles` on GitHub — use that for every `gh` command.

- `flake.nix` / `flake.lock` — flake; `home.nix` — Home Manager entry; `modules/` — modules
- `claude/` — Claude Code config (symlinked to `~/.claude/`)
- `claude/agents/meta.md` — orchestrator (`claude --agent meta`); the fleet rules live there
- `claude/worker-spec.template.md` — worker spec; fill it via
  `~/.claude/worker-spec.template.md`, which resolves from any project
- `scripts/fleet` — background-agent fleet control (on PATH)
- `scripts/rework-rate` — share of shipped lines rewritten days later; the quality signal
  here, since this repo fixes forward and revert rate is always 0%. Run bare or with
  `--rev A..B`; `Rework Report` CI prints it on push to main and gates nothing.

## Code Conventions

- Nix for all configuration where possible; follow existing patterns in `modules/`
- Shell scripts target Fish unless explicitly bash
- Always end files with a trailing newline

## Commands & Verification

- `home-manager switch --flake .#nixos@wsl` — apply; the verification step for a config
  change. Bare `--flake .` fails — the target must be named.
- `nix flake check` — run before committing
- `nix flake update` — update inputs (gated: asks for approval)

## Meta-Agent Orchestration

Parallel or long work: one interactive orchestrator, disposable workers each in its own jj
workspace. Short tasks go to a plain `claude` session. Workers are in-process `Agent`s by
default; `Workflow` is for the same steps over many items, when the user asks for it; `fleet`
is for work that must outlive the session or that the user wants to talk to directly. The loop
and the reasons behind every rule below are in `claude/agents/meta.md`; what a worker may run
is in `claude/worker-spec.template.md`.

```
claude --agent meta          # orchestrator: no Edit/Write, cannot drift into coding
fleet ls                     # inventory — bare; do NOT pass a project dir
fleet out <id> [lines]       # worker output, read from the transcript
fleet why <id>               # why a session is parked: state, detail, needs, respawn
fleet gc [--dry-run]         # reap orphaned job state; report leaked `stopped` state
fleet gc --stopped           # also remove that leaked state (never a `done` session)
fleet watch [interval]       # transition stream — feed to a Monitor, do not poll
fleet spawn --name N --dir PATH --spec FILE
```

- Never run `claude logs <id>`; use `fleet out`.
- Reap with `claude rm <id>`, confirm with `claude agents --json --all` (both flags).
  `fleet gc` is only for state `claude rm` refuses.
- Ask `fleet why <id>` why a session is parked; never `cat` its `state.json`.
- Run `fleet ls` bare, never scoped to the project dir.
- Depth 2 only: orchestrator → workers → their own `Agent`.
- A spec without Boundary, Termination and Output is not dispatchable.
- No gated action (push, PR, anything that prompts) in a worker's termination condition;
  workers stop at `jj describe -m` + result file, the orchestrator lands it.
- Stage worker files in `~/wkspace/worktree/<type>/<name>.fleet/`, beside its jj workspace
  (jj snapshots files inside it); never `/tmp`, never loose in the `~/wkspace` root.
- `blocked (permission prompt)` right after your `SendMessage` is that message — wait. With
  no `SendMessage` sent it is a real prompt that never clears — reap.

## Gotchas

- `jj git fetch` does not move `@`: run `jj new main` before `home-manager switch`, which
  otherwise builds the stale working copy and still exits 0.
- A `Bash(...)` permission pattern's `*` crosses `/`: `deny` `Bash(rm -rf /*)` blocks every
  absolute path while the relative spelling runs. Probe each deny rule with a path it was
  never meant to cover.
- Nix errors can be cryptic — read the full trace, don't guess.
- `home-manager switch` can fail silently on some options — check `systemctl --user status`.
- Check nixpkgs attribute paths with `nix search` before adding a package.
