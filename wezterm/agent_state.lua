-- Agent display state, kept free of `require 'wezterm'` so the flake check can
-- load and assert it outside the terminal. agents.lua is the glue that feeds it
-- pane:get_progress() values and draws the result.
local M = {}

-- Long enough to swallow a Stop that is immediately followed by more work
-- (stop-phrase-guard's exit 2, a queued prompt); short enough that a finished
-- agent is reported while the user is still looking.
M.SETTLE_SECONDS = 4

local RANK = { waiting = 3, working = 2, done = 1 }
local ORDER = { 'waiting', 'working', 'done' }

-- The hook emits 9;4;3 (working), 9;4;2 (waiting) and 9;4;1;100 (done). Any
-- other value, including the string "None" WezTerm reports for a cleared pane,
-- is not an agent state.
function M.from_progress(p)
  if p == 'Indeterminate' then
    return 'working'
  end
  if type(p) == 'table' then
    if p.Error ~= nil then
      return 'waiting'
    end
    if p.Percentage == 100 then
      return 'done'
    end
  end
  return nil
end

-- Returns the state to display and the memory to keep for the next call.
-- A raw `done` is held back as the previous state until it has lasted
-- settle_s, so a done that work immediately replaces never reaches the tab.
function M.settle(prev, raw, now, settle_s)
  local next
  if prev ~= nil and prev.raw == raw then
    next = { raw = raw, since = prev.since, from = prev.from }
  else
    next = { raw = raw, since = now, from = prev and prev.raw }
  end
  if raw == 'done' and next.from ~= nil and now - next.since < settle_s then
    return next.from, next
  end
  return raw, next
end

function M.worst(states)
  local best
  for _, s in pairs(states) do
    if RANK[s] and (best == nil or RANK[s] > RANK[best]) then
      best = s
    end
  end
  return best
end

function M.counts(states)
  local c = { waiting = 0, working = 0, done = 0 }
  for _, s in pairs(states) do
    if c[s] ~= nil then
      c[s] = c[s] + 1
    end
  end
  return c
end

function M.format_counts(c, icons)
  local parts = {}
  for _, s in ipairs(ORDER) do
    local n = c[s] or 0
    if n > 0 then
      parts[#parts + 1] = icons[s] .. n
    end
  end
  return table.concat(parts, ' ')
end

function M.sort_entries(entries)
  local out = {}
  for _, e in ipairs(entries) do
    if e.state ~= nil and RANK[e.state] then
      out[#out + 1] = e
    end
  end
  table.sort(out, function(a, b)
    if a.state ~= b.state then
      return RANK[a.state] > RANK[b.state]
    end
    -- A pane is one keypress from being looked at; a fleet session needs an attach.
    if (a.pane_id ~= nil) ~= (b.pane_id ~= nil) then
      return a.pane_id ~= nil
    end
    if a.pane_id ~= nil then
      return a.pane_id < b.pane_id
    end
    return (a.session_id or '') < (b.session_id or '')
  end)
  return out
end

-- Picker entries for fleet workers, from `agents ls --json`. Interactive rows are
-- dropped: their panes are already listed with a fresher, locally settled state.
function M.fleet_entries(rows)
  local out = {}
  for _, r in ipairs(rows or {}) do
    if r.kind == 'background' and RANK[r.state] and type(r.session_id) == 'string' then
      out[#out + 1] = {
        session_id = r.session_id,
        state = r.state,
        label = '[' .. r.state .. '] fleet: ' .. (r.name or r.session_id:sub(1, 8)) .. '  ' .. (r.cwd or ''),
      }
    end
  end
  return out
end

return M
