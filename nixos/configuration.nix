# NixOS system configuration for WSL2
# This file is a reference copy of /etc/nixos/configuration.nix
# Apply with: sudo cp nixos/configuration.nix /etc/nixos/configuration.nix && sudo nixos-rebuild switch
{ config
, lib
, pkgs
, ...
}:
{
  imports = [
    <nixos-wsl/modules>
  ];

  wsl.enable = true;
  wsl.defaultUser = "nixos";

  # Explicitly register the WSLInterop binfmt handler so Windows .exe files
  # (powershell.exe, clip.exe, etc.) are directly executable from bash.
  # Required for the `wsl-clipboard-image-hook.sh` Windows→WSL image bridge.
  wsl.interop.register = true;

  # tun is needed so pasta can create its TAP device for rootless container
  # networking; /dev/net/tun is otherwise absent on this WSL build.
  boot.kernelModules = [
    "tun"
    "bridge"
    "br_netfilter"
  ];

  users.users.nixos.extraGroups = [
    "podman"
  ];

  # sshd for the Windows WezTerm GUI's `wsl-mux` ssh domain; wezterm/mux.lua
  # records why not wsl.exe. Loopback-only on a non-default port, on purpose:
  # remote attach reaches it through the Cloudflare tunnel, never by widening
  # listenAddress. Client keys live
  # in the machine-local ~/.ssh/authorized_keys, never in this repo.
  # PAM stays on: pam_systemd sets XDG_RUNTIME_DIR, which `wezterm cli proxy`
  # needs to find the mux socket.
  services.openssh =
    let
      listenAddress = "127.0.0.1";
      port = 2222;
    in
    {
      enable = true;
      ports = [ port ];
      listenAddresses = [
        {
          addr = listenAddress;
          inherit port;
        }
      ];
      openFirewall = false;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [ "nixos" ];
      };
    };

  # nix-ld: run unpatched dynamic binaries on NixOS
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    stdenv.cc.cc
    zlib
    openssl
    curl
    glib
    icu
    expat
    nss
    nspr
    atk
    cups
    dbus
    libdrm
    pango
    cairo
    mesa
    libGL
    xorg.libX11
    xorg.libXcomposite
    xorg.libXdamage
    xorg.libXext
    xorg.libXfixes
    xorg.libXrandr
    xorg.libxcb
  ];

  # passt provides pasta, podman's rootless network backend (see below).
  environment.systemPackages = with pkgs; [
    passt
  ];

  # Podman: rootless container engine with docker CLI compatibility.
  # dockerCompat aliases `docker` -> podman and exposes /var/run/docker.sock.
  # dns_enabled is required for inter-container name resolution under compose.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    dockerSocket.enable = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  # Use pasta (from passt) for rootless container networking instead of the
  # slirp4netns userspace stack. Faster, IPv6-capable, and the upstream default
  # since podman 5; pinning it here keeps the choice declarative.
  virtualisation.containers.containersConf.settings.network.default_rootless_network_cmd = "pasta";

  # Automatic store garbage collection. On WSL2 the backing ext4.vhdx only ever
  # grows to its high-water mark and never shrinks on its own, so unbounded
  # /nix/store growth steadily fills the Windows host disk. A weekly sweep that
  # drops generations older than 7 days keeps that high-water mark in check.
  # (Reclaims old NixOS system generations; run `nix-collect-garbage -d` as your
  # user to also expire standalone home-manager generations.)
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  # Deduplicate identical files in /nix/store via hardlinks. Applied inline as
  # new paths are added; run `nix store optimise` once to dedupe what's already
  # there. This is what actually shrinks the live store between GC sweeps.
  nix.settings.auto-optimise-store = true;

  # Binary caches beyond cache.nixos.org. They have to be declared here: the
  # daemon ignores a substituter that ~/.config/nix/nix.conf asks for unless the
  # user is trusted or the system config lists it too. The extra- prefixed
  # spellings append at the nix.conf layer, which stays additive however nixpkgs
  # happens to contribute cache.nixos.org and its signing key.
  #
  # - cache.nixos-cuda.org: cache.nixos.org cannot host CUDA builds — the
  #   redistributables are unfree — so without this every cudaSupport derivation
  #   compiles locally from source.
  # - wezterm.cachix.org: upstream's nightly builds of the flake that flake.nix
  #   pins. They match only while that input keeps its own nixpkgs.
  # - ryoppippi.cachix.org, pi.cachix.org: Claude Code and Pi, the same two that
  #   home.nix lists in the user nix.conf.
  nix.settings.extra-substituters = [
    "https://cache.nixos-cuda.org"
    "https://wezterm.cachix.org"
    "https://ryoppippi.cachix.org"
    "https://pi.cachix.org"
  ];
  nix.settings.extra-trusted-public-keys = [
    "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
    "wezterm.cachix.org-1:kAbhjYUC9qvblTE+s7S+kl5XM1zVa4skO+E/1IDWdH0="
    "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms="
    "pi.cachix.org-1:lGeoGJaZ5ZDabuRzkcD5EBTNnDM4HJ1vqeOxlWk1Flk="
  ];

  system.stateVersion = "25.05";
}
