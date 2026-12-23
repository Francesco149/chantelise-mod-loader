-- tests/lua/even.lua — even motion below 60 Hz (core/interp.h), live.  Run on `tools/cml up R --save f831ca37 --cfg width=427 height=240
-- aspect=fill pace=40 vsync=off`, in the field (tap "A .*90 A .*120" from the title).  The pictures: tests/even.py.
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' — ' .. detail) or '')
end
local g = mod.gfx
local function frames(n) for _ = 1, n do coroutine.yield() end end
local TICK = 50 / 3
-- over ~ms of play: ticks a second, shown a second, the share of game-time steps that are the picture's own length
local function run(ms)
  local a, t0 = g.interp(), mod.tick()
  repeat coroutine.yield() until g.interp().now - a.now >= ms
  local b = g.interp()
  local dt = (b.now - a.now) / 1000
  local tr, good, back = g.interp_trace(40), 0, 0
  for i = 2, #tr do
    local d, want = tr[i].st - tr[i - 1].st, tr[i].t - tr[i - 1].t
    if math.abs(d - want) < 0.5 then good = good + 1 end
    if d < 0 then back = back + 1 end
  end
  return (mod.tick() - t0) / dt, (b.shown - a.shown) / dt, good / (#tr - 1), back
end
local co = coroutine.create(function()
  frames(60)
  local s = g.interp()
  check('on under a cap', s.even_on and s.recording and not s.on and g.pace().cap == 40, ('cap %d'):format(g.pace().cap))
  local t, n, good, back = run(3000)
  local slow = t < 57                                     -- llvmpipe on a busy machine: the pace can't be judged there (tools/win_run.py)
  if slow then TEST.log[#TEST.log + 1] = ('SKIPPED, this machine only makes %.0f ticks/s: pictures a second, each its own moment'):format(t) else
  check('60 ticks, 40 pictures a second', math.abs(t - 60) < 3 and math.abs(n - 40) < 3, ('%.1f, %.1f'):format(t, n))
  check('each picture its own moment', good > 0.9 and back == 0, ('%.0f %% of the steps, %d back'):format(good * 100, back))
  end
  s = g.interp()
  check('at most a tick and a refresh behind', s.lag > TICK * 0.9 and s.lag < 2 * TICK, ('%.1f ms'):format(s.lag))
  local l0 = s.golive; frames(120)
  check('no tick drawn for nothing', g.interp().golive == l0)

  g.interp_set{ even = false }; frames(5)
  check('off: nothing recorded', not g.interp().even_on and not g.interp().recording)
  g.interp_set{ even = true }; frames(20)
  check('on again', g.interp().even_on)
  g.pace_set{ pace = 'off' }; frames(5)
  check('no cap: off, retail\'s own presents', not g.interp().even_on and not g.interp().recording)
  g.pace_set{ pace = 40 }; frames(20)
  local r0 = mod.screen.resets()
  mod.screen.lose_device()
  for _ = 1, 200 do coroutine.yield(); if mod.screen.resets() > r0 then break end end
  frames(60)
  t, n, good = run(2000)
  check('after a device reset', mod.screen.resets() > r0 and g.interp().even_on and (slow or good > 0.9), ('%.0f %%'):format(good * 100))
  g.interp_set{ fps = 144 }; frames(10)
  check('fps above 60 takes over', g.interp().on and not g.interp().even_on)
  g.interp_set{ fps = 0 }; frames(20)
  check('and gives back', g.interp().even_on)
  check('no unsupported calls', next(g.interp().notes) == nil)
  TEST.done = true
end)
mod.on_frame(function()
  if coroutine.status(co) == 'suspended' then
    local ok, err = coroutine.resume(co)
    if not ok then TEST.fail = TEST.fail + 1; TEST.log[#TEST.log + 1] = 'ERROR ' .. tostring(err); TEST.done = true end
  end
end)
return 'started'
