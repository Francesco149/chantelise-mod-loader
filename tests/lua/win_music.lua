-- tests/lua/win_music.lua — starts slot 1 and stands still for 210 s (the town's music is 93 s long): is there a silent pass?  How loud it was: peaks.txt.
--   tools/win_run.py TAG --mods modern-camera --save eda1a47743de6867 --secs 260 --timeout 240 --cfg display=windowed --test tests/lua/win_music.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local G = mod.game
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for i = 1, n or 900 do if f() then return i end frames(1) end return false end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60)
  mod.input.inject(0x10); frames(40); mod.input.inject(0x10); frames(60)
  local ok = wait(function() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end, 1500)
  TEST[ok and 'pass' or 'fail'] = 1
  frames(210 * 60)
  TEST.log[1] = ('map %d, tick %d'):format(G.map.id(), mod.tick()); TEST.done = true
end)
mod.on_tick(function() if not TEST.done then local ok, e = coroutine.resume(co); if not ok then TEST.fail = 1; TEST.log[1] = tostring(e); TEST.done = true end end end)
