-- Shows the state of Claude Code agents running in panes: a badge per tab,
-- counts in the status bar, a LEADER+s picker, and a toast when an agent
-- starts waiting for the user. The state arrives as OSC 9;4 progress emitted
-- by claude/wezterm-agent-state.sh; the decisions live in agent_state.lua.
local wezterm = require 'wezterm'
local S = require 'agent_state'

local M = {}

local ICONS = {
  waiting = wezterm.nerdfonts.md_bell_alert,
  working = wezterm.nerdfonts.md_cog,
  done = wezterm.nerdfonts.md_check_circle,
}

-- get_progress may be missing from the nixpkgs build of wezterm.
local function read_progress(pane)
  local ok, p = pcall(function()
    return pane:get_progress()
  end)
  if ok then
    return p
  end
  return nil
end

local function each_pane(fn)
  for _, w in ipairs(wezterm.mux.all_windows()) do
    for _, t in ipairs(w:tabs()) do
      for _, p in ipairs(t:panes()) do
        fn(p)
      end
    end
  end
end

-- Read only. GLOBAL hands back proxies, so lookups go by key rather than pairs().
local function shown(pane_id)
  local mem = wezterm.GLOBAL.agent_panes
  local m = mem and mem[tostring(pane_id)]
  return m and m.shown or nil
end

local function cwd_of(pane)
  local ok, u = pcall(function()
    return pane:get_current_working_dir()
  end)
  if not ok or u == nil then
    return ''
  end
  if type(u) == 'string' then
    return u
  end
  return u.file_path or ''
end

function M.tab_badge(tab)
  local ok, mux_tab = pcall(wezterm.mux.get_tab, tab.tab_id)
  if not ok or mux_tab == nil then
    return ''
  end
  local states = {}
  for _, p in ipairs(mux_tab:panes()) do
    states[#states + 1] = shown(p:pane_id())
  end
  local worst = S.worst(states)
  if worst == nil then
    return ''
  end
  return ICONS[worst] .. ' '
end

function M.status(_window)
  local states = {}
  each_pane(function(p)
    states[#states + 1] = shown(p:pane_id())
  end)
  return S.format_counts(S.counts(states), ICONS)
end

-- The only writer of GLOBAL.agent_panes. It is rebuilt from live panes on every
-- call, which is also what drops panes that no longer exist.
local function update(window)
  local old = wezterm.GLOBAL.agent_panes
  local new = {}
  local now = os.time()
  each_pane(function(p)
    local key = tostring(p:pane_id())
    local raw = S.from_progress(read_progress(p))
    if raw == nil then
      return
    end
    local m = old and old[key]
    local prev = m and { raw = m.raw, since = m.since, from = m.from } or nil
    local display, next = S.settle(prev, raw, now, S.SETTLE_SECONDS)
    -- Toast on the transition, not the state, so PermissionRequest followed by
    -- the permission_prompt Notification raises it once; `shown` is shared, so
    -- several GUI windows running this handler do not raise it twice either.
    if display == 'waiting' and (m == nil or m.shown ~= 'waiting') then
      window:toast_notification('Claude Code', 'waiting: ' .. p:get_title(), nil, 8000)
    end
    new[key] = { raw = next.raw, since = next.since, from = next.from, shown = display }
  end)
  wezterm.GLOBAL.agent_panes = new
end

local function pick(window, pane)
  local entries = {}
  each_pane(function(p)
    local id = p:pane_id()
    entries[#entries + 1] = { pane_id = id, state = shown(id), pane = p }
  end)
  entries = S.sort_entries(entries)
  if #entries == 0 then
    window:toast_notification('Claude Code', 'no agent panes', nil, 3000)
    return
  end
  local choices = {}
  for _, e in ipairs(entries) do
    choices[#choices + 1] = {
      id = tostring(e.pane_id),
      label = '[' .. e.state .. '] ' .. e.pane:get_title() .. '  ' .. cwd_of(e.pane),
    }
  end
  window:perform_action(
    wezterm.action.InputSelector {
      title = 'Claude agents',
      choices = choices,
      action = wezterm.action_callback(function(_, _, id)
        if id == nil then
          return
        end
        local target = wezterm.mux.get_pane(tonumber(id))
        if target then
          target:activate()
        end
      end),
    },
    pane
  )
end

function M.apply(config)
  -- Registered before tabline's, so the memory is current when tabs are drawn.
  wezterm.on('update-status', function(window, _pane)
    update(window)
  end)

  -- Added here rather than in keybindings.lua, which the mux replacement track edits.
  config.keys = config.keys or {}
  table.insert(config.keys, {
    key = 's',
    mods = 'LEADER',
    action = wezterm.action_callback(pick),
  })
end

return M
