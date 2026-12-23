-- tests/lua/camera_lock.lua — modern-camera's "Lock-on Picks" and "Turn to the Target" with two enemies put where the choice differs: one far and in
-- the middle of the picture, one near and aside.  From the title:
--   tools/cml up R --mods modern-camera,qol --save eda1a47743de6867 ; tools/cml test R tests/lua/camera_lock.lua --timeout 300
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (' - ' .. tostring(detail)) or '')
end
local G, m, P, c, s = mod.game, mod.mem, mod.input.PAD, mod.game.camera, modern_camera
local warp = require('ffi').cast('void (__cdecl *)(int, int, int)', 0x458c70)
local function frames(n, f) for i = 1, n do if f then f(i) end coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function settled() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end
local function E(i) return 0x57fd30 + 2848 * i end
local function heal() m.write_f32(0x9c48f44, 52); m.write_i32(0x9c48f4c, 30) end
local function put(i, ahead, aside)                          -- in units before the camera and to its right
  local h, x, y, z = c.heading(), G.heroine.pos()
  local e, l = c.eye(), c.look()
  local fx, fz = l[1] - e[1], l[3] - e[3]; local n = math.sqrt(fx * fx + fz * fz); fx, fz = fx / n, fz / n
  m.write_f32(E(i) + 0x3ec, x + fx * ahead - fz * aside); m.write_f32(E(i) + 0x3f0, y); m.write_f32(E(i) + 0x3f4, z + fz * ahead + fx * aside)
end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(90)
  mod.input.inject(P.A); frames(40); mod.input.inject(P.A); frames(90)
  wait(settled, 1500); m.write_u8(0x9c3c368 + 0x3ad4 + 2, 0); warp(2, 0, 0); wait(function() return G.map.id() == 2 end); frames(20); wait(settled, 1500); frames(60)
  local l = G.enemies.list()
  for k, e in ipairs(l) do if k > 2 then m.write_i32(E(e.index) + 0x424, 0) end end
  local far_, near = l[1].index, l[2].index
  local function lock(pick)
    s.o.lock_pick = pick; c.set_lock(nil); s.locked = nil
    frames(20, function() put(far_, 16, 0); put(near, 5, 2.5); heal() end)
    mod.input.inject(P.CAMERA)
    local got
    frames(8, function() put(far_, 16, 0); put(near, 5, 2.5); heal(); got = got or c.lock() end)
    got = c.lock() or got; c.set_lock(nil); s.locked = nil; frames(30, heal)
    return got
  end
  local a = lock('stock'); check('Stock: who is nearest the middle', a == far_, ('%s of far %d, near %d'):format(tostring(a), far_, near))
  local b = lock('near'); check('Nearest: who is near', b == near, tostring(b))
  s.o.lock_pick = 'stock'
  -- a target square to the right: ticks until the camera looks at it
  local function turn(speed)
    s.o.lock_speed = speed; c.set_lock(nil); c.set_heading(c.heading(), true); frames(20, heal)
    put(near, 0.5, 8); local x, z = m.read_f32(E(near) + 0x3ec), m.read_f32(E(near) + 0x3f4)
    local h0, top, last, n = c.heading(), 0, c.heading(), nil
    c.set_lock(near)
    for i = 1, 200 do
      m.write_f32(E(near) + 0x3ec, x); m.write_f32(E(near) + 0x3f4, z); heal(); frames(1)
      local d = math.abs(c.wrap(c.heading() - last)); last = c.heading(); if d > top then top = d end
      if not n and i > 3 and math.abs(c.wrap(c.heading() - c.heading_target())) < 0.09 then n = i end
    end
    local round_ = math.deg(math.abs(c.wrap(c.heading() - h0)))
    c.set_lock(nil); frames(30, heal)
    return n or 999, math.deg(top) * 60, round_
  end
  local n1, v1, r1 = turn('stock'); local n2, v2, r2 = turn('fast')
  check('it does turn to it', r1 > 60 and r2 > 60, ('%.0f and %.0f degrees'):format(r1, r2))
  check('Fast: there much sooner', n2 * 1.6 <= n1, ('Stock %d ticks (%.0f degrees a second at most), Fast %d (%.0f)'):format(n1, v1, n2, v2))
  s.o.lock_speed = 'stock'
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
