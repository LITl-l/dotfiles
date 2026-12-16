-- Asserts wezterm/agent_state.lua, the part of the agent display that does not
-- need a terminal to be checked.
--   lua agent_state_test.lua <wezterm-dir>
local wezterm_dir = arg[1]
assert(wezterm_dir, 'usage: lua agent_state_test.lua <wezterm-dir>')

package.path = wezterm_dir .. '/?.lua;' .. package.path
local S = require 'agent_state'

local count, failed = 0, 0
local function check(name, cond, detail)
  count = count + 1
  if not cond then
    failed = failed + 1
    io.stderr:write(string.format('agent_state_test: FAIL %s: %s\n', name, detail or ''))
  end
end

local function eq(name, got, want)
  check(name, got == want, string.format('wanted %s, got %s', tostring(want), tostring(got)))
end

-- from-progress: "None" arrives as a string from the Windows nightly, not nil.
eq('from-progress Indeterminate', S.from_progress('Indeterminate'), 'working')
eq('from-progress Error', S.from_progress({ Error = 0 }), 'waiting')
eq('from-progress 100', S.from_progress({ Percentage = 100 }), 'done')
eq('from-progress 42', S.from_progress({ Percentage = 42 }), nil)
eq('from-progress None', S.from_progress('None'), nil)
eq('from-progress nil', S.from_progress(nil), nil)

-- stop-then-work: a done that is followed by work within the window never shows.
do
  local _, s1 = S.settle(nil, 'working', 100, 4)
  local d2, s2 = S.settle(s1, 'done', 101, 4)
  eq('stop-then-work d2', d2, 'working')
  local d3, s3 = S.settle(s2, 'working', 102, 4)
  eq('stop-then-work d3', d3, 'working')
  local d4 = S.settle(s3, 'done', 103, 4)
  eq('stop-then-work d4', d4, 'working')
end

-- settled-done: done shows once it has held for the whole window.
do
  local _, s1 = S.settle(nil, 'working', 100, 4)
  local _, s2 = S.settle(s1, 'done', 101, 4)
  eq('settled-done 104.9', (S.settle(s2, 'done', 104.9, 4)), 'working')
  eq('settled-done 105', (S.settle(s2, 'done', 105, 4)), 'done')
end

-- waiting-then-stop: the earlier state is held, whichever it was.
do
  local _, s1 = S.settle(nil, 'waiting', 100, 4)
  eq('waiting-then-stop', (S.settle(s1, 'done', 101, 4)), 'waiting')
end

-- first-sight-done: a pane first seen as done (e.g. after a config reload) does not wait.
eq('first-sight-done', (S.settle(nil, 'done', 100, 4)), 'done')

eq('worst done+working', S.worst({ 'done', 'working' }), 'working')
eq('worst all', S.worst({ 'working', 'waiting', 'done' }), 'waiting')
eq('worst empty', S.worst({}), nil)

do
  local c = S.counts({ 'waiting', 'working', 'working', 'done' })
  check('counts', c.waiting == 1 and c.working == 2 and c.done == 1,
    string.format('got waiting=%s working=%s done=%s', c.waiting, c.working, c.done))
end

local icons = { waiting = 'W', working = 'R', done = 'D' }
eq('format', S.format_counts({ waiting = 1, working = 2, done = 0 }, icons), 'W1 R2')
eq('format zero', S.format_counts({ waiting = 0, working = 0, done = 0 }, icons), '')

do
  local sorted = S.sort_entries({
    { pane_id = 5, state = 'done' },
    { pane_id = 3, state = 'working' },
    { pane_id = 9, state = 'waiting' },
    { pane_id = 1, state = 'working' },
    { pane_id = 2, state = nil },
  })
  local ids = {}
  for _, e in ipairs(sorted) do
    ids[#ids + 1] = tostring(e.pane_id)
  end
  eq('sort', table.concat(ids, ','), '9,1,3,5')
end

-- fleet-entries: only background rows in a state the picker can rank survive.
do
  local es = S.fleet_entries({
    { kind = 'background', state = 'waiting', session_id = 'b1', name = 'w1', cwd = '/x' },
    { kind = 'interactive', state = 'working', session_id = 'i1' },
    { kind = 'background', state = 'odd', session_id = 'b2' },
  })
  eq('fleet-entries count', #es, 1)
  eq('fleet-entries id', es[1] and es[1].session_id, 'b1')
  eq('fleet-entries label', es[1] and es[1].label, '[waiting] fleet: w1  /x')
end

-- fleet-entries-unnamed: a row without name or cwd is labelled by its short id.
do
  local es = S.fleet_entries({
    { kind = 'background', state = 'done', session_id = 'c1da6c60-d107-4e77' },
  })
  eq('fleet-entries-unnamed', es[1] and es[1].label, '[done] fleet: c1da6c60  ')
end

eq('fleet-entries-nil', #S.fleet_entries(nil), 0)

-- sort-mixed: panes first within a state, then sessions by id.
do
  local sorted = S.sort_entries({
    { session_id = 'b2', state = 'working' },
    { pane_id = 4, state = 'working' },
    { session_id = 'b1', state = 'working' },
    { pane_id = 9, state = 'waiting' },
  })
  local keys = {}
  for _, e in ipairs(sorted) do
    keys[#keys + 1] = tostring(e.pane_id or e.session_id)
  end
  eq('sort-mixed', table.concat(keys, ','), '9,4,b1,b2')
end

if count == 0 then
  io.stderr:write('agent_state_test: no assertions ran\n')
  os.exit(1)
end
if failed > 0 then
  os.exit(1)
end
print(string.format('agent_state_test: %d assertion(s) passed', count))
