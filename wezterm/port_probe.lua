-- Bounded wait for a TCP listener, run from the Windows GUI before an attach.
-- Kept free of `require 'wezterm'` so plain Lua 5.4 can test it
-- (tests/wezterm/port_probe_test.lua).

local M = {}

-- Only a dotted IPv4 host and a 1-65535 port pass: the host is interpolated
-- into a PowerShell -Command string, so this strictness is the injection guard.
-- Hostnames are refused on purpose, not overlooked.
function M.split(address)
  if type(address) ~= 'string' then
    return nil, nil, 'address is not a string'
  end
  local host, port_s = address:match('^(%d+%.%d+%.%d+%.%d+):(%d+)$')
  if not host then
    return nil, nil, 'address is not <ipv4>:<port>: ' .. address
  end
  for octet in host:gmatch('%d+') do
    if tonumber(octet) > 255 then
      return nil, nil, 'octet out of range: ' .. address
    end
  end
  local port = tonumber(port_s)
  if port < 1 or port > 65535 then
    return nil, nil, 'port out of range: ' .. address
  end
  return host, math.tointeger(port), nil
end

function M.argv(address, timeout_ms)
  local host, port, err = M.split(address)
  if not host then
    return nil, err
  end
  if math.type(timeout_ms) ~= 'integer' or timeout_ms <= 0 then
    return nil, 'timeout_ms must be a positive integer'
  end
  local script = string.format(
    "$d=(Get-Date).AddMilliseconds(%d); while((Get-Date) -lt $d){ $c=New-Object Net.Sockets.TcpClient; "
      .. "try{ if($c.ConnectAsync('%s',%d).Wait(500)){ exit 0 } }catch{} finally{ $c.Close() }; "
      .. "Start-Sleep -Milliseconds 250 }; exit 1",
    timeout_ms, host, port)
  return { 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', script }, nil
end

return M
