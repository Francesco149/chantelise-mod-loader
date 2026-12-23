-- tests/mods/perf — pacing and the price of a replay on a real GPU: starts the save in slot 1, then for each map number in
-- --modcfg perf.maps=0,1,28 measures SECS seconds: presents and ticks a second, draws, ms a replay, how evenly the shown moment moves.
-- Then live settings there, and one Reset.  Results in cml.log ("perf:"), done.txt at the end.  tools/win_run.py.
local ffi = require("ffi")
local warp = ffi.cast("void(__cdecl*)(int, int, int)", 0x458c70)
local g, secs = mod.gfx, tonumber(mod.config.get("secs")) or 5
local function I(a) return mod.mem.read_i32(a) end
local function yield(n) for _ = 1, n or 1 do coroutine.yield() end end
local function loading() return I(0x9dc0fdc) ~= 0 or I(0x9b27430) ~= 0 end
local function measure(name)
  local a, t = g.interp(), mod.tick()
  local p0 = mod.screen.presents()
  repeat yield() until g.interp().now - a.now >= secs * 1000
  local b = g.interp()
  local dt = (b.now - a.now) / 1000
  local rep = b.replays - a.replays
  local ms = rep > 0 and (b.ms_replay * b.replays - a.ms_replay * a.replays) / rep or 0
  local tr, n, sum, sq, back = g.interp_trace(600), 0, 0, 0, 0
  for i = 2, #tr do local d = tr[i].st - tr[i - 1].st; if d < 0 then back = back + 1 end n = n + 1; sum = sum + d; sq = sq + d * d end
  local mean = n > 0 and sum / n or 0
  mod.log(("perf: %-22s presents %.1f/s ticks %.1f/s | draws %d matched %d | replay %.2f ms | step %.2f ms sd %.2f back %d | conflicts %d offscreen %d"):format(
    name, (b.presents - a.presents + b.real_presents - a.real_presents) / dt, (mod.tick() - t) / dt, b.draws, b.matched, ms, mean,
    math.sqrt(math.max(0, sq / math.max(n, 1) - mean * mean)), back, b.conflicts - a.conflicts, b.offscreen_frames - a.offscreen_frames))
end
local co = coroutine.create(function()
  local function press() for _ = 1, 3 do mod.input.inject(0x10); yield() end end
  yield(150); press(); yield(90); press()
  repeat yield() until I(0x9b27284) == 1 and not loading()
  yield(60)
  for m in (mod.config.get("maps") or "0"):gmatch("%d+") do
    if I(0x9b272dc) ~= tonumber(m) then warp(tonumber(m), 0, 0); yield(20); repeat yield() until not loading() end
    yield(120)
    mod.screen.shot(mod.dir .. "map" .. m .. ".bmp"); yield(5)
    measure("map " .. m)
  end
  if mod.config.get("apply") ~= "0" then
    local function try(name, t)
      local n0, r0 = mod.screen.applied(), mod.screen.resets()
      local t0 = g.interp().now
      g.apply(t); repeat yield() until mod.screen.applied() > n0 or mod.screen.resets() > r0
      mod.log(("perf: %s: %s, next frame after %.0f ms"):format(name, mod.screen.resets() > r0 and "Reset" or "live", g.interp().now - t0))
      yield(60); mod.screen.shot(mod.dir .. "apply_" .. name .. ".bmp"); yield(5); measure(name)
    end
    try("scale2", { scale = 2 }); try("vsync", { vsync = true })
    if mod.config.get("borderless") == "1" then try("borderless", { display = "borderless", width = 0, height = 0, scale = 1 }) end
    if mod.config.get("exclusive") == "1" then try("exclusive", { display = "exclusive" }); try("windowed", { display = "windowed", width = 1280, height = 720 }) end
  end
  local f = io.open(mod.dir .. "done.txt", "w"); f:write("done"); f:close()
end)
mod.on_frame(function()
  if coroutine.status(co) == "suspended" then
    local ok, err = coroutine.resume(co)
    if not ok then mod.log("perf: ERROR " .. tostring(err)); local f = io.open(mod.dir .. "done.txt", "w"); f:write("error"); f:close() end
  end
end)
