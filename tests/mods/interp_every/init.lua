-- tests/mods/interp_every — under lockstep the live replays are off (they run on the real clock): this replays every tick's frame at
-- three moments instead, as `fps=180` would.  For `cml det … --cfg-b interp_census=1 --mods interp_every`: replaying changes nothing.
mod.on_frame(function() for a = 1, 3 do mod.gfx.interp_replay(a / 4) end end)
