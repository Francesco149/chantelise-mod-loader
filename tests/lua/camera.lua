-- tests/lua/camera.lua — mod.game.camera, mod.game.heroine and the mod modern-camera on the real exe, in the field:
--   tools/cml up R --mods modern-camera --movie leg-16-palace --cut 1200 --end-at 99999999 --pace turbo ; (frame > 1200) tools/cml test R tests/lua/camera.lua
-- The pad is a stand-in for mod.input.gamepad(); the devices themselves: tests/pads.sh.
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. detail) or '')
end
local c, h, m, P, s = mod.game.camera, mod.game.heroine, mod.mem, mod.input.PAD, modern_camera
local function f(a) return m.read_f32(a) end
local pad
local real = mod.input.gamepad
mod.input.gamepad = function() return pad or { lx = 0, ly = 0, rx = 0, ry = 0, lt = 0, rt = 0, buttons = 0, pressed = 0, slot = 0, api = 'test' } end
local function stick(x, y, b) pad = (x or y or b) and { lx = 0, ly = 0, rx = x or 0, ry = y or 0, lt = 0, rt = 0, buttons = b or 0, pressed = 0, slot = 0, api = 'test' } or nil end
local function frames(n, each) for i = 1, n do if each then each(i) end coroutine.yield() end end
local function pitch() local p = c.shown(); local e, l = p.eye, p.look
  return math.deg(math.atan2(e[2] - l[2], math.sqrt((e[1] - l[1]) ^ 2 + (e[3] - l[3]) ^ 2))) end
local function far() local p = c.shown(); local e, l = p.eye, p.look
  return math.sqrt((e[1] - l[1]) ^ 2 + (e[2] - l[2]) ^ 2 + (e[3] - l[3]) ^ 2) end
local deg = math.deg

local co = coroutine.create(function()
  check('in the field, the player has the camera', c.state() == 'free', c.state())
  c.set_lock(nil); s.pitch, s.zoom_to = 0, 1
  local walls = s.o.walls; s.o.walls = false
  frames(60)
  local a, b = c.shown().eye, c.eye()
  check('hands off = the game\'s own view', a[1] == b[1] and a[2] == b[2] and a[3] == b[3])
  check('stock tilt', math.abs(pitch() - 14) < 3, ('%.1f degrees'):format(pitch()))

  local h0, top, last = c.heading(), 0, c.heading()
  stick(1, 0)
  frames(40, function(i) if i > 1 then local d = c.wrap(c.heading() - last); if d > top then top = d end end last = c.heading() end)
  check('full right = 180 degrees a second', math.abs(deg(top) * 60 - 180) < 2, ('%.1f'):format(deg(top) * 60))
  check('to the right', c.wrap(c.heading() - h0) > 1)
  stick(); local stop = c.heading(); frames(20)
  local run = deg(c.wrap(c.heading() - stop))
  check('stops at once, does not swing back', run >= 0 and run < 8, ('%.1f degrees on'):format(run))
  check('heading and target are one', math.abs(c.wrap(c.heading() - c.heading_target())) < 1e-4)

  -- running while turning: forward stays away from the camera (her tick runs on the heading of the last picture)
  stick(0.8, 0); local worst = 0
  frames(60, function(i) mod.input.inject(P.U)
    if i > 5 and h.state() == 'free' then worst = math.max(worst, math.abs(c.wrap(h.facing() + c.heading()))) end end)
  stick(); frames(20)
  check('forward is forward while the camera turns', worst < 0.06, ('%.1f degrees off at most'):format(deg(worst)))

  s.o.walls = false
  stick(0, -1); frames(90); stick(); frames(5)
  check('looks down on her, up to 65 degrees', pitch() > 60 and pitch() < 66, ('%.1f'):format(pitch()))
  s.o.walls = true
  stick(0, 1); frames(120); stick(); frames(20)
  local e = c.shown().eye
  local g = c.ground(e[1], e[2], e[3])
  check('looks up, the eye above the ground', pitch() < -15 and g and e[2] > g, ('%.1f degrees, %.2f above it'):format(pitch(), g and e[2] - g or -99))
  -- the logic never sees it
  local ve, re = c.eye(), { f(0x9b27580), f(0x9b27584), f(0x9b27588) }
  check('retail\'s view is back between frames', math.abs(ve[1] - re[1]) < 1e-3 and math.abs(ve[2] - re[2]) < 0.1 and math.abs(ve[3] - re[3]) < 1e-3)
  frames(75, function() mod.input.inject(P.CAMERA) end); frames(5)
  check('camera button held: level again', math.abs(s.pitch) < 0.05, ('%.3f'):format(s.pitch))
  s.pitch = 0; c.set_lock(nil); s.o.walls = false; frames(30)

  local r0 = far(); s.zoom_to = 1.5; frames(60)
  check('zoom', math.abs(far() / r0 - 1.5) < 0.03, ('x %.2f'):format(far() / r0))
  s.zoom_to = 1; frames(60)
  c.set_fov(70); frames(3)
  check('field of view: 45 again for the logic', f(0x9e6dd80) == 45 and math.abs(f(0x9e6dcd0) - 1 / math.tan(math.rad(22.5))) < 1e-4)
  c.set_fov(45); frames(2)

  -- a ray down from her head finds the ground she stands on
  local x, y, z = h.pos()
  local t, ny = c.ray(x, y + 3, z, 0, -6, 0)
  check('ray', t and math.abs(y + 3 - 6 * t - h.ground()) < 0.05 and math.abs(ny) > 0.5, t and ('%.3f'):format(y + 3 - 6 * t - h.ground()))

  -- lock-on
  frames(10); mod.input.inject(P.CAMERA); frames(1); frames(6)
  local who = c.lock()
  if who then
    check('lock-on by a tap', true, 'actor ' .. who)
    local before = c.heading_target(); stick(0.5, 0); frames(20); stick(); frames(5)
    check('a slow push does not fight the lock', c.lock() == who or c.lock() == nil)
    s.o.lock_stick = 'both'; stick(0.5, 0); frames(40)
    local off = math.abs(c.wrap(c.heading() - c.heading_target()))
    check('Both: a slow push looks aside', off > 0.2 or not c.lock(), ('%.0f degrees'):format(deg(off)))
    stick(); frames(150)
    check('... and it comes back', math.abs(c.wrap(c.heading() - c.heading_target())) < 0.05 or not c.lock())
    s.o.lock_stick = 'switch'
    local seen
    stick(1, 0); frames(4, function() if bit.band(mod.input.mask(), P.S2) ~= 0 then seen = true end end)
    if bit.band(mod.input.mask(), P.S2) ~= 0 then seen = true end
    frames(20); local again = bit.band(mod.input.mask(), P.S2) ~= 0
    stick(); frames(5)
    check('a flick = one press of next target', seen and not again)
    c.set_lock(nil)
  else TEST.log[#TEST.log + 1] = '--   nobody to lock on to here' end
  -- the triggers as buttons (off by default)
  local function trigger(l, r) stick(0, 0); pad.lt, pad.rt = l, r; frames(4); return bit.band(mod.input.mask(), P.CAMERA) ~= 0, bit.band(mod.input.mask(), P.MAGIC) ~= 0 end
  local l0, r0 = trigger(1, 1)
  check('triggers: nothing while the option is off', not l0 and not r0)
  s.o.triggers = 'on'; s.claim()
  local l1, r1 = trigger(1, 0); local l2, r2 = trigger(0, 0); local l3, r3 = trigger(0, 1)
  check('left: lock on, right: magic', l1 and not r1 and not l2 and not r2 and not l3 and r3)
  check('they are taken for other mods', not mod.game.text.claim('a third', 'RT'))
  s.o.triggers = 'off'; s.claim(); stick(); frames(60); c.set_lock(nil)
  local st = m.read_i32(0x9b272e4); m.write_i32(0x9b272e4, 1)
  check('a scripted camera is left alone', c.state() == 'scripted' and not c.turn(0.1)); m.write_i32(0x9b272e4, st)
  s.o.walls = walls; mod.input.gamepad = real
  TEST.done = true
end)
mod.on_tick(function()
  if coroutine.status(co) == 'dead' then return end
  local ok, e = coroutine.resume(co)
  if not ok then check('no error', false, tostring(e)); mod.input.gamepad = real; TEST.done = true end
end)
