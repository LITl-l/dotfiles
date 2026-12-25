# Claude Code configuration

This directory is linked into `~/.claude/` by `modules/claude-code.nix`. It holds
`settings.json`, the global `CLAUDE.md`, hook scripts, the orchestrator agent
(`agents/meta.md`), the worker spec template, personal skills (`skills/`), and a local plugin
marketplace. For how plugins, skills and marketplaces work in general, see the Claude Code
docs.

## Local Marketplace Setup

`marketplaces/local/` is a marketplace of this repo's own plugins (`jj-master`,
`architect`, `trs`, `i-have-adhd`, `i-have-asd`). `home-manager switch` runs the setup
script; run it by hand from a **separate terminal** (not inside Claude Code):

```bash
./claude/setup-marketplace.sh              # install the enabled plugins
./claude/setup-marketplace.sh --update     # refresh marketplaces, install missing, update
                                           # installed (./install.sh --update runs this)
./claude/setup-marketplace.sh --uninstall  # remove everything
```

It reads the enabled `enabledPlugins` entries in `settings.json` (marketplaces `local`
and `claude-plugins-official`), registers a marketplace only if something must be
fetched from it and `claude plugin marketplace list --json` does not know it, and
installs only what `claude plugin list` lacks. It never uninstalls or reinstalls, and
every CLI call runs under `timeout` and cannot fail the run, so activation can call it on
every switch without tearing plugins down or hanging; a deadline hit stops the remaining
calls.

`settings.json` is tracked, so the script must leave it byte-identical, but `claude
plugin marketplace add <dir>` writes a machine-specific absolute path into
`extraKnownMarketplaces.<name>.source.path`. Three things keep it out: the
already-registered check skips the `add`; activation passes `CLAUDE_MARKETPLACE_PATH`
and `CLAUDE_SETTINGS_FILE` pointing into the canonical checkout, not a jj workspace that
will disappear; and if an `add` happens anyway the key is stripped by an atomic rewrite
that is refused unless the result is the same document minus that key.

### Adding or changing a plugin

1. Create it under `marketplaces/local/plugins/<name>/`
2. Add it to `marketplaces/local/.claude-plugin/marketplace.json`
3. Enable it in `settings.json`: `"<name>@local": true`
4. Run `./claude/setup-marketplace.sh`

Any edit to a local plugin must raise its `plugin.json` version, or `claude plugin update`
keeps serving the cached copy; `nix flake check` (`scripts/plugin-version-check`) fails
a change that does not.

## Push allowlist

`gh-api-write-guard.sh` prompts before every push and pull request write, except to repos
you list per `gh` account in `~/.config/git/config.local` (machine-local, not in this repo):

```ini
[agentPush "LITl-l"]
	allow = github.com/LITl-l/*
	allow = github.com/some-org/one-repo
```

Edit the file yourself; Claude is made to ask. It is read on every call, so no restart is
needed. The section name is the login that `gh auth status` shows as active. `*` stands for
one path part, or a piece of one. Entries in a repo's own `.git/config` do not count.

These prompt for listed repos too:

- merging, force pushes with git, deleting a remote branch, tags, and any push that updates
  the default branch or may do so
- remotes that log in with something other than the active `gh` account: SSH, `GH_TOKEN`, a
  token in the URL, another credential helper
- any form the hook does not know. It knows these, also chained with everyday commands and
  after a leading `cd DIR`:
  - `git push [-u] REMOTE BRANCH`
  - `jj git push -b BOOKMARK`
  - `gh pr create|edit|comment|ready|close|reopen -R OWNER/REPO`
  - `gh api repos/OWNER/REPO/...` for pull requests and their comments

Every prompt says why it asks, with the repo and account once they are known. To check a
command without running it, pipe hook JSON into the script, as `tests/claude/push_guard_test.sh` does.

## MCP Servers

MCP servers live in `~/.claude.json` at user scope, managed with `claude mcp`, not
`settings.json`. `setup-marketplace.sh` registers them idempotently.

- **context7 (remote HTTP)** at `https://mcp.context7.com/mcp`, instead of the official
  `context7` plugin: that plugin's `npx` stdio server targets `context7.com`, which is
  unreachable from this network and hangs. Keyless at a lower rate limit; for more,
  `export CONTEXT7_API_KEY=...` before `./claude/setup-marketplace.sh --update` — it is
  sent as a header and never written to the repo. Its tools are pre-approved via
  `permissions.allow` → `mcp__context7`.

## Disabled Plugins

Set to `false` in `settings.json`:

- `context7` — replaced by the remote MCP above.
- `security-guidance` — its hooks shell out to Python and there is no global `python3`
  here, so every turn printed *"no working Python 3 interpreter found"*. The built-in
  `/security-review` remains.

## How These Files Are Linked

Which mechanism a file gets depends on whether Claude Code writes it:

| File | Linked by | Why |
|------|-----------|-----|
| Claude **writes** it — `settings.json`, `CLAUDE.md` | `ln -sfnT` in `home.activation.linkClaudeWritableConfig` | one hop, straight into the repo |
| Claude only **reads** it — hooks, `agents/meta.md`, `worker-spec.template.md`, each `skills/<name>/` | `home.file` + `mkOutOfStoreSymlink` | declarative; edits are live without a rebuild |

`mkOutOfStoreSymlink` is a two-hop chain through the read-only store. Claude Code writes
`settings.json` and `CLAUDE.md` atomically (temp file beside the target, then
`rename()`), resolving only the first hop, so it fails with `EACCES` in the store
directory. The activation link makes it one hop.

The relink refuses to guess:

- A **regular file** at `~/.claude/settings.json` (interrupted write, or a `~/.claude`
  restored by `cp -r`/`rsync -L`/cloud sync) is moved to
  `settings.json.hm-orphan.<epoch>` with a warning, never copied over the tracked file.
  Reconcile it by hand and delete it.
- A **directory** there makes `ln -sfnT` fail with a warning (`-T` stops plain `ln -sfn`
  from linking *inside* it and exiting 0).
- A path that **already resolves to the repo file** is left alone.

None of these abort the switch.

Nothing under `~/.claude/plugins/` is linked; only the intent (`enabledPlugins`) is
tracked. `known_marketplaces.json` and `installed_plugins.json` are CLI-written with
absolute paths and git SHAs.

## Known Limitations

- **Plugins cannot be installed from inside a running Claude Code session.** Use a
  separate terminal (`claude plugin install <name>@local --scope user`), then restart.
- **The setup script never reinstalls** (it once tore down working plugins on every
  switch). If a plugin change does not show up after `--update`, reinstall that one
  plugin by hand:

  ```bash
  claude plugin uninstall <name>@local --scope user
  claude plugin install <name>@local --scope user
  ```
