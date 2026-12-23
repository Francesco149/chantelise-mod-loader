-- tests/lua/movie.lua — the opening movie on the real exe, from the title screen (pictures: tests/movie.py):
--   tools/cml up R --cfg width=1280 height=800 aspect=fill display=borderless ; tools/cml test R tests/lua/movie.lua
-- Works with backend=d3d8 too (no lost-device part), and with opening=stock (the skip only).
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. detail) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local m, op, P = mod.mem, mod.game.opening, mod.input.PAD
local function I(a) return m.read_i32(a) end
local function st() return op.state() end
local own = st().mode ~= 'stock'
local IDLE, PAGE, CHOSEN = 0x9e9f1fc, 0x9e9f208, 0x9e9f200
local function title() return wait(function() return I(0x9b27284) == 0 and I(0x9b27434) == 0 and I(0x9e9f20c) > 60 end) end
local function begin()
  if not op.play() then return false end
  return wait(function() local s = st(); return s.playing and (not own or s.shown > 5) end, 1200)
end
local function back(name)                                 -- the title goes on and nothing was chosen
  local over = wait(function() return not st().playing end, 60)
  frames(40)
  check(name, over and I(PAGE) == 0 and I(CHOSEN) == 0 and I(IDLE) > 0 and I(IDLE) < 120, ('%s; idle %d chosen %d'):format(st().last, I(IDLE), I(CHOSEN)))
end

local co = coroutine.create(function()
  title(); frames(30)
  local s0 = st()
  check('not playing at the title', not s0.playing and not s0.own)
  check('it starts', begin())
  local s = st()
  if own then
    check('through our device', s.own and s.w == 640 and s.h == 480 and math.abs(s.dur - 228.1) < 0.5, ('%dx%d %.1f s'):format(s.w, s.h, s.dur))
    local p0, n0 = s.pos, s.shown; frames(120); s = st()
    check('it runs', s.pos > p0 + 0.5 and s.shown > n0 + 10, ('%.2f -> %.2f s, %d pictures, last one %.0f ms old'):format(p0, s.pos, s.shown - n0, s.late_ms))
  end
  mod.input.inject(P.X); back('X skips it')
  for _, b in ipairs{ 'JUMP', 'PAUSE' } do
    if P[b] then check('again', begin()); mod.input.inject(P[b]); back(b .. ' skips it') end
  end
  check('again', begin()); frames(20); mod.input.inject(P.D); frames(20)
  check('a direction does not', st().playing); op.stop(); back('stop()')
  if own and mod.screen.info().backend == 9 then
    check('again', begin())
    local r0 = mod.screen.resets()
    mod.screen.lose_device()
    local a = st()
    wait(function() return st().shown > a.shown + 20 end, 900)
    s = st()
    check('a lost device is reset, the movie goes on', s.playing and s.shown > a.shown + 20 and mod.screen.resets() == r0 + 1,
      ('%d -> %d pictures, resets %s'):format(a.shown, s.shown, mod.screen.resets() - r0))
    local g = mod.screen.info()
    mod.gfx.apply{ width = 800, height = 600 }
    wait(function() return mod.screen.info().out_w == 800 end, 600)
    a = st(); frames(60); s = st()
    check('a new size during it', mod.screen.info().out_w == 800 and s.playing and s.shown > a.shown, ('%dx%d'):format(mod.screen.info().out_w, mod.screen.info().out_h))
    mod.gfx.apply{ width = g.out_w, height = g.out_h }
    wait(function() return mod.screen.info().out_w == g.out_w end, 600)
    frames(30); op.stop(); back('and back to the title')
  end
  if own then                                              -- its natural end: the last seconds only
    check('again', begin() and op.seek(225))
    local over = wait(function() return not st().playing end, 900)
    frames(40)
    check('its own end', over and st().last:sub(1, 5) == 'ended' and I(IDLE) < 120, st().last)
  end
  TEST.done = true
end)
mod.on_frame(function()
  if TEST.done or coroutine.status(co) == 'dead' then return end
  local ok, e = coroutine.resume(co)
  if not ok then check('no error', false, tostring(e)); TEST.done = true end
end)
