{ config, pkgs, lib, ... }:

let
  cfg = config.dotfiles.llamaCpp;

  # Prism ML Bonsai 2.5 27B ternary quant, and an abliterated edit of it.
  # llama-server lazily downloads a GGUF into the Hugging Face cache on first
  # load and reuses it thereafter, so we don't need Nix-managed weights
  # derivations.
  #
  # The files are named rather than picked by quant tag: the repos also carry
  # Q2_0-mtp, PQ2_0 and PTQ1_0 variants, and the P* ones only load in
  # PrismML's llama.cpp fork. Plain Q2_0 needs upstream llama.cpp >= b11556;
  # older builds load it and emit garbage.
  #
  # modules/pi.nix advertises these ids to pi; change both together.
  modelsPreset = pkgs.writeText "llama-models.ini" (lib.generators.toINI { } {
    "bonsai-2.5-27b" = {
      hf-repo = "prism-ml/Ternary-Bonsai-2.5-27B-gguf";
      hf-file = "Ternary-Bonsai-2.5-27B-Q2_0.gguf";
      # Pi's default model: load it at boot, not on pi's first request.
      load-on-startup = true;
    };
    "bonsai-2.5-27b-uncensored" = {
      hf-repo = "OS-Software/Ternary-Bonsai-2.5-27B-Uncensored-Heretic-GGUF";
      hf-file = "Ternary-Bonsai-2.5-27B-Uncensored-Heretic-Q2_0.gguf";
    };
  });
  host = "127.0.0.1";
  port = 8080;
  # modules/pi.nix advertises this window to pi; change both together.
  contextSize = 65536;
  # The CPU build prefilled pi's ~11K-token first request at ~12 tok/s, about
  # 16 minutes before the first token. The CUDA build substitutes from
  # cache.nixos-cuda.org (nixos/configuration.nix) instead of compiling, but
  # only on a host that opts in: elsewhere it would put the CUDA toolkit in the
  # closure of a machine with no GPU to use it.
  llamaCpp = if cfg.cuda.enable then pkgs.llama-cpp.override { cudaSupport = true; } else pkgs.llama-cpp;
in
{
  options.dotfiles.llamaCpp.cuda.enable = lib.mkEnableOption
    "the CUDA llama.cpp build for llama-server, loading libcuda from the WSL2 driver";

  # Local Bonsai 2.5 27B inference exposed as an OpenAI-compatible endpoint at
  # http://127.0.0.1:8080/v1. Pi's local-llama provider (see modules/pi.nix)
  # points at this service. Linux only: macOS has no systemd user session,
  # and modules/pi.nix keeps pi's default provider there for the same reason.
  config.systemd.user.services.llama-server = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "llama.cpp OpenAI-compatible server (Bonsai 2.5 27B)";
      Documentation = [
        "https://github.com/ggml-org/llama.cpp"
        "https://docs.prismml.com/models/bonsai-2-5-27b"
      ];
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };

    Service = {
      Type = "simple";
      ExecStart = lib.concatStringsSep " " [
        "${llamaCpp}/bin/llama-server"
        "--models-preset ${modelsPreset}"
        # Each model needs about 10 GB of VRAM, so a second one cannot sit
        # beside the first; switching unloads the old one instead.
        "--models-max 1"
        "--no-mmproj"
        "--host ${host}"
        "--port ${toString port}"
        # Router mode can download and delete models over HTTP. Under the default
        # origin policy (*) any web page open in a browser could drive that.
        "--cors-origins localhost"
        # -c 0 means the model's 262K maximum, whose KV cache cannot sit
        # beside the 7 GB weights in the 16 GB of VRAM. One slot so pi gets the
        # whole window instead of a 1/N share.
        "-c ${toString contextSize}"
        "-np 1"
        "--jinja"
        # No -ngl: the default --fit offloads every layer when VRAM allows
        # and falls back to a partial offload when the Windows desktop holds
        # more of the shared GPU, where a pinned -ngl would fail to load.
        # q8_0 KV halves the cache (64K: 2.2 GB, not 4.4) for ~1.5% prefill;
        # a quantized V cache requires flash attention.
        "-fa on"
        "--cache-type-k q8_0"
        "--cache-type-v q8_0"
        # PrismML's thinking-mode sampling. llama.cpp's own min_p default is
        # 0.05, so it has to be zeroed explicitly.
        "--temp 1.0"
        "--top-p 0.95"
        "--top-k 20"
        "--min-p 0"
      ];
      # WSL2 exposes the Windows NVIDIA driver's libcuda here, not in
      # /run/opengl-driver/lib where nixpkgs' CUDA builds look for it.
      # Without it the CUDA backend finds no device and runs on the CPU.
      Environment = lib.mkIf cfg.cuda.enable [ "LD_LIBRARY_PATH=/usr/lib/wsl/lib" ];
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
