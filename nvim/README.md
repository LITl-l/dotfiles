# Neovim

mini.nvim-based config with LSP, completion, Treesitter and Git integration, plus a
built-in tutor (`:Dojo`) for this config's own keymaps. Keymaps: [`KEYMAPS.md`](KEYMAPS.md).

## Install

Managed by [`modules/neovim.nix`](../modules/neovim.nix): Home Manager installs Neovim,
every plugin and every tool, and links this directory. There is no in-editor plugin
manager and nothing is cloned on startup. Apply changes with the repo's usual
`home-manager switch --flake ~/.config/dotfiles#nixos@wsl`.

## Plugins

- **mini.nvim**: files, pick, completion, git, statusline, icons
- **nvim-lspconfig**, **Treesitter**
- **Colours**: monochrome (default, in-repo under `colors/`); Catppuccin on demand

Heavy plugins load lazily, on the first relevant event or keypress.

## LSP servers

A server is enabled only when its binary is on PATH, so `extraPackages` in
`modules/neovim.nix` is the list: `lua_ls`, `nil_ls`, `basedpyright`, `ruff`,
`rust_analyzer`, `vtsls`, `gopls`, `bashls`, `jsonls`/`yamlls`, `html`/`cssls`.
`dockerls` and `terraformls` are configured but their binaries are not installed; add
them to `extraPackages` to turn them on.

## Tutor (`:Dojo`)

- `<leader>tt` — chaptered lessons
- `<leader>td` — timed drills, weakest keymaps first
- `<leader>th` — navigation hunts, weakest first
- `<leader>ts` — keystroke-ratio stats

Lessons are generated from the live keymap table, so they cannot drift from the config.
Drills are authored, but each pins a keymap that `nvim/tests/tutor.lua` asserts still
resolves — a renamed map fails `nix flake check` instead of leaving a dead drill.

Hunts navigate the committed TypeScript project in `tutor-fixture/`, so `gd`, `gr`, `gI`
and the workspace symbol picker have something real to resolve — including a same-named
decoy that text search falls for and `gd` does not. The clock starts only once the
language server answers, so the score measures the route, not the server's cold start.

Progress lives in `$XDG_STATE_HOME/nvim/tutor/progress.json`.

## Layout

```
nvim/
├── init.lua
├── colors/               # monochrome colour scheme
├── lua/config/           # options, keymaps, autocmds, plugins, util
├── lua/tutor/            # :Dojo — inventory, lessons, drills, hunts, scoring, UI
├── tutor-fixture/        # TypeScript project the hunts navigate
└── tests/                # headless assertions run by nix flake check
```
