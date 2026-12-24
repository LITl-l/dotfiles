{ config, pkgs, lib, ... }:

let
  cfg = config.dotfiles.llamaCpp;

  # Prism ML Bonsai 2.5 27B ternary quant, and an abliterated edit of it.
  # llama-server lazily downloads a GGUF into the Hugging Face cache on first
  # load and reuses it thereafter, so we don't need Nix-managed weights
  # derivations.
  #
  # The files are named rather than picked by quant tag: the repos carry several
  # variants of each quant, and only PrismML's fork runs the P* ones on CUDA.
  #
  # modules/pi.nix advertises these ids to pi; change both together.
  modelsPreset = pkgs.writeText "llama-models.ini" (lib.generators.toINI { } {
    "bonsai-2.5-27b" = {
      hf-repo = "prism-ml/Ternary-Bonsai-2.5-27B-gguf";
      hf-file = "Ternary-Bonsai-2.5-27B-${engine.quant}.gguf";
      # Pi's default model: load it at boot, not on pi's first request.
      load-on-startup = true;
    };
    "bonsai-2.5-27b-uncensored" = {
      hf-repo = "OS-Software/Ternary-Bonsai-2.5-27B-Uncensored-Heretic-GGUF";
      hf-file = "Ternary-Bonsai-2.5-27B-Uncensored-Heretic-${engine.quant}.gguf";
    };
  });
  host = "127.0.0.1";
  port = 8080;
  # modules/pi.nix advertises this window to pi; change both together.
  # 128K is what a 16 GB card holds: about 15.5 GB in use after a long prompt.
  # Once the Windows desktop alone holds about 2.1 GB, some 0.3 GB spills into
  # shared memory, with no slowdown seen. A game competes for the same VRAM and
  # GPU; what --fit does then is untested.
  contextSize = 131072;
  # The CPU build prefilled pi's ~11K-token first request at ~12 tok/s, about
  # 16 minutes before the first token. CUDA is still opt-in: elsewhere it would
  # put the CUDA libraries in the closure of a machine with no GPU to use them.
  engine =
    if cfg.cuda.enable then {
      # PrismML's fork, because upstream has no CUDA kernels for PTQ1_0. With
      # the MTP draft head it generates 1.5-2.5x as fast as Q2_0 on upstream.
      # Return to pkgs.llama-cpp with cudaSupport once nixpkgs ships
      # https://github.com/ggml-org/llama.cpp/pull/29676 (open as of 2026-12-24).
      package = pkgs.callPackage ../pkgs/llama-cpp-prism.nix { };
      quant = "PTQ1_0-mtp";
      flags = [
        "--spec-type draft-mtp"
        "--spec-draft-n-min 0"
        "--spec-draft-n-max 3"
        "--spec-draft-p-min 0.1"
      ];
    } else {
      package = pkgs.llama-cpp;
      # Needs upstream llama.cpp >= b11556; older builds load it and emit garbage.
      quant = "Q2_0";
      flags = [ ];
    };
in
{
  options.dotfiles.llamaCpp.cuda.enable = lib.mkEnableOption
    "PrismML's CUDA llama.cpp build for llama-server, loading libcuda from the WSL2 driver";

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
      ExecStart = lib.concatStringsSep " " ([
        "${engine.package}/bin/llama-server"
        "--models-preset ${modelsPreset}"
        # Each model needs about 14 GB of VRAM at this context, so a second one
        # cannot sit beside the first; switching unloads the old one instead.
        "--models-max 1"
        "--no-mmproj"
        "--host ${host}"
        "--port ${toString port}"
        # Router mode can download and delete models over HTTP. Under the default
        # origin policy (*) any web page open in a browser could drive that.
        "--cors-origins localhost"
        # -c 0 means the model's 262K maximum, whose KV cache cannot sit
        # beside the weights in the 16 GB of VRAM. One slot so pi gets the
        # whole window instead of a 1/N share.
        "-c ${toString contextSize}"
        "-np 1"
        "--jinja"
        # No -ngl: the default --fit offloads every layer when VRAM allows
        # and can fall back to a partial offload, where a pinned -ngl would
        # fail to load.
        # q8_0 KV halves the cache for ~1.5% prefill. At 128K it still takes
        # 4352 MiB, plus 512 MiB for the MTP draft head. A quantized V cache
        # requires flash attention.
        "-fa on"
        "--cache-type-k q8_0"
        "--cache-type-v q8_0"
        # PrismML's thinking-mode sampling. llama.cpp's own min_p default is
        # 0.05, so it has to be zeroed explicitly.
        "--temp 1.0"
        "--top-p 0.95"
        "--top-k 20"
        "--min-p 0"
      ] ++ engine.flags);
      Environment = lib.mkIf cfg.cuda.enable [
        # WSL2 exposes the Windows NVIDIA driver's libcuda here, which is on no
        # default search path. Without it the CUDA backend does not load and the
        # model runs on the CPU.
        "LD_LIBRARY_PATH=/usr/lib/wsl/lib"
        # Not a secret: it stands in for the 403 upstream gives a foreign
        # origin, where the fork only omits the CORS header and still serves the
        # request. A web page cannot send Authorization without a preflight, and
        # that missing header makes the browser refuse it. Not --api-key: the
        # router strips that from its per-model children, which would then serve
        # inference without a key on a random loopback port. Goes away with the
        # fork. modules/pi.nix sends this key; change both together.
        "LLAMA_API_KEY=local"
      ];
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
