{ config, pkgs, lib, ... }:

let
  cfg = config.dotfiles.wslKeepalive;
  wslExe = "/mnt/c/Windows/System32/wsl.exe";
in
{
  options.dotfiles.wslKeepalive = {
    enable = lib.mkEnableOption
      "a user service that holds one wsl.exe session open so the WSL VM stays up";

    distro = lib.mkOption {
      type = lib.types.str;
      default = "NixOS";
      # An option, not $WSL_DISTRO_NAME: nothing shows that variable reaches the
      # systemd user manager's environment, and %E is $XDG_CONFIG_HOME there.
      description = "WSL distribution name passed to `wsl.exe -d`.";
    };
  };

  config = lib.mkIf cfg.enable {
    # WSL powers the VM off ~15 s after its last wsl.exe session ends, whatever
    # user services are running, which would take the home mux and the tunnel
    # with it. This unit is that session. Linger=no is fine: the session it
    # holds keeps the user manager alive too.
    systemd.user.services.wsl-keepalive = {
      Unit = {
        Description = "Hold a wsl.exe session open so WSL does not power off";
        # No-op on a host that is not WSL.
        ConditionPathExists = wslExe;
      };
      Service = {
        Type = "simple";
        # Absolute paths: the user manager's PATH has neither coreutils nor wsl.exe.
        ExecStart = "${wslExe} -d ${cfg.distro} --exec ${pkgs.coreutils}/bin/sleep infinity";
        # A killed wsl.exe comes back, but never in a tight loop.
        Restart = "always";
        RestartSec = 10;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
