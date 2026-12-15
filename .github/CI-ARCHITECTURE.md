# CI Architecture

Job-by-job detail lives in the workflow files; repeating it here is what made earlier
versions of this document wrong. This is the shape of the pipeline and the properties no
single job shows.

| Workflow | Runs | Does |
|---|---|---|
| `nix-check.yml` (Nix Build CI) | push, PR | flake check, module tests, activation builds — below |
| `install-verify.yml` | push, PR (path-filtered) | `./install.sh --build-only` on `ubuntu-latest` and `macos-latest` |
| `rework-report.yml` | push to main | prints `scripts/rework-rate`; gates nothing |
| `automerge.yml` | PR to main | auto-merge ledger; see the comment at its top |

## Nix Build CI

```
validate-flake ─┬─ flake-check ───────────────────────────────┐
                ├─ discover-modules ── test-modules (matrix) ─┼─ build-linux ──┐
                └─ test-format ───────────────────────────────┤  build-wsl     ├─ summary
                                                              └─ build-nixos-wsl
```

- **flake-check** — `nix flake check`; the flake's own `checks.<system>` run here.
- **test-modules** — per `modules/*.nix`: `nix-instantiate --parse`, and `home.nix`
  imports it. Nothing else catches a module written but never wired in. There is
  deliberately no isolated "evaluate the module" step: a Home Manager module outside a
  config fixpoint has nothing to resolve against; real evaluation happens in
  `flake-check` and the `build-*` jobs.
- **test-format** — `nix fmt --check`, `continue-on-error`: the one job that cannot block.
- **summary** — fails unless every job it needs is `success`; `skipped` and `cancelled`
  fail it too, since a job skipped because its dependency failed is a hole, not a pass.

### The invariant: no list of names in the workflow

| What | Derived from |
|---|---|
| Which flake checks run | `nix flake check` reads `checks.<system>` |
| Which modules are tested | `discover-modules` globs `modules/*.nix` |
| Which jobs the summary gates on | `toJSON(needs)` |

Each hand-written list used to skip silently whatever was not on it. **Do not
reintroduce one.** Each derivation guards against its own empty case, because an empty
list is how this class of defect reports success.

Matrix values derived from the branch under test reach the shell through `env:`, never
through `${{ }}` interpolation into a script body.

## Platform coverage

| Configuration | CI |
|---|---|
| `user@linux`, `user@wsl`, `nixos@wsl` | Built (`build-*`) |
| `nixos@wsl-cpu` | Evaluated only (`flake-check`); its CPU llama.cpp is what `user@linux` builds |
| `user@darwin` | Built by `install-verify.yml` on `macos-latest` |

`nix flake check` reports the systems it skips (`aarch64-linux`, `x86_64-darwin`,
`aarch64-darwin`) rather than passing over them quietly.

## Caching

`cachix/cachix-action` reads the `nix-community` cache (`skipPush: true`, no auth). This
repo's derivations are pushed nowhere, so `flake-check` is one job rather than a matrix:
the closure the checks share is fetched once per job, not once per check.

## Extending

- **Module**: create `modules/<name>.nix` and add it to `home.nix` imports. CI finds it;
  forgetting the import is the failure `test-modules` reports.
- **Check**: add it to `checks` in `flake.nix`. Nothing in `.github/` changes.
- **Configuration**: add it to `homeConfigurations`, add a build job, and add that job to
  `summary`'s `needs:`.

## Local

```bash
nix flake check                                          # every check
nix build --no-link '.#checks.x86_64-linux.crumb-tests'  # one check
nix build --no-link '.#homeConfigurations."user@linux".activationPackage'
nix fmt
```
