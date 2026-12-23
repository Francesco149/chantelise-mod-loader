-- tests/lua/win_pad.lua — a pad plugged in, used and pulled out while the game runs, on Windows:
--   tools/win_run.py TAG --mods modern-camera --save eda1a47743de6867 --secs 100 --cfg display=windowed --during tests/win_pad.ps1 --test tests/lua/win_pad.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local G, cam = mod.game, mod.game.camera
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for i = 1, n or 900 do if f() then return i end frames(1) end return false end
local function pad() return mod.input.gamepad() end
local function eye() local p = cam.shown(); return math.atan2(p.eye[1] - p.look[1], p.eye[3] - p.look[3]) end
local function turn(a, b) local d = math.abs(a - b); return math.min(d, 2 * math.pi - d) end
local function paused() return G.scene.id() == 1 and mod.mem.read_i32(0x9e9f204) ~= 0 end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60)
  mod.input.inject(0x10); frames(40); mod.input.inject(0x10); frames(60)
  wait(function() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end, 1500)
  check('no pad at first', pad() == nil)
  local a = eye(); frames(120); check('the camera rests', turn(a, eye()) < 0.01, turn(a, eye()))
  check('plugged in while playing', wait(function() return pad() ~= nil end, 2400), pad() and pad().api)
  frames(60); a = eye(); frames(60); check('at rest nothing turns', turn(a, eye()) < 0.01, turn(a, eye()))
  wait(function() return pad() and pad().rx > 0.5 end, 600); a = eye(); frames(60)
  check('the right stick turns the camera', turn(a, eye()) > 0.3, turn(a, eye()))
  wait(function() return pad() and math.abs(pad().rx) < 0.1 end, 600); frames(30)
  check('Start is seen', wait(function() return pad() and pad().buttons ~= 0 end, 600)); frames(100)
  wait(function() return pad() and pad().buttons ~= 0 end, 600); frames(60)
  check('pulled out', wait(function() return pad() == nil end, 900)); frames(20)
  a = eye(); frames(60); check('and nothing keeps turning', turn(a, eye()) < 0.01, turn(a, eye()))
  check('plugged in again', wait(function() return pad() ~= nil end, 900))
  wait(function() return pad() and pad().rx < -0.5 end, 600); a = eye(); frames(40)
  check('and it turns the other way', turn(a, eye()) > 0.2, turn(a, eye()))
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
