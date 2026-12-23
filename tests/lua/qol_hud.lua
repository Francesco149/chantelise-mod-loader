-- tests/lua/qol_hud.lua — qol's own marks keep to the game's HUD pieces at any width and any hud=: "n left" and the rim point to the map, the
-- spell's name to the stones, the money to the equipment; arrows inside the picture.  SHOTS = folder: two pictures.
--   tools/cml up Q6 --mods qol --save eda1a47743de6867 --modcfg qol.boss_gauge=true --cfg width=1920 height=1080 aspect=fill hud=100
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m = mod.game, mod.mem
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 14) end
local function shot(n) if SHOTS then mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local function settled() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end
local function go(map) ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)(map, 0, 0); wait(function() return G.map.id() == map end); frames(20); return wait(settled, 2000) end
local SLOT = 0x9c3c368
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60); tap(0x10, 40); tap(0x10, 60)
  check('the game starts', wait(settled, 1500))
  m.write_u8(SLOT + 0x3ad4 + 18, 0); go(16)
  local px, pz, far, fd = m.read_f32(0x9c48d90), m.read_f32(0x9c48d98), nil, 0
  for _, e in ipairs(G.enemies.list()) do local d = (e.x - px) ^ 2 + (e.z - pz) ^ 2; if d > fd then far, fd = e, d end end
  for _, e in ipairs(G.enemies.list(true)) do if e.index ~= far.index then m.write_i32(0x57fd30 + 2848 * e.index + 0x424, 0) end end
  wait(function() return m.read_i32(0x57cdf0) <= 0 end, 400)
  for i, k in ipairs({ 2, 2, 0, 3, 1, 1 }) do m.write_i32(0x9c48dc4 + 4 * (i - 1), k) end
  local h = math.atan2(far.x - px, far.z - pz) + 1.9
  for i = 1, 60 do
    m.write_f32(0x9c48ee8, h); m.write_f32(0x9e6dd7c, h); m.write_i32(0x9c48f4c, 30); mod.input.inject(0x40)
    if i == 40 then m.write_i32(SLOT + 0x20, 4900) end
    frames(1)
  end
  local a, info = qol.arrows()[1], mod.screen.info()
  local half = 240 * info.out_w / info.out_h
  check('the arrow is in the picture', a and math.abs(a[2] - 320) < half - 10, a and ('%.0f of %.0f'):format(a[2] - 320, half))
  shot('hud')
  go(7); frames(300); check('the boss gauge', qol.boss() ~= nil); shot('hud_boss')
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
