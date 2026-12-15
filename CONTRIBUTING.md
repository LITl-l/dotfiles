# Contributing

## Commits and PRs

Title: gitmoji + conventional commit, scope mandatory — `:emoji: type(scope): description`.

```
:sparkles: feat(fish): add git shortcut function
:bug: fix(nvim): resolve LSP startup error
:memo: docs(readme): update install steps
```

Common pairs: `:sparkles: feat`, `:bug: fix`, `:recycle: refactor`, `:memo: docs`,
`:white_check_mark: test`, `:art: style`, `:wrench: chore`. The body says why; the diff
shows what. This repo uses jj — see `CLAUDE.md`.

## Before committing

```bash
nix fmt                 # nixpkgs-fmt (the flake's formatter)
nix flake check         # must pass; CI runs it too
nix build '.#homeConfigurations."nixos@wsl".activationPackage' --no-link
```

## Module pattern

One module per tool in `modules/`, imported from `home.nix`. Config files live in a
top-level directory named after the tool and are linked with a path relative to the module:

```nix
{ config, pkgs, lib, ... }:

let cfg = config.dotfiles.tool; in
{
  options.dotfiles.tool.enable = lib.mkEnableOption "tool";

  config = lib.mkIf cfg.enable {
    programs.tool.enable = true;
    xdg.configFile."tool/config".source = ../tool/config;
  };
}
```

Per-target switches are set as `dotfiles.<tool>.*` options in `flake.nix`, not by branching
inside the module on the hostname.
