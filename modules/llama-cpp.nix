{ config, pkgs, lib, ... }:

let
  cfg = config.dotfiles.llamaCpp;

  # Muse Glimmer 1.5 30B at 3.24 bits per weight, and an abliterated edit of it
  # calibrated on Japanese and English.
  # llama-server lazily downloads a GGUF into the Hugging Face cache on first
  # load and reuses it thereafter, so we don't need Nix-managed weights
  # derivations.
  #
  # The files are named rather than picked by quant tag, so that another build
  # with the same tag cannot take their place.
  #
  # modules/pi.nix advertises these ids to pi; change both together.
  modelsPreset = pkgs.writeText "llama-models.ini" (lib.generators.toINI { } {
    "muse-glimmer-1.5-30b" = {
      hf-repo = "ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF";
      hf-file = "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_S.gguf";
    };
    "muse-glimmer-1.5-30b-uncensored" = {
      hf-repo = "uep1up/Muse-Glimmer-1.5-30B-JA-EN-Abliterated-GGUF";
      hf-file = "Muse-Glimmer-1.5-30B-JA-EN-Abliterated-GSQ-RCO-IQ3_S.gguf";
    };
  });
  host = "127.0.0.1";
  port = 8080;
  # modules/pi.nix advertises this window to pi; change both together.
  # After a 128K prompt a model holds about 12.3 GB of VRAM, which leaves room
  # for the Windows desktop (up to about 2.1 GB) on a 16 GB card. The DFlash
  # draft model would take 2 GB more: with the desktop at its largest that fills
  # the card, and generation then slows to a crawl.
  contextSize = 131072;
  # The CPU build prefills pi's ~8K-token first request at ~6 tok/s, about 23
  # minutes before the first token. CUDA is still opt-in: elsewhere it would
  # put the CUDA libraries in the closure of a machine with no GPU to use them.
  #
  # nixpkgs' own build rather than upstream's release archive: the binary cache
  # that nixos/configuration.nix trusts has it, so it is not compiled here.
  package = if cfg.cuda.enable then pkgs.llama-cpp.override { cudaSupport = true; } else pkgs.llama-cpp;
in
{
  options.dotfiles.llamaCpp.cuda.enable = lib.mkEnableOption
    "the CUDA build of llama.cpp for llama-server, loading libcuda from the WSL2 driver";

  # Local Muse Glimmer 1.5 30B inference exposed as an OpenAI-compatible endpoint at
  # http://127.0.0.1:8080/v1. Pi's local-llama provider (see modules/pi.nix)
  # points at this service. Linux only: macOS has no systemd user session,
  # and modules/pi.nix keeps pi's default provider there for the same reason.
  config.systemd.user.services.llama-server = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "llama.cpp OpenAI-compatible server (Muse Glimmer 1.5 30B)";
      Documentation = [
        "https://github.com/ggml-org/llama.cpp"
        "https://huggingface.co/ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF"
      ];
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };

    Service = {
      Type = "simple";
      ExecStart = lib.concatStringsSep " " [
        "${package}/bin/llama-server"
        "--models-preset ${modelsPreset}"
        # Each model needs about 12 GB of VRAM at this context, so a second one
        # cannot sit beside the first; switching unloads the old one instead.
        "--models-max 1"
        # Free the VRAM when pi is idle: the card goes from 12.5 to 0.7 GB in use. The next
        # request loads the model again and re-reads the conversation, about 24 s at
        # 38K tokens, so this must outlast the pauses within a session.
        "--sleep-idle-seconds 600"
        "--no-mmproj"
        "--host ${host}"
        "--port ${toString port}"
        # Router mode can download and delete models over HTTP. Under the default
        # origin policy (*) any web page open in a browser could drive that.
        "--cors-origins localhost"
        # -c 0 means the model's 1M maximum, whose KV cache cannot sit
        # beside the weights in the 16 GB of VRAM. One slot so pi gets the
        # whole window instead of a 1/N share.
        "-c ${toString contextSize}"
        "-np 1"
        "--jinja"
        # No -ngl: the default --fit offloads every layer when VRAM allows
        # and can fall back to a partial offload, where a pinned -ngl would
        # fail to load.
        # q8_0 halves the KV cache, which saves about 0.8 GB at 128K. A quantized
        # V cache requires flash attention.
        "-fa on"
        "--cache-type-k q8_0"
        "--cache-type-v q8_0"
        # The model's recommended sampling. llama.cpp's own min_p default is
        # 0.05, so it has to be zeroed explicitly.
        "--temp 1.0"
        "--top-p 0.95"
        "--top-k 64"
        "--min-p 0"
      ];
      Environment = lib.mkIf cfg.cuda.enable [
        # WSL2 exposes the Windows NVIDIA driver's libcuda here, which is on no
        # default search path. Without it the CUDA backend does not load and the
        # model runs on the CPU.
        "LD_LIBRARY_PATH=/usr/lib/wsl/lib"
      ];
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
