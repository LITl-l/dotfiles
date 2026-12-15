# copy-workspace-files

`scripts/copy-workspace-files.sh` copies local, untracked files (`.env`,
`.vscode/settings.json`, …) into a new Git worktree or jj workspace. The other scripts
in `scripts/` document themselves in their headers.

## Use

```fish
git worktree add -b feature/x ../x        # copied by the post-checkout hook
git-worktree-add -b feature/x ../x        # same, via the Fish wrapper
jj-workspace-add ../x                     # jj has no hook: use the wrapper
```

Without a config file, workspaces are created normally and nothing is copied.

## Configure

List paths relative to the repo root, one per line (`#` comments and blank lines
ignored). The first file found wins:

1. `<repo-root>/.config-workspace-files`
2. `~/.config/workspace/files.conf`
3. `<repo-root>/.config-workspace-files.example` (a template in this repo)

Missing source files are skipped with a warning; permissions are preserved (`cp -p`)
and destination directories are created.

## Pieces

- `scripts/copy-workspace-files.sh` — the copy
- `git/hooks/post-checkout` — installed to `~/.config/git/hooks/` with `core.hooksPath`
  pointing there; copies only when the checkout creates a worktree
- `modules/fish.nix` — `git-worktree-add` and `jj-workspace-add`

If the hook does not run, re-apply the config
(`home-manager switch --flake ~/.config/dotfiles#nixos@wsl`) and check
`git config core.hooksPath`.
