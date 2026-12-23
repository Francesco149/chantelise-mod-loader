-- tests/mods/tour — walk through places: one line of tour.txt each: MAP WAIT [NAME] = warp to map number MAP (0..44,
-- chantelise-foss docs/engine/maps.md) with the game's own map_warp(), wait until it is loaded and WAIT more frames, shoot.
-- `shots N STEP` after a map line = N pictures STEP frames apart.  Starts at frame `from` (--modcfg tour.from=300), in the field.
-- (mod.dir .. "tour.txt")
local ffi = require("ffi")
local warp = ffi.cast("void(__cdecl*)(int, int, int)", 0x458c70)
local list, i, from = {}, 1, tonumber(mod.config.get("from")) or 300
for l in io.lines(mod.dir .. "tour.txt") do
  local n, step = l:match("^shots%s+(%d+)%s+(%d+)")
  if n then list[#list].n, list[#list].step = tonumber(n), tonumber(step)
  else
    local m, w, name = l:match("^(%d+)%s+(%d+)%s*(%S*)")
    if m then list[#list + 1] = { map = tonumber(m), wait = tonumber(w), n = 1, step = 1, name = name ~= "" and name or "map" .. m } end
  end
end
local state, at, k, was = "idle", 0, 0, 0
local loading = function() return mod.mem.read_i32(0x9dc0fdc) ~= 0 end
mod.on_frame(function()
  local fr, e = mod.lockstep.active() and mod.lockstep.frame() or mod.frame(), list[i]
  if not e then if state ~= "done" then state = "done"; mod.log("tour: done") end return end
  if state == "idle" then
    if fr >= from and not loading() and mod.mem.read_i32(0x9b27284) == 1 then
      if mod.config.get("alive") ~= "0" then mod.mem.write_u8(0x9b273e8, 0) end
      warp(e.map, 0, 0); state = "leave"; at = fr
    end
  elseif state == "leave" then if loading() then state = "load"; was = os.clock() elseif fr > at + 400 then mod.log("tour: no warp to " .. e.map); i = i + 1; state = "idle" end
  elseif state == "load" then if not loading() then state = "wait"; at = fr + e.wait; k = 0; mod.log(("tour: %s loaded at %d"):format(e.name, fr)) end
  elseif state == "wait" and fr >= at then
    if mod.screen.shot(mod.dir .. ("shot_%s_%d.bmp"):format(e.name, k)) then
      local s = mod.gfx.interp()
      mod.log(("tour: %s #%d at %d: %d draws, matched %d, replay %.2f ms"):format(e.name, k, fr, s.draws, s.matched, s.ms_replay))
      k = k + 1; at = fr + e.step
      if k >= e.n then i = i + 1; state = "idle" end
    end
  end
end)
