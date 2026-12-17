-- Asserts wezterm/port_probe.lua: address validation is the injection guard
-- for the PowerShell probe, so the rejections matter as much as the argv.
--   lua port_probe_test.lua <wezterm-dir>
local wezterm_dir = arg[1]
assert(wezterm_dir, 'usage: lua port_probe_test.lua <wezterm-dir>')

package.path = wezterm_dir .. '/?.lua;' .. package.path
local port_probe = require 'port_probe'

local count, failed = 0, 0
local function check(name, cond, detail)
  count = count + 1
  if cond then
    print('port_probe_test: ok ' .. name)
  else
    failed = failed + 1
    io.stderr:write('port_probe_test: FAIL ' .. name .. (detail and (': ' .. detail) or '') .. '\n')
  end
end

local function rejected(a, b)
  return a == nil and type(b) == 'string' and b ~= ''
end

local function contains(list, value)
  for _, v in ipairs(list) do
    if v == value then return true end
  end
  return false
end

do
  local host, port = port_probe.split('127.0.0.1:2223')
  check('split accepts 127.0.0.1:2223', host == '127.0.0.1' and port == 2223,
    tostring(host) .. ' ' .. tostring(port))
end

for _, bad in ipairs({
  'nope', '127.0.0.1:', ':2223', '127.0.0.1:0', '127.0.0.1:70000',
  'localhost:2223', "127.0.0.1');calc;(':2223", '1.2.3.4:22x',
}) do
  local host, port, err = port_probe.split(bad)
  check('split rejects ' .. bad, host == nil and port == nil and type(err) == 'string' and err ~= '',
    tostring(host) .. ' ' .. tostring(port))
end

do
  local argv, err = port_probe.argv('127.0.0.1:2223', 10000)
  check('argv builds for a valid address', type(argv) == 'table', tostring(err))
  argv = argv or {}
  check('argv[1] is powershell.exe', argv[1] == 'powershell.exe', tostring(argv[1]))
  for _, flag in ipairs({ '-NoProfile', '-NonInteractive', '-Command' }) do
    check('argv has ' .. flag, contains(argv, flag))
  end
  local script = argv[#argv] or ''
  check('script targets the split host and port', script:find("'127.0.0.1',2223", 1, true) ~= nil, script)
  check('script waits the given timeout', script:find('AddMilliseconds(10000)', 1, true) ~= nil, script)
end

check('argv rejects an invalid address', rejected(port_probe.argv('nope', 10000)))
check('argv rejects a zero timeout', rejected(port_probe.argv('127.0.0.1:2223', 0)))
check('argv rejects a fractional timeout', rejected(port_probe.argv('127.0.0.1:2223', 1.5)))

-- Zero cases means the assertions stopped running, not that the module is right.
if count == 0 then
  io.stderr:write('port_probe_test: no cases ran\n')
  os.exit(1)
end
if failed > 0 then
  os.exit(1)
end
print(string.format('port_probe_test: %d case(s) passed', count))
