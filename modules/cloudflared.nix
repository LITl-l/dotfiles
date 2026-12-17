{ config, pkgs, lib, ... }:

let
  cfg = config.dotfiles.cloudflared;
  envDir = config.xdg.configHome + "/cloudflared";

  unit = { description, envFile, args }: {
    Unit = {
      Description = description;
      # The env file is the role switch as well as the secret: a machine runs
      # this unit only where it was placed, so no per-role target or option is
      # needed, and a machine without it shows the unit as skipped, not failed.
      ConditionPathExists = envFile;
    };
    Service = {
      Type = "simple";
      EnvironmentFile = envFile;
      ExecStart = "${pkgs.cloudflared}/bin/cloudflared ${args}";
      Restart = "on-failure";
      RestartSec = 10;
    };
    Install.WantedBy = [ "default.target" ];
  };
in
{
  options.dotfiles.cloudflared.enable = lib.mkEnableOption
    "cloudflared tunnel (server) and access (client) user services, each gated by its env file";

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.cloudflared ];

    systemd.user.services.cloudflared-tunnel = unit {
      description = "Cloudflare Tunnel exposing the loopback sshd (home machine)";
      envFile = envDir + "/tunnel.env";
      # --metrics pinned to 127.0.0.1: the default localhost:20241 can bind ::1.
      args = "tunnel --no-autoupdate --metrics 127.0.0.1:0 run";
    };

    systemd.user.services.cloudflared-access = unit {
      description = "Cloudflare Access TCP client listener for the home sshd (laptop)";
      envFile = envDir + "/client.env";
      args = "access tcp --url 127.0.0.1:2223";
    };
  };
}
