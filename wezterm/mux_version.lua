-- Same-commit check between the Windows GUI and the WSL mux server.
--
-- Pure Lua (no require 'wezterm') so the flake check can run it against the
-- fixture tests/wezterm/version-cases.json, which scripts/wezterm-mux-version
-- is tested against too. Change the rule in both places or neither.
--
-- Only the trailing commit hash is compared: the timestamp is rendered in the
-- build's local zone, so one commit's Windows and Nix builds differ by it.

local M = {}

-- [0-9a-f] spelled out rather than %x, which also admits A-F; the bash side
-- accepts lowercase only.
local PATTERN = '^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-'
  .. '([0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f])$'

function M.hash(s)
  if type(s) ~= 'string' then
    return nil
  end
  local trimmed = s:match('^%s*(.-)%s*$')
  local tok = trimmed:match('(%S+)$')
  if not tok then
    return nil
  end
  return tok:match(PATTERN)
end

function M.compare(gui, mux)
  local g, m = M.hash(gui), M.hash(mux)
  local status
  if g == nil or m == nil then
    status = 'unknown'
  elseif g == m then
    status = 'match'
  else
    status = 'mismatch'
  end
  return { status = status, gui_hash = g, mux_hash = m }
end

return M
