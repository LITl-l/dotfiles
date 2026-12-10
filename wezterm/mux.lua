-- Multiplexer domains.
--
-- mux:wez-mux -- cross-machine wezterm session sharing over ssh.
-- Contract: an ssh_config alias named MUX_SSH_ALIAS below must exist on
-- each client machine's OS-level ssh config (Windows: %USERPROFILE%\.ssh\config,
-- Linux/macOS: ~/.ssh/config). It must resolve HostName / User / IdentityFile
-- for the target Linux server. Real host details are per-machine and NOT
-- committed to this repo.
--
-- wsl-mux -- the Windows GUI attached to the wezterm-mux-server user service
-- in WSL (modules/wezterm.nix), so panes outlive the GUI. An ssh domain against
-- the loopback-only sshd in nixos/configuration.nix, not a unix domain whose
-- proxy_command runs `wsl.exe ... wezterm cli proxy`: wezterm gives that child
-- a Winsock socketpair as stdio and wsl.exe never writes the replies back, so
-- the attach hangs at "Checking server version" (and WSL2 has no AF_UNIX
-- interop for a direct socket_path). Windows-only: the mux server itself loads
-- this file on the Linux side.
-- Its known_hosts file is dedicated and must be seeded once after the sshd
-- exists: wezterm's libssh ignores StrictHostKeyChecking=no and prompts.

local wezterm = require 'wezterm'
local platform = require 'platform'
local mux_version = require 'mux_version'

local M = {}

local MUX_SSH_ALIAS = 'wez-mux'
local MUX_NAME      = 'mux:wez-mux'

local WSL_DOMAIN = 'wsl-mux'
local WSL_DISTRO = 'NixOS'
local WSL_PROFILE_BIN = '/home/nixos/.nix-profile/bin/'
local WSL_SSH_ADDRESS = '127.0.0.1:2222'
local WSL_SSH_USER = 'nixos'
local WSL_SSH_KEY = 'wezterm_wsl_mux'
local WSL_KNOWN_HOSTS = 'known_hosts_wezterm_wsl'

-- Toasts when the mux server was not built from the GUI's commit, or when its
-- version cannot be read at all: an unreadable version is not a pass.
function M.check_version(window)
  local ok, stdout, stderr = wezterm.run_child_process({
    'wsl.exe', '-d', WSL_DISTRO, '--', WSL_PROFILE_BIN .. 'wezterm-mux-version', 'server',
  })
  local result = mux_version.compare(wezterm.version, ok and stdout or '')
  if result.status == 'match' then
    return
  end

  local msg
  if result.status == 'mismatch' then
    msg = string.format('version mismatch: GUI %s / mux %s', result.gui_hash, result.mux_hash)
  else
    -- stderr is '' rather than nil when empty, so `stderr or stdout` would
    -- always pick it and hide the version string a non-nightly server printed.
    local detail = (stderr ~= nil and stderr ~= '') and stderr or (stdout or '')
    msg = string.format('mux version unknown: %s', detail:sub(1, 80))
  end
  window:toast_notification('WezTerm mux', msg, nil, 8000)
end

function M.apply(config)
  config.ssh_domains = config.ssh_domains or {}
  table.insert(config.ssh_domains, {
    name           = MUX_NAME,
    remote_address = MUX_SSH_ALIAS,
    multiplexing   = 'WezTerm',
    assume_shell   = 'Posix',
    -- username taken from ssh_config
  })

  config.launch_menu = config.launch_menu or {}
  table.insert(config.launch_menu, {
    label = 'Attach: ' .. MUX_NAME,
    args  = { 'wezterm', 'connect', MUX_NAME },
  })

  if platform.is_windows then
    local ssh_dir = wezterm.home_dir .. '\\.ssh\\'
    table.insert(config.ssh_domains, {
      name                = WSL_DOMAIN,
      remote_address      = WSL_SSH_ADDRESS,
      username            = WSL_SSH_USER,
      multiplexing        = 'WezTerm',
      assume_shell        = 'Posix',
      remote_wezterm_path = WSL_PROFILE_BIN .. 'wezterm',
      ssh_option          = {
        identityfile       = ssh_dir .. WSL_SSH_KEY,
        userknownhostsfile = ssh_dir .. WSL_KNOWN_HOSTS,
      },
    })

    table.insert(config.launch_menu, {
      label  = 'Attach: ' .. WSL_DOMAIN,
      domain = { DomainName = WSL_DOMAIN },
    })

    -- LEADER+a checks before attaching; this catches an attach made from the
    -- launcher or launch menu instead. Once per GUI process.
    wezterm.on('update-status', function(window, pane)
      if wezterm.GLOBAL.wsl_mux_version_checked then
        return
      end
      if pane:get_domain_name() == WSL_DOMAIN then
        wezterm.GLOBAL.wsl_mux_version_checked = true
        M.check_version(window)
      end
    end)
  end
end

M.name = MUX_NAME
M.wsl_domain = WSL_DOMAIN

return M
