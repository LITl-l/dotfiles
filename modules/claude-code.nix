{ config, pkgs, lib, ... }:

let
  dotfilesPath = "/home/nixos/.config/dotfiles";
  dotfilesClaudePath = "${dotfilesPath}/claude";
  mkSymlink = config.lib.file.mkOutOfStoreSymlink;
in
{
  # Config Claude Code only READS. home.file's out-of-store symlink is right for
  # these: an edit in the repo is live without a rebuild, and nothing ever writes
  # back through the link. Config Claude Code WRITES cannot use this -- see
  # linkClaudeWritableConfig below.
  home.file.".claude/stop-hook-git-check.sh".source = mkSymlink "${dotfilesClaudePath}/stop-hook-git-check.sh";
  home.file.".claude/stop-phrase-guard.sh".source = mkSymlink "${dotfilesClaudePath}/stop-phrase-guard.sh";
  home.file.".claude/wsl-clipboard-image-hook.sh".source = mkSymlink "${dotfilesClaudePath}/wsl-clipboard-image-hook.sh";
  home.file.".claude/ast-grep-nudge-hook.sh".source = mkSymlink "${dotfilesClaudePath}/ast-grep-nudge-hook.sh";
  home.file.".claude/gh-api-write-guard.sh".source = mkSymlink "${dotfilesClaudePath}/gh-api-write-guard.sh";
  home.file.".claude/blocking-wait-nudge.sh".source = mkSymlink "${dotfilesClaudePath}/blocking-wait-nudge.sh";
  home.file.".claude/pipeline-status-guard.sh".source = mkSymlink "${dotfilesClaudePath}/pipeline-status-guard.sh";
  home.file.".claude/full-suite-nudge.sh".source = mkSymlink "${dotfilesClaudePath}/full-suite-nudge.sh";
  home.file.".claude/wezterm-agent-state.sh".source = mkSymlink "${dotfilesClaudePath}/wezterm-agent-state.sh";

  # Meta-agent orchestration: the orchestrator agent definition and the worker spec
  # template it fills in. `--agent meta` constrains the TOP-LEVEL session (verified), so
  # the orchestrator has no Edit/Write and cannot drift into implementing things itself.
  home.file.".claude/agents/meta.md".source = mkSymlink "${dotfilesClaudePath}/agents/meta.md";
  home.file.".claude/worker-spec.template.md".source = mkSymlink "${dotfilesClaudePath}/worker-spec.template.md";

  # Link each skill by its own directory, never ~/.claude/skills itself: that is a real
  # directory holding skills installed by other tools.
  home.file.".claude/skills/web-ui-usability-gaps".source = mkSymlink "${dotfilesClaudePath}/skills/web-ui-usability-gaps";

  # `fleet` manages background agent sessions. Unlike the files above it is installed INTO
  # the store rather than symlinked out of it: an out-of-store symlink dangles on any
  # machine without this checkout, and a sandboxed build stats its inputs, so CI cannot
  # realise it. The trade-off is that editing scripts/fleet needs a rebuild.
  home.packages = [
    (pkgs.writeTextFile {
      name = "fleet";
      destination = "/bin/fleet";
      executable = true;
      text = builtins.readFile ../scripts/fleet;
    })
    # `fleet-spawn-guard`: `fleet spawn` refuses a directory a live worker is in. Separate
    # so it is testable without dispatching; on PATH because fleet falls back to PATH
    # when it is not beside it, which outside a checkout it never is.
    (pkgs.writeTextFile {
      name = "fleet-spawn-guard";
      destination = "/bin/fleet-spawn-guard";
      executable = true;
      text = builtins.readFile ../scripts/fleet-spawn-guard;
    })
    # `agents`: in the store, because the Windows GUI picker calls it by absolute path.
    (pkgs.writeTextFile {
      name = "agents";
      destination = "/bin/agents";
      executable = true;
      text = builtins.readFile ../scripts/agents;
    })
    # `claude-corpus` reports what of this config actually fires. It resolves hooks and
    # settings relative to its own path: the store copy reads the live ~/.claude, a
    # checkout run reads that checkout, which keeps a frozen-corpus run reproducible.
    (pkgs.writeTextFile {
      name = "claude-corpus";
      destination = "/bin/claude-corpus";
      executable = true;
      text = builtins.readFile ../scripts/claude-corpus;
    })
    # `rework-rate` takes its repo from $PWD (or --repo), not its own path, so the store
    # copy measures whatever checkout you stand in, a .git-less jj workspace included.
    (pkgs.writeTextFile {
      name = "rework-rate";
      destination = "/bin/rework-rate";
      executable = true;
      text = builtins.readFile ../scripts/rework-rate;
    })
  ];

  # Claude Code writes settings.json and CLAUDE.md back atomically (temp file beside the
  # target, then rename()), resolving only the first hop of home.file's two-hop link --
  # into the read-only store, so it fails with EACCES. A direct link is one hop, into the
  # repo. After linkGeneration, which deletes the previous generation's links.
  home.activation.linkClaudeWritableConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    for f in settings.json CLAUDE.md; do
      src="${dotfilesClaudePath}/$f"
      dst="$HOME/.claude/$f"
      # No checkout here (fresh machine): leave the path alone rather than dangle a link.
      [ -e "$src" ] || continue
      run mkdir -p "$HOME/.claude"

      # $dst already resolves to $src (link correct, or ~/.claude points into the repo):
      # every mutation below would then act on the tracked file itself.
      if [ -e "$dst" ] && [ "$dst" -ef "$src" ]; then
        continue
      fi

      # A regular file here is never copied back over the repo: it may be a truncated
      # write or a dereferenced restore (`cp -r`, `rsync -L`, cloud sync) and would
      # silently overwrite hand-maintained config. A human reconciles it.
      if [ -f "$dst" ] && [ ! -L "$dst" ]; then
        orphan="$dst.hm-orphan.$(date +%s)"
        if run mv -- "$dst" "$orphan"; then
          warnEcho "$dst was a regular file; kept it as $orphan -- reconcile it with $src by hand"
        else
          warnEcho "could not move $dst aside; leaving it as it is"
          continue
        fi
      fi

      # -T: a directory at $dst is an error, not a link silently made inside it.
      # Reported, not fatal, so `set -e` does not abort the switch.
      run ln -sfnT -- "$src" "$dst" \
        || warnEcho "could not link $dst -> $src (is $dst a directory?)"
    done
  '';

  # Install the plugins settings.json enables (idempotent). `claude` by store path and
  # git prepended: activation's PATH has neither, which once left this hook silently
  # dead. After linkClaudeWritableConfig, or `claude` could write a default
  # settings.json into the unlinked gap. Absolute marketplace/settings paths, so a run
  # from a jj workspace does not record a path that disappears. One outer deadline,
  # since the script's own timeouts bound single calls.
  home.activation.setupClaudeCode = lib.hm.dag.entryAfter [ "linkClaudeWritableConfig" ] ''
    if [ -x "${dotfilesClaudePath}/setup-marketplace.sh" ]; then
      CLAUDE_BIN=${pkgs.claude-code}/bin/claude \
      CLAUDE_MARKETPLACE_PATH="${dotfilesClaudePath}/marketplaces/local" \
      CLAUDE_SETTINGS_FILE="${dotfilesClaudePath}/settings.json" \
      PATH="${lib.makeBinPath [ pkgs.git ]}:$PATH" \
        ${pkgs.coreutils}/bin/timeout -k 30 600 \
          "${dotfilesClaudePath}/setup-marketplace.sh" >/dev/null \
        || warnEcho "setup-marketplace.sh failed or timed out; plugins may be out of date"
    fi
  '';

  # Register crumb's MCP server at user scope via the CLI, since ~/.claude.json is
  # stateful. `crumb` is a bare command so the entry survives crumb updates; added only
  # if absent. Ordered as setupClaudeCode, for the same reason.
  home.activation.registerCrumbMcp = lib.hm.dag.entryAfter [ "linkClaudeWritableConfig" ] ''
    if ! ${pkgs.claude-code}/bin/claude mcp get crumb >/dev/null 2>&1; then
      ${pkgs.claude-code}/bin/claude mcp add crumb -s user -- crumb mcp >/dev/null 2>&1 || true
    fi
  '';
}
