-- tests/mods/interp_scan — hunt replay artifacts (S12.3: a sprite flicker at 144 Hz).  From lockstep frame `from`,
-- for `count` consecutive frames: real_<F>.bmp (the
-- game's frame) + a05_<F>.bmp (frame F replayed at α 0.5 from F-1).  tools/interp_scan.py flags pixels where the
-- replay matches neither neighbour.  Needs interp_census=1.  Config via --modcfg interp_scan.{from,count}.
local g = mod.gfx
local from, skip, count = tonumber(mod.config.get("from")) or 300, 0, tonumber(mod.config.get('count')) or 200
local t0, n = nil, 0
mod.on_frame(function()
  local fr = mod.lockstep.frame()
  if not t0 then
    if fr >= from then t0 = fr
    end
    return
  end
  if fr < t0 or n >= count then return end
  n = n + 1
  local F = fr - 1                     -- the frame the game target holds now
  g.interp_replay(-1, mod.dir .. ("real_%06d.bmp"):format(F))
  g.interp_replay(0.5, mod.dir .. ("a05_%06d.bmp"):format(F))
  if n == count then mod.log("interp_scan: done at " .. fr) end
end)
