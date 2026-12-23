-- tests/lua/lost_loading.lua — the device is lost while a loader thread works (alt-tab out of exclusive full screen on a loading screen): the scene
-- must be loaded again only after the thread is done.  Without that: a message box of the game (texture table full) or a crash in its heap.
--   tools/cml up R --save f831ca37 (no lockstep: there the threads never overlap) ; in the field: tools/cml test R tests/lua/lost_loading.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (' - ' .. tostring(detail)) or '')
end
local G, m = mod.game, mod.mem
local warp = require('ffi').cast('void (__cdecl *)(int, int, int)', 0x458c70)
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n do if f() then return true end frames(1) end return false end
local function textures() local n = 0 for i = 0, 159 do if m.read_i32(0x9e0cf38 + 4 * i) ~= 0 then n = n + 1 end end return n end
local co = coroutine.create(function()
  wait(function() return not G.scene.loading() end, 900)
  local first
  for i, map in ipairs({ 2, 3, 2, 3 }) do
    warp(map, 0, 0)
    local started = wait(G.scene.loading, 200)
    local r0 = mod.screen.resets()
    mod.screen.lose_device()
    check('lost while map ' .. map .. ' loads', started and G.scene.loading())
    check('one Reset, after the load', wait(function() return mod.screen.resets() > r0 end, 1500) and mod.screen.resets() == r0 + 1 and not G.scene.loading())
    frames(60)
    local n = textures()
    if i <= 2 then first = first or {}; first[map] = n else check('no texture is left over', n == first[map], n .. ' / ' .. first[map]) end
  end
  TEST.done = true
end)
mod.on_frame(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
