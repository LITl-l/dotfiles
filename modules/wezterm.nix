{ config, pkgs, lib, inputs, ... }:

let
  cfg = config.dotfiles.wezterm;
in
{
  options.dotfiles.wezterm.mux.enable = lib.mkEnableOption
    "a wezterm-mux-server user service built from the upstream wezterm flake";

  config = lib.mkMerge [
    {
      programs.wezterm = {
        enable = lib.mkDefault true;
        enableBashIntegration = false;
        enableZshIntegration = false;
      };

      # WezTerm configuration files
      xdg.configFile."wezterm/wezterm.lua".source = ../wezterm/wezterm.lua;
      xdg.configFile."wezterm/agent_state.lua".source = ../wezterm/agent_state.lua;
      xdg.configFile."wezterm/agents.lua".source = ../wezterm/agents.lua;
      xdg.configFile."wezterm/appearance.lua".source = ../wezterm/appearance.lua;
      xdg.configFile."wezterm/domains.lua".source = ../wezterm/domains.lua;
      xdg.configFile."wezterm/fonts.lua".source = ../wezterm/fonts.lua;
      xdg.configFile."wezterm/keybindings.lua".source = ../wezterm/keybindings.lua;
      xdg.configFile."wezterm/mouse.lua".source = ../wezterm/mouse.lua;
      xdg.configFile."wezterm/mux.lua".source = ../wezterm/mux.lua;
      xdg.configFile."wezterm/mux_version.lua".source = ../wezterm/mux_version.lua;
      xdg.configFile."wezterm/performance.lua".source = ../wezterm/performance.lua;
      xdg.configFile."wezterm/platform.lua".source = ../wezterm/platform.lua;
      xdg.configFile."wezterm/port_probe.lua".source = ../wezterm/port_probe.lua;
      xdg.configFile."wezterm/sysinfo.lua".source = ../wezterm/sysinfo.lua;
      xdg.configFile."wezterm/tabline.lua".source = ../wezterm/tabline.lua;
      # tabline.lua requires this; it was missing here, so Home Manager-managed
      # machines got a config that only loaded on Windows (where WezTerm reads the
      # repo checkout directly through a symlink rather than these links).
      xdg.configFile."wezterm/tabline-theme.lua".source = ../wezterm/tabline-theme.lua;
      xdg.configFile."wezterm/theme.lua".source = ../wezterm/theme.lua;

      # Create a shell configuration file with the correct fish path
      xdg.configFile."wezterm/shell.lua".text = ''
        -- Shell configuration with Nix-managed paths
        local M = {}

        -- Fish shell path from Nix
        M.fish_path = "${pkgs.fish}/bin/fish"

        return M
      '';
    }

    (lib.mkIf cfg.mux.enable {
      # Upstream rather than nixpkgs: the Windows GUI attaches to this server and
      # refuses one whose codec differs, so it must be the commit the Windows
      # nightly was built from (pinned in flake.nix).
      programs.wezterm.package = inputs.wezterm.packages.${pkgs.stdenv.hostPlatform.system}.default;

      home.packages = [
        (pkgs.writeTextFile {
          name = "wezterm-mux-version";
          destination = "/bin/wezterm-mux-version";
          executable = true;
          text = builtins.readFile ../scripts/wezterm-mux-version;
        })
      ];

      systemd.user.services.wezterm-mux-server = {
        Unit = {
          Description = "WezTerm multiplexer server (panes that outlive the Windows GUI)";
          # A restart on switch would kill every agent running in a mux pane. A
          # stale server left running instead is caught by wezterm-mux-version,
          # which reports the binary that is actually running.
          X-RestartIfChanged = false;
        };
        Service = {
          Type = "simple";
          ExecStart = "${config.programs.wezterm.package}/bin/wezterm-mux-server";
          Restart = "on-failure";
          Environment = [ "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin" ];
        };
        Install.WantedBy = [ "default.target" ];
      };
    })
  ];
}
