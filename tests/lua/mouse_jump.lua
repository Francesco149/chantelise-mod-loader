-- tests/lua/mouse_jump.lua — modern-camera's mouse look across changes of the screen mode and of the focus: the pointer is thrown about by them, the camera
-- must not turn; between them it must.  In the field, the window in front (no lockstep):
--   tools/cml up R --mods display,guide,modern-camera,qol,wardrobe --save eda1a47743de6867 --cfg width=854 height=480 aspect=fill ; tools/cml test R tests/lua/mouse_jump.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (' - ' .. tostring(detail)) or '')
end
pcall(ffi.cdef, [[void __stdcall mouse_event(unsigned, unsigned, unsigned, unsigned, unsigned); int __stdcall SetForegroundWindow(void *);
long __stdcall SendMessageA(void *, unsigned, unsigned, long);]])
local u = ffi.load('user32')
local G, m, c, P, s = mod.game, mod.mem, mod.game.camera, mod.input.PAD, modern_camera
local W = ffi.cast('void *', m.read_u32(0x9e6f65c))
local function frames(n, f) for i = 1, n do if f then f(i) end coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function move(x, y) u.mouse_event(1, x, y, 0, 0) end                       -- relative
local function throw(i) u.mouse_event(0x8001, 9000 + 7919 * i % 50000, 60000 - 6007 * i % 50000, 0, 0) end   -- absolute, somewhere else each time
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(90)
  mod.input.inject(P.A); frames(40); mod.input.inject(P.A); frames(90)
  check('in the field', wait(function() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end, 1500)); frames(60)
  u.SetForegroundWindow(W); frames(30)
  check('the mouse is the camera\'s', s.captured == true and mod.input.focused())
  local h0 = c.heading(); frames(10, function() move(20, 0) end); frames(5)
  local by_hand = math.deg(c.wrap(c.heading() - h0))
  check('a hand turns it', by_hand > 5, ('%.1f degrees'):format(by_hand))
  local function still(name, change, during)
    frames(20); local h, p = c.heading(), s.pitch
    change()
    frames(4, during); wait(function() return not mod.gfx.wanted().pending and not G.scene.loading() end, 600); frames(30)
    local dh, dp = math.deg(math.abs(c.wrap(c.heading() - h))), math.deg(math.abs(s.pitch - p))
    check(name, dh < 1 and dp < 1, ('%.1f to the side, %.1f up or down'):format(dh, dp))
  end
  still('borderless', function() throw(1); mod.gfx.apply{ display = 'borderless', width = 0, height = 0 } end, throw)
  still('full screen', function() mod.gfx.apply{ display = 'exclusive', width = 0, height = 0 } end, throw)
  still('a window again', function() mod.gfx.apply{ display = 'windowed', width = 854, height = 480 } end, throw)
  still('the focus goes and comes', function() u.SendMessageA(W, 8, 0, 0); throw(3); u.SendMessageA(W, 7, 0, 0) end, throw)
  still('Alt+Tab', function() u.SendMessageA(W, 6, 0, 0); throw(4); u.SendMessageA(W, 6, 1, 0) end, throw)
  h0 = c.heading(); frames(30); frames(10, function() move(20, 0) end); frames(5)
  check('and a hand turns it again', math.deg(c.wrap(c.heading() - h0)) > 5, ('%.1f degrees'):format(math.deg(c.wrap(c.heading() - h0))))
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
