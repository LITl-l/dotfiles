{ lib, writeShellScriptBin, jq, nix, home-manager }:

writeShellScriptBin "nix-manager" ''
  set -euo pipefail

  # Colors for output
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  NC='\033[0m' # No Color

  # Default values
  DOTFILES_PATH="''${HOME}/.config/dotfiles"
  ACTION=""
  FLAKE_UPDATE=false
  # auto: decide from GPU detection; on/off: --cuda / --no-cuda
  CUDA_MODE="auto"

  # Function to print colored messages
  print_info() {
      echo -e "''${BLUE}ℹ''${NC} $1"
  }

  print_success() {
      echo -e "''${GREEN}✓''${NC} $1"
  }

  print_error() {
      echo -e "''${RED}✗''${NC} $1"
  }

  print_warning() {
      echo -e "''${YELLOW}⚠''${NC} $1"
  }

  # Function to detect the current user and system. The flake has only
  # user@linux, user@wsl, nixos@wsl and user@darwin, so the login name matters
  # only to tell the NixOS-WSL user apart.
  detect_configuration() {
      local username system
      username=$(whoami)
      system=$(uname -s)

      if [[ "$system" == "Linux" ]]; then
          if grep -qi microsoft /proc/version 2>/dev/null; then
              if [[ "$username" == "nixos" ]]; then
                  echo "nixos@wsl"
              else
                  echo "user@wsl"
              fi
          else
              echo "user@linux"
          fi
      elif [[ "$system" == "Darwin" ]]; then
          echo "user@darwin"
      else
          print_error "Unsupported system: $system" >&2
          exit 1
      fi
  }

  # Whether this machine has an NVIDIA GPU that the CUDA llama.cpp build can use.
  # nvidia-smi is authoritative when present; on WSL2 it is not on PATH but in
  # /usr/lib/wsl/lib next to libcuda, which the Windows driver puts there.
  detect_nvidia_gpu() {
      local smi out
      for smi in nvidia-smi /usr/lib/wsl/lib/nvidia-smi; do
          if command -v "$smi" >/dev/null 2>&1; then
              # Captured, not piped into grep -q: under pipefail an early grep
              # exit can SIGPIPE nvidia-smi and read as "no GPU".
              out=$("$smi" -L 2>/dev/null) || return 1
              grep -q '^GPU ' <<<"$out"
              return
          fi
      done
      # No nvidia-smi: fall back to the driver's own traces.
      if [[ -e /dev/dxg && -e /usr/lib/wsl/lib/libcuda.so.1 ]]; then
          return 0
      fi
      # A glob, not compgen: the non-interactive bash this script runs under
      # has no compgen builtin.
      local gpu
      for gpu in /proc/driver/nvidia/gpus/*; do
          [[ -e "$gpu" ]] && return 0
      done
      return 1
  }

  # Run before anything that fetches: decide whether CUDA builds are wanted.
  # Sets HAS_GPU to true or false.
  resolve_gpu() {
      case "$CUDA_MODE" in
          on)  HAS_GPU=true;  print_info "CUDA forced on (--cuda)" ;;
          off) HAS_GPU=false; print_info "CUDA forced off (--no-cuda)" ;;
          *)
              if detect_nvidia_gpu; then
                  HAS_GPU=true
                  print_info "NVIDIA GPU detected"
              else
                  HAS_GPU=false
                  print_info "No NVIDIA GPU detected"
              fi
              ;;
      esac
  }

  # Whether the flake defines this home configuration.
  config_exists() {
      local name=$1
      [[ "$(${nix}/bin/nix eval "''${DOTFILES_PATH}#homeConfigurations" \
          --apply "c: builtins.hasAttr \"''${name}\" c" 2>/dev/null)" == "true" ]]
  }

  # A configuration that enables the CUDA build has a "<name>-cpu" sibling
  # without it (flake.nix). On a machine with no GPU, switch to the sibling so
  # the CUDA toolkit and cache.nixos-cuda.org are never fetched.
  select_gpu_configuration() {
      local name=$1
      if [[ "$HAS_GPU" == "false" && "$name" != *-cpu ]] && config_exists "''${name}-cpu"; then
          print_warning "Using ''${name}-cpu to skip the CUDA build" >&2
          echo "''${name}-cpu"
      else
          echo "$name"
      fi
  }

  # Function to show usage
  usage() {
      cat << EOF
  Usage: nix-manager [COMMAND] [OPTIONS]

  A unified script to manage Nix home-manager configurations.

  COMMANDS:
      rebuild, switch     Rebuild and switch to the new configuration
      build               Build the activation package into ./result, no switch
      update              Update flake inputs and rebuild
      clean               Run garbage collection
      list                List available configurations
      help                Show this help message

  OPTIONS:
      -p, --path PATH     Path to dotfiles (default: ~/.config/dotfiles)
      -c, --config NAME   Specify configuration name (auto-detected if not provided)
      --cuda              Keep the CUDA build even if no GPU is detected
      --no-cuda           Skip the CUDA build even if a GPU is detected
      -h, --help          Show this help message

  EXAMPLES:
      nix-manager rebuild                    # Auto-detect config and rebuild
      nix-manager update                     # Update flake and rebuild
      nix-manager rebuild -c user@wsl        # Use specific configuration
      nix-manager clean                      # Clean old generations

  CONFIGURATIONS:
      The script auto-detects your configuration based on username and system:
      - user@linux   : Generic Linux
      - user@wsl     : WSL2 (non-NixOS)
      - nixos@wsl    : NixOS on WSL2 (CUDA llama.cpp)
      - nixos@wsl-cpu: NixOS on WSL2 without an NVIDIA GPU
      - user@darwin  : macOS

  GPU:
      Before updating or rebuilding, the script checks for an NVIDIA GPU
      (nvidia-smi, including /usr/lib/wsl/lib on WSL2). Without one, a
      configuration that has a "<name>-cpu" variant (nixos@wsl) is switched
      to that variant, so no CUDA packages are fetched.

  EOF
  }

  # Function to list available configurations
  list_configurations() {
      print_info "Available home-manager configurations in flake:"
      echo ""

      if [[ -f "''${DOTFILES_PATH}/flake.nix" ]]; then
          ${nix}/bin/nix eval "''${DOTFILES_PATH}#homeConfigurations" --apply builtins.attrNames --json 2>/dev/null | \
              ${jq}/bin/jq -r '.[]' | \
              while read -r config; do
                  echo "  • ''${config}"
              done
      else
          print_error "flake.nix not found at ''${DOTFILES_PATH}"
          exit 1
      fi
  }

  # Function to update flake
  update_flake() {
      print_info "Updating flake inputs..."

      if ! ${nix}/bin/nix flake update --flake "''${DOTFILES_PATH}"; then
          print_error "Failed to update flake"
          exit 1
      fi

      print_success "Flake updated successfully"
  }

  # Build the activation package only (./result), for CI and dry runs
  build_config() {
      local config_name=$1

      print_info "Building home-manager configuration: ''${config_name}"
      if ! config_exists "$config_name"; then
          print_error "Configuration ''${config_name} not found in flake"
          exit 1
      fi
      ${nix}/bin/nix build "''${DOTFILES_PATH}#homeConfigurations.\"''${config_name}\".activationPackage" \
          --print-build-logs
      print_success "Built: $(readlink -f result)"
  }

  # Function to rebuild home-manager configuration
  rebuild_config() {
      local config_name=$1

      print_info "Rebuilding home-manager configuration: ''${config_name}"
      print_info "Using flake path: ''${DOTFILES_PATH}"

      # Check if flake.nix exists
      if [[ ! -f "''${DOTFILES_PATH}/flake.nix" ]]; then
          print_error "flake.nix not found at ''${DOTFILES_PATH}"
          exit 1
      fi

      # Check if configuration exists in flake
      if ! config_exists "$config_name"; then
          print_error "Configuration ''${config_name} not found in flake"
          print_warning "Run 'nix-manager list' to see available configurations"
          exit 1
      fi

      # Run home-manager switch
      print_info "Running home-manager switch..."
      if ${home-manager}/bin/home-manager switch --flake "''${DOTFILES_PATH}#''${config_name}"; then
          print_success "Home-manager configuration applied successfully!"
      else
          print_error "Failed to apply home-manager configuration"
          exit 1
      fi
  }

  # Function to run garbage collection
  clean_system() {
      print_info "Running Nix garbage collection..."

      if ${nix}/bin/nix-collect-garbage -d; then
          print_success "Garbage collection completed"
      else
          print_error "Garbage collection failed"
          exit 1
      fi
  }

  # Parse command line arguments
  CONFIG_NAME=""

  if [[ $# -eq 0 ]]; then
      usage
      exit 0
  fi

  # Parse command
  case "$1" in
      rebuild|switch)
          ACTION="rebuild"
          shift
          ;;
      build)
          ACTION="build"
          shift
          ;;
      update)
          ACTION="update"
          FLAKE_UPDATE=true
          shift
          ;;
      clean)
          ACTION="clean"
          shift
          ;;
      list)
          ACTION="list"
          shift
          ;;
      help|-h|--help)
          usage
          exit 0
          ;;
      *)
          print_error "Unknown command: $1"
          echo ""
          usage
          exit 1
          ;;
  esac

  # Parse options
  while [[ $# -gt 0 ]]; do
      case "$1" in
          -p|--path)
              DOTFILES_PATH="$2"
              shift 2
              ;;
          -c|--config)
              CONFIG_NAME="$2"
              shift 2
              ;;
          --cuda)
              CUDA_MODE="on"
              shift
              ;;
          --no-cuda)
              CUDA_MODE="off"
              shift
              ;;
          -h|--help)
              usage
              exit 0
              ;;
          *)
              print_error "Unknown option: $1"
              echo ""
              usage
              exit 1
              ;;
      esac
  done

  # Execute action
  case "$ACTION" in
      list)
          list_configurations
          ;;
      clean)
          clean_system
          ;;
      rebuild|update|build)
          # GPU first: it decides which configuration gets fetched and built.
          resolve_gpu

          # Auto-detect configuration if not specified
          if [[ -z "$CONFIG_NAME" ]]; then
              CONFIG_NAME=$(detect_configuration)
              print_info "Auto-detected configuration: ''${CONFIG_NAME}"
          fi

          # Update flake if requested
          if [[ "$FLAKE_UPDATE" == "true" ]]; then
              update_flake
          fi

          CONFIG_NAME=$(select_gpu_configuration "$CONFIG_NAME")

          if [[ "$ACTION" == "build" ]]; then
              build_config "$CONFIG_NAME"
          else
              rebuild_config "$CONFIG_NAME"
          fi
          ;;
  esac
''
