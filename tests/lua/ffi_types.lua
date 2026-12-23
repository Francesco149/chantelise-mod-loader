-- tests/lua/ffi_types.lua — a C type written as a string is parsed once (core/lua_host.c): per-frame casts and news must not
-- use up LuaJIT's 65536 type ids.  Any scene.  Without the loader's cache the first loop fails at about 13000.
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' — ' .. tostring(detail)) or '')
end
local ffi = require('ffi')
local function many(name, f)
  local ok, e = pcall(function() for _ = 1, 100000 do f() end end)
  check(name, ok, e)
end
many('cast to a function type', function() ffi.cast('void (__cdecl *)(const float *, const float *, unsigned)', 0x407160) end)
many('typeof of a function type', function() ffi.typeof('long (__stdcall *)(void *, unsigned, void *)') end)
many('new of an anonymous struct', function() ffi.new('struct { int a; float b; }') end)
many('sizeof of an anonymous struct', function() ffi.sizeof('struct { int a; }') end)
check('what they make is as before', ffi.sizeof('struct { int a; float b; }') == 8 and ffi.new('int[?]', 3)[2] == 0 and ffi.sizeof('int[?]', 3) == 12
  and tonumber(ffi.cast('unsigned', ffi.cast('void (*)(int)', 0x1234))) == 0x1234)
check('typeof of a struct stays one type a call', ffi.typeof('struct { int x; }') ~= ffi.typeof('struct { int x; }'))
local T = ffi.typeof('struct { int n; }')
check('$ types', ffi.sizeof(ffi.typeof('$ [2]', T)) == 8)
TEST.done = true
