{ config, pkgs, lib, ... }:

let
  # Tests stay in the repo; only the files pi loads are linked. One source for
  # all extensions, because handoff imports from its neighbours.
  piExtensions = lib.fileset.toSource {
    root = ../pi;
    fileset = lib.fileset.fileFilter (file: file.hasExt "ts" && !lib.hasSuffix ".test.ts" file.name) ../pi;
  };
  piExtensionDir = name: "${piExtensions}/${name}";

  # llama-server only runs where modules/llama-cpp.nix enables it; elsewhere
  # pi keeps the user's own default and gets no provider pointing at nothing.
  localLlama = pkgs.stdenv.hostPlatform.isLinux;
  piSettings = lib.concatStringsSep " | " ([ ''.theme = "claude-code"'' ".enableSkillCommands = true" ]
    ++ lib.optionals localLlama [ ''.defaultProvider = "local-llama"'' ''.defaultModel = "muse-glimmer-1.5-30b"'' ]);
in
{
  # Pi coding-agent compatibility defaults for users migrating from Claude Code.
  # Extensions import pi's public APIs by bare specifier, which pi's loader
  # aliases to its own entry points; assistant-insight reaches into dist/
  # internals the loader does not alias, so it still gets store paths spliced in.
  #
  # Multi-file extensions come from one source directory: pi loads an extension
  # from its resolved real path, so a per-file home.file puts index.ts alone in
  # its own store path with no ./core.ts beside it. recursive keeps the target a
  # real directory, which HM would otherwise refuse to replace with a symlink.
  home.file.".pi/agent/extensions/claude-vim.ts".source = ../pi/claude-vim.ts;
  home.file.".pi/agent/extensions/agent-compat" = { source = piExtensionDir "agent-compat"; recursive = true; };
  home.file.".pi/agent/extensions/bash-spill" = { source = piExtensionDir "bash-spill"; recursive = true; };
  home.file.".pi/agent/extensions/assistant-insight/index.ts".text = builtins.replaceStrings
    [ "@PI_NODE_MODULES@" "@PI_ASSISTANT_INSIGHT_CORE@" ]
    [ "${pkgs.pi-coding-agent}/lib/node_modules" "${../pi/assistant-insight/core.ts}" ]
    (builtins.readFile ../pi/assistant-insight/index.ts);
  home.file.".pi/agent/extensions/assistant-insight/core.ts".source = ../pi/assistant-insight/core.ts;
  home.file.".pi/agent/extensions/goal" = { source = piExtensionDir "goal"; recursive = true; };
  home.file.".pi/agent/extensions/handoff" = { source = piExtensionDir "handoff"; recursive = true; };
  home.file.".pi/agent/extensions/auto-model-router" = { source = piExtensionDir "auto-model-router"; recursive = true; };
  home.file.".pi/agent/extensions/subagents" = { source = piExtensionDir "subagents"; recursive = true; };
  home.file.".pi/agent/extensions/local-compaction" = { source = piExtensionDir "local-compaction"; recursive = true; };
  # Its command only exists where modules/local-video.nix installs it.
  home.file.".pi/agent/extensions/local-video" = lib.mkIf (localLlama && config.dotfiles.llamaCpp.cuda.enable) { source = piExtensionDir "local-video"; recursive = true; };

  # Reuse global Claude Code instructions as pi global instructions. Pi also
  # discovers project AGENTS.md/CLAUDE.md files automatically.
  home.file.".pi/agent/AGENTS.md".source = ../claude/CLAUDE.md;

  home.file.".pi/agent/themes/claude-code.json".source = ../pi/claude-code-theme.json;

  # Register crumb's context store-and-stub MCP server (stdio transport). Pi reads
  # ~/.pi/agent/mcp.json. lifecycle "lazy" means Pi only spawns the server when a
  # crumb tool is actually invoked. crumb is on PATH via home.packages and has no
  # telemetry, so no opt-out env is needed.
  #
  # rustxng gives every model web search, the local one included: pi has no
  # search tool of its own, and rustxng needs no API key or running service.
  home.file.".pi/agent/mcp.json".text = ''
    {
      "mcpServers": {
        "crumb": {
          "command": "crumb",
          "args": ["mcp"],
          "lifecycle": "lazy"
        },
        "rustxng": {
          "command": "rustxng",
          "args": ["mcp"],
          "description": "Search the web and read web pages, for current information"
        }
      }
    }
  '';

  # Keep existing pi settings/auth intact, but select the Claude Code-like theme
  # and, where llama-server runs, start on the local Muse Glimmer model.
  # defaultThinkingLevel stays user-owned: pi moves a level that local-llama
  # hides to the nearest one it offers.
  home.activation.setPiSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    settings="$HOME/.pi/agent/settings.json"

    if [ -n "''${DRY_RUN:-}" ]; then
      echo "Would update $settings with the Claude Code-like pi theme${lib.optionalString localLlama " and local-llama default model"}"
    else
      mkdir -p "$HOME/.pi/agent"

      if [ -s "$settings" ]; then
        ${pkgs.jq}/bin/jq '${piSettings}' "$settings" > "$settings.tmp"
      else
        ${pkgs.jq}/bin/jq -n '${piSettings}' > "$settings.tmp"
      fi

      mv "$settings.tmp" "$settings"
    fi
  '';

  # Pi reads context-window metadata and custom providers from models.json.
  # Two overrides are merged here so they don't race on the same file:
  #   1. Bump the OpenAI Codex GPT-5.4/GPT-5.5 context window from pi's default
  #      272K to the experimental 1M-token window.
  #   2. Register a `local-llama` provider that points at the llama-server user
  #      service (see modules/llama-cpp.nix) serving the Muse Glimmer 1.5 30B models
  #      as an OpenAI-compatible endpoint on 127.0.0.1:8080, on hosts that run it.
  # Existing custom providers or model settings are preserved.
  home.activation.setPiCodexContextWindow = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        models="$HOME/.pi/agent/models.json"

        if [ -n "''${DRY_RUN:-}" ]; then
          echo "Would update $models with 1M OpenAI Codex context-window overrides and local-llama provider"
        else
          mkdir -p "$HOME/.pi/agent"

          MODELS_PATH="$models" LOCAL_LLAMA=${if localLlama then "1" else "0"} ${pkgs.nodejs}/bin/node --input-type=module <<'NODE'
    import { existsSync, readFileSync, writeFileSync } from "node:fs";

    const modelsPath = process.env.MODELS_PATH;

    function stripJsonComments(input) {
      return input
        .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, (match) => match[0] === '"' ? match : "")
        .replace(/"(?:\\.|[^"\\])*"|,(\s*[}\]])/g, (match, tail) => tail ?? (match[0] === '"' ? match : ""));
    }

    let config = {};
    if (existsSync(modelsPath) && readFileSync(modelsPath, "utf8").trim().length > 0) {
      config = JSON.parse(stripJsonComments(readFileSync(modelsPath, "utf8")));
    }

    if (config === null || typeof config !== "object" || Array.isArray(config)) {
      config = {};
    }
    if (config.providers === null || typeof config.providers !== "object" || Array.isArray(config.providers)) {
      config.providers = {};
    }
    if (config.providers["openai-codex"] === null || typeof config.providers["openai-codex"] !== "object" || Array.isArray(config.providers["openai-codex"])) {
      config.providers["openai-codex"] = {};
    }

    const codex = config.providers["openai-codex"];
    if (codex.modelOverrides === null || typeof codex.modelOverrides !== "object" || Array.isArray(codex.modelOverrides)) {
      codex.modelOverrides = {};
    }

    for (const modelId of ["gpt-5.4", "gpt-5.5"]) {
      const current = codex.modelOverrides[modelId];
      codex.modelOverrides[modelId] = {
        ...(current && typeof current === "object" && !Array.isArray(current) ? current : {}),
        contextWindow: 1000000,
      };
    }

    // Nix owns the Muse Glimmer entries, so they are rewritten whole; the Bonsai
    // entries are dropped because llama-server no longer serves them.
    // Other models a user added to local-llama are kept.
    const museGlimmer = {
      id: "muse-glimmer-1.5-30b",
      name: "Muse Glimmer 1.5 30B (local)",
      reasoning: true,
      // The chat template raises an error for minimal and max. It has no off
      // switch either: a request without an effort is answered at xhigh, so pi
      // must not offer off.
      thinkingLevelMap: { off: null, minimal: null, low: "low", medium: "medium", high: "high", xhigh: "xhigh" },
      input: ["text"],
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
      contextWindow: 131072,
      // At xhigh the thinking alone can pass 16K, which ends the run without an
      // answer. 32K still fits between the point where pi/handoff moves work to
      // a new session (80K) and pi's compaction (115K).
      maxTokens: 32768,
      compat: {
        supportsStore: false,
        supportsDeveloperRole: false,
        supportsReasoningEffort: false,
        supportsUsageInStreaming: true,
        supportsStrictMode: false,
        maxTokensField: "max_tokens",
        thinkingFormat: "chat-template",
        chatTemplateKwargs: { reasoning_effort: { $var: "thinking.effort" } },
      },
    };
    const museGlimmerModels = [
      museGlimmer,
      { ...museGlimmer, id: "muse-glimmer-1.5-30b-uncensored", name: "Muse Glimmer 1.5 30B Uncensored (local)" },
    ];
    const droppedIds = ["bonsai-27b", "bonsai-2.5-27b", "bonsai-2.5-27b-uncensored"];
    const ownedIds = new Set([...droppedIds, ...museGlimmerModels.map((m) => m.id)]);
    if (process.env.LOCAL_LLAMA === "1") {
      const existingLocal = config.providers["local-llama"];
      const localBase = (existingLocal && typeof existingLocal === "object" && !Array.isArray(existingLocal)) ? existingLocal : {};
      const existingModels = Array.isArray(localBase.models) ? localBase.models : [];
      const otherModels = existingModels.filter((m) => !(m && typeof m === "object" && ownedIds.has(m.id)));
      config.providers["local-llama"] = {
        ...localBase,
        api: "openai-completions",
        apiKey: "local",
        baseUrl: "http://127.0.0.1:8080/v1",
        models: [...otherModels, ...museGlimmerModels],
      };
    }

    writeFileSync(modelsPath + ".tmp", JSON.stringify(config, null, 2) + "\n");
    NODE

          mv "$models.tmp" "$models"
        fi
  '';

  # Extra insert-mode navigation that mirrors pi's documented Vim example.
  home.file.".pi/agent/keybindings.json".text = ''
    {
      "tui.editor.cursorUp": ["up", "alt+k"],
      "tui.editor.cursorDown": ["down", "alt+j"],
      "tui.editor.cursorLeft": ["left", "alt+h"],
      "tui.editor.cursorRight": ["right", "alt+l"],
      "tui.editor.cursorWordLeft": ["alt+left", "alt+b"],
      "tui.editor.cursorWordRight": ["alt+right", "alt+w"],
      "tui.input.newLine": ["shift+enter", "ctrl+j"]
    }
  '';
}
