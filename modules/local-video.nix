{ config, pkgs, lib, ... }:

let
  # Text to video with sound for pi's make_video tool (pi/local-video), and for
  # the shell. The models are 31 GB, so they are not part of a switch:
  # `local-video fetch` gets them.
  localVideo = pkgs.writeShellApplication {
    name = "local-video";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      ffmpeg-headless
      findutils
      gawk
      gnugrep
      gnused
      jq
      systemd
      util-linux
    ];
    # The script handles its own failures; under errexit a poll that finds
    # nothing would end the run.
    bashOptions = [ ];
    text = ''
      export SD_CLI=${pkgs.stable-diffusion-cpp-cuda}/bin/sd-cli
    '' + builtins.readFile ../scripts/local-video;
  };
in
{
  # The option says that this machine has an NVIDIA GPU behind the WSL2 driver.
  # The engine shares its CUDA libraries with llama-server.
  config = lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && config.dotfiles.llamaCpp.cuda.enable) {
    home.packages = [ localVideo ];
  };
}
