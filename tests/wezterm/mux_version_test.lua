-- Runs the shared version fixture (converted to a Lua table by the flake
-- check) against wezterm/mux_version.lua.
--   lua mux_version_test.lua <cases.lua> <wezterm-dir>
local cases_file, wezterm_dir = arg[1], arg[2]
assert(cases_file and wezterm_dir, 'usage: lua mux_version_test.lua <cases.lua> <wezterm-dir>')

package.path = wezterm_dir .. '/?.lua;' .. package.path
local mux_version = require 'mux_version'
local cases = dofile(cases_file)

local function show(v)
  return v == nil and 'nil' or string.format('%q', v)
end

local count, failed = 0, 0
for _, c in ipairs(cases) do
  count = count + 1
  local got = mux_version.compare(c.gui, c.mux)
  for _, field in ipairs({ 'status', 'gui_hash', 'mux_hash' }) do
    if got[field] ~= c[field] then
      failed = failed + 1
      io.stderr:write(string.format('mux_version_test: FAIL %s: %s wanted %s, got %s\n',
        c.name, field, show(c[field]), show(got[field])))
    end
  end
  print(string.format('mux_version_test: checked %s -> %s', c.name, tostring(got.status)))
end

-- Zero cases means the conversion stopped producing rows, not that the rule holds.
if count == 0 then
  io.stderr:write('mux_version_test: the fixture yielded no cases\n')
  os.exit(1)
end
if failed > 0 then
  os.exit(1)
end
print(string.format('mux_version_test: %d case(s) passed', count))
