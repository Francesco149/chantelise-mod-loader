-- tests/lua/win_modes.lua — full-screen modes on a real display, changed while playing (slot 1's town): real exclusive at several sizes and rates,
-- back to borderless and a window.  What the display does is asked from Windows.  A mode it hasn't got counts as such, not as a failure.
--   tools/win_run.py TAG --screen --mods display --save eda1a47743de6867 --secs 170 --cfg display=windowed aspect=fill fps=auto vsync=on --test tests/lua/win_modes.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
ffi.cdef [[ int EnumDisplaySettingsA(const char *, uint32_t, void *); ]]
local U = ffi.load('user32')
local function dm(i) local b = ffi.new('uint32_t[64]'); ffi.cast('uint16_t *', b)[18] = 156; if U.EnumDisplaySettingsA(nil, i, b) == 0 then return nil end return b[27], b[28], b[30] end
local function has(w, h, hz) for i = 0, 2000 do local a, b, c = dm(i); if not a then return false end if a == w and b == h and c == hz then return true end end end
local dw, dh, dhz = dm(0xffffffff)
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local G, g = mod.game, mod.gfx
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for i = 1, n or 900 do if f() then return i end frames(1) end return false end
local function changes() return mod.screen.resets() + mod.screen.applied() end
local function go(name, t, w, h, hz)
  local c = changes(); g.apply(t)
  if not wait(function() return changes() > c and not g.wanted().pending end, 600) then return check(name, false, 'nothing happened') end
  frames(90)
  local a, tick = g.interp(), mod.tick(); frames(180); local b = g.interp(); local dt = (b.now - a.now) / 1000
  local rate = (b.presents - a.presents + b.real_presents - a.real_presents) / dt
  local i, mw, mh, mhz = mod.screen.info(), dm(0xffffffff)
  check(name, i.display == t.display and i.out_w == w and i.out_h == h and math.abs(rate - hz) < 2 and math.abs((mod.tick() - tick) / dt - 60) < 0.6 and
    (t.display ~= 'exclusive' or (mw == w and mh == h and mhz == hz)),
    ('%s %dx%d, display %dx%d@%d, %.1f presents and %.1f ticks a second'):format(i.display, i.out_w, i.out_h, mw, mh, mhz, rate, (mod.tick() - tick) / dt))
end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60)
  mod.input.inject(0x10); frames(40); mod.input.inject(0x10); frames(60)
  check('in the town', wait(function() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end, 1500))
  for _, m in ipairs { { dw, dh, dhz }, { dw, dh, 60 }, { 1280, 720, 60 }, { 1024, 768, 60 }, { 1024, 768, 144 } } do
    local n = ('exclusive %dx%d@%d'):format(m[1], m[2], m[3])
    if has(m[1], m[2], m[3]) then go(n, { display = 'exclusive', width = m[1], height = m[2], refresh = m[3] }, m[1], m[2], m[3])
    else TEST.log[#TEST.log + 1] = '--   ' .. n .. ': the display has no such mode' end
  end
  mod.screen.shot(mod.dir .. 'exclusive.bmp'); frames(5)
  go('borderless', { display = 'borderless', width = 0, height = 0, refresh = 0 }, dw, dh, dhz)
  mod.screen.shot(mod.dir .. 'borderless.bmp'); frames(5)
  go('a window', { display = 'windowed', width = 1280, height = 720, refresh = 0 }, 1280, 720, dhz)
  local a, b, c = dm(0xffffffff); check('the desktop is as before', a == dw and b == dh and c == dhz, a .. 'x' .. b .. '@' .. c)
  TEST.done = true
end)
mod.on_tick(function() if not TEST.done then local ok, e = coroutine.resume(co); if not ok then check('script', false, e); TEST.done = true end end end)
