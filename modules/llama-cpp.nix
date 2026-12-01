{ pkgs, lib, ... }:

let
  # Prism ML Bonsai 2.5 27B ternary quant. llama-server's -hf flag lazily
  # downloads the GGUF into the Hugging Face cache on first launch and reuses
  # it thereafter, so we don't need a Nix-managed weights derivation.
  #
  # The file is named rather than picked by quant tag: the repo also carries
  # Q2_0-mtp, PQ2_0 and PTQ1_0 variants, and the P* ones only load in
  # PrismML's llama.cpp fork. Plain Q2_0 needs upstream llama.cpp >= b11556;
  # older builds load it and emit garbage.
  hfRepo = "prism-ml/Ternary-Bonsai-2.5-27B-gguf";
  hfFile = "Ternary-Bonsai-2.5-27B-Q2_0.gguf";
  host = "127.0.0.1";
  port = 8080;
  # modules/pi.nix advertises this id and window to pi; change both together.
  alias = "bonsai-2.5-27b";
  contextSize = 65536;
in
{
  # Local Bonsai 2.5 27B inference exposed as an OpenAI-compatible endpoint at
  # http://127.0.0.1:8080/v1. Pi's local-llama provider (see modules/pi.nix)
  # points at this service. Linux only: macOS has no systemd user session,
  # and modules/pi.nix keeps pi's default provider there for the same reason.
  systemd.user.services.llama-server = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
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
        "${pkgs.llama-cpp}/bin/llama-server"
        "--hf-repo ${hfRepo}"
        "--hf-file ${hfFile}"
        "--no-mmproj"
        "--host ${host}"
        "--port ${toString port}"
        # -c 0 means the model's 262K maximum, which this 19 GB WSL host
        # cannot hold beside the 7.6 GB weights. One slot so pi gets the
        # whole window instead of a 1/N share.
        "-c ${toString contextSize}"
        "-np 1"
        "--jinja"
        # PrismML's thinking-mode sampling. llama.cpp's own min_p default is
        # 0.05, so it has to be zeroed explicitly.
        "--temp 1.0"
        "--top-p 0.95"
        "--top-k 20"
        "--min-p 0"
        "--alias ${alias}"
      ];
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
