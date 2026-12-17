# Dotfiles

Declarative user environment for NixOS on WSL2 (and generic Linux, WSL2 and macOS),
built with Nix flakes and Home Manager. Fish + Starship, Neovim, WezTerm, Catppuccin
Mocha throughout, and the Claude Code setup under `claude/`.

## Targets

| Configuration | For |
|---|---|
| `nixos@wsl` | NixOS-WSL, user `nixos`, CUDA llama.cpp build, WezTerm mux server |
| `nixos@wsl-cpu` | Same, for a machine without an NVIDIA GPU (no CUDA fetched) |
| `user@wsl` | Other WSL2 distros, user `user` |
| `user@linux` | Generic Linux, user `user` |
| `user@darwin` | macOS on Apple Silicon, user `user` |

## Install

Requires `git` and `curl`. The checkout lives at `~/.config/dotfiles`.

```bash
git clone https://github.com/LITl-l/dotfiles.git ~/.config/dotfiles
cd ~/.config/dotfiles
./install.sh            # installs Nix (flakes on), Home Manager, activates, sets Fish
```

`./install.sh --help` lists the options (`--no-shell-change`, `--build-only`,
`--cuda` / `--no-cuda`). It runs `nix-manager`, which picks `nixos@wsl-cpu` over
`nixos@wsl` when no NVIDIA GPU is found.

Manually, once Nix with flakes is installed:

```bash
home-manager switch --flake .#nixos@wsl     # name the target; bare `.` fails
```

Git identity is not committed: put `[user] name/email` in `~/.config/git/config.local`.

## Update

```bash
./install.sh --update      # flake update, rebuild, then Claude Code plugin update
nix-update                 # flake update and rebuild only (nix-manager update)
nix-rebuild                # rebuild without updating
home-manager generations   # list generations to roll back to
```

Test a change without activating it:

```bash
nix flake check
nix build '.#homeConfigurations."nixos@wsl".activationPackage' --no-link
```

## WezTerm on WSL2

The Windows WezTerm reads the config in this repo through a symlink, created once from an
elevated PowerShell:

```powershell
New-Item -ItemType SymbolicLink -Path "$env:USERPROFILE\.config\wezterm" `
  -Target "\\wsl$\NixOS\home\nixos\.config\dotfiles\wezterm\"
```

On `nixos@wsl`, `dotfiles.wezterm.mux.enable` runs a `wezterm-mux-server` user service in
WSL so panes outlive the GUI; `LEADER+a` attaches to it (one-time setup:
[Local attach (wsl-mux)](#local-attach-wsl-mux)). Tabs show Claude agent state; `LEADER+s`
opens an agent picker.

### Local attach (wsl-mux)

**When:** once per machine, before the first `LEADER+a`; again only if the key or the sshd
host key is regenerated.

1. **sshd** — apply `nixos/configuration.nix` (loopback-only, `127.0.0.1:2222`):
   `sudo cp nixos/configuration.nix /etc/nixos/configuration.nix && sudo nixos-rebuild switch`.
2. **Key, in PowerShell** — press Enter at both passphrase prompts. Do not pass `-N '""'`:
   PowerShell 7.3+ passes it through as the literal passphrase `""`.

   ```powershell
   ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\wezterm_wsl_mux"
   ```

3. **Register it, in WSL** — machine-local, never committed:

   ```bash
   install -d -m 700 ~/.ssh
   cat /mnt/c/Users/<you>/.ssh/wezterm_wsl_mux.pub >> ~/.ssh/authorized_keys
   chmod 600 ~/.ssh/authorized_keys
   ```

4. **Seed known_hosts, from WSL** — libssh prompts otherwise, and Windows OpenSSH cannot
   keyscan this sshd (it lacks the post-quantum KEX). The output is already in the
   `[127.0.0.1]:2222 ssh-ed25519 …` form:

   ```bash
   ssh-keyscan -t ed25519 -p 2222 127.0.0.1 > /mnt/c/Users/<you>/.ssh/known_hosts_wezterm_wsl
   ```

**Use:** `LEADER+a`.

### Remote attach (home-mux)

**When:** working from the laptop on another network and you want the home machine's panes.

**Roles** — a machine's role is the env file it holds; neither file is in this repo. Create
each with `install -D -m 600 /dev/null <file>`, fill it in, then start its unit
(`systemctl --user start <unit>`; a unit skipped for a missing file is not retried on
`home-manager switch`, and `wsl-keepalive` means no reboot retries it either):

- home: `~/.config/cloudflared/tunnel.env` with `TUNNEL_TOKEN=…` (unit `cloudflared-tunnel`)
- laptop: `~/.config/cloudflared/client.env` with `TUNNEL_SERVICE_HOSTNAME=ssh.<domain>`,
  `TUNNEL_SERVICE_TOKEN_ID=…`, `TUNNEL_SERVICE_TOKEN_SECRET=…` (unit `cloudflared-access`)

**Cloudflare dashboard, once:** a remotely-managed tunnel (copy its token); public hostname
`ssh.<domain>` → `ssh://127.0.0.1:2222`; a self-hosted Access application on `ssh.<domain>`;
a service token; a policy with action Service Auth that includes that token.

**Per Windows client, once:** as in [Local attach (wsl-mux)](#local-attach-wsl-mux) (same
passphrase pitfall), generate `%USERPROFILE%\.ssh\wezterm_home_mux` and append its `.pub` to
`~/.ssh/authorized_keys` on the *home* WSL. While `cloudflared-access` is up, seed the
known_hosts from the laptop's WSL, through the listener port 2223:

```bash
ssh-keyscan -t ed25519 -p 2223 127.0.0.1 > /mnt/c/Users/<you>/.ssh/known_hosts_wezterm_home
```

**Use:** `LEADER+SHIFT+a`. The version check compares the GUI against the *local* WSL pin, so
keep both machines on `main` and each Windows nightly on the pinned commit.

**Troubleshooting:**

- Toast "nothing listening on 127.0.0.1:2223": the listener never came up —
  `systemctl --user status cloudflared-access`; "condition failed" after placing the env
  file means it was never started — `systemctl --user start cloudflared-access`.
- ssh error after the port opened: the edge or Access side failed —
  `journalctl --user -u cloudflared-access -n 50`. An open port is not proof the tunnel works.

**Home stays up:** `wsl-keepalive` holds WSL up until a Windows reboot or `wsl --shutdown`;
after a reboot it comes back the first time WezTerm is opened.

## Where things live

| Path | What |
|---|---|
| `flake.nix`, `home.nix` | Targets and Home Manager entry point |
| `modules/` | One Nix module per tool |
| `nvim/` | Neovim config — see `nvim/README.md`, keymaps in `nvim/KEYMAPS.md` |
| `wezterm/` | WezTerm Lua config |
| `claude/` | Claude Code config, linked to `~/.claude/` — see `claude/README.md` |
| `scripts/` | `fleet`, `rework-rate`, `copy-workspace-files.sh` and friends |
| `.github/` | CI — see `.github/CI-ARCHITECTURE.md` |

Contributing conventions are in `CONTRIBUTING.md`.

## License

MIT.
