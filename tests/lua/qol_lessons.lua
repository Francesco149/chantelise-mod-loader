-- tests/lua/qol_lessons.lua — qol's "Slimes Within Reach": the first lessons with slimes that are chased and struck all round the ring she is
-- kept in, row off and on; then the lessons to their end, the way on, and the plains' hidden chest.
--   tools/cml up N1 --mods qol --movie leg-01-plains --cut 3340 --end-at 99999999 --cfg mute=1 draw=0 width=160 height=120
--   tools/cml test N1 tests/lua/qol_lessons.lua --timeout 400
TEST = { done = false, fail = 0, pass = 0, log = {} }
local G, m, cfg = mod.game, mod.mem, qol.cfg
local r, f, w = m.read_i32, m.read_f32, m.write_f32
local P = mod.input.PAD
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(fn, n) for _ = 1, n or 900 do if fn() then return true end frames(1) end return false end
local STAGE, LINE, ACTORS, X, Y, Z = 0x9b272a8, 0x9dbe650, 0x9dbe668, 0x9c48d90, 0x9c48d94, 0x9c48d98
local CX, CZ, HERS, LINE_AT = 40, -95, 28, 31
local REACH = HERS + 5 + 1.2                                      -- the first blow's reach and a slime's own size
local function rec(i) return 0x57fd30 + 2848 * i end
local function out(x, z) return math.sqrt((x - CX) ^ 2 + (z - CZ) ^ 2) end
local function slimes(kind)
  local t = {}
  for i = 0, 127 do local e = rec(i); if r(e + 0x424) == 1 and r(e + 0x420) == (kind or 11) then t[#t + 1] = e end end
  return t
end
local function towards(x, z)                                      -- the pad's directions, as the camera stands
  local a = math.atan2(x - f(X), z - f(Z)) + f(0x9e6dd7c)
  local b = 0
  if math.cos(a) > .38 then b = b + P.U elseif math.cos(a) < -.38 then b = b + P.D end
  if math.sin(a) > .38 then b = b + P.L elseif math.sin(a) < -.38 then b = b + P.R end
  return b
end
local function nearest(l)
  local best, bd
  for _, e in ipairs(l) do local d = math.sqrt((f(e + 0x3ec) - f(X)) ^ 2 + (f(e + 0x3f4) - f(Z)) ^ 2); if not bd or d < bd then best, bd = e, d end end
  return best, bd
end
local s                                                          -- what one stretch of play saw
local function look()
  for _, e in ipairs(slimes()) do
    local x, z = f(e + 0x3ec), f(e + 0x3f4)
    local d = out(x, z)
    s.n, s.max = s.n + 1, math.max(s.max, d)
    if d > REACH then s.far = s.far + 1; if not s.was[e] then s.times = s.times + 1; s.was[e] = true end elseif d < REACH - 1 then s.was[e] = nil end
    local p = s.at[e]
    if p then s.step = math.max(s.step, math.sqrt((x - p[1]) ^ 2 + (z - p[2]) ^ 2)) end
    s.at[e] = { x, z }
  end
end
local function hunt(ticks, hp, stop)                              -- runs to the nearest slime and strikes
  s = { n = 0, max = 0, far = 0, times = 0, step = 0, was = {}, at = {} }
  for t = 1, ticks do
    local l = slimes()
    if stop and #l == 0 then return true end
    if hp then for _, e in ipairs(l) do w(e + 0x428, hp) end end
    local e, d = nearest(l)
    if e and (d > 2.5 or t % 14 == 0) then mod.input.inject(towards(f(e + 0x3ec), f(e + 0x3f4)) + ((d < 5 and t % 14 == 0) and P.ATTACK or 0)) end
    frames(1)
    look()
  end
  return #slimes() == 0
end
local function told() return ('%.1f %% of the time out of reach, %d times, furthest %.1f, biggest step %.2f'):format(100 * s.far / math.max(1, s.n), s.times, s.max, s.step) end

local function lessons()                                          -- the magic part, as the texts ask for it
  local t = 0
  return wait(function()
    t = t + 1
    local line = r(LINE)
    if r(STAGE) == 2 then return true end
    look()
    if line == 27 or line == 34 then                              -- a stone on the ground: there, attack
      for i = 0, r(0x57fd08) - 1 do
        local p = 0x9cd2808 + 128 * i
        if r(p + 0x28) >= 0 and r(p + 0x28) <= 3 then
          local d = math.sqrt((f(p) - f(X)) ^ 2 + (f(p + 8) - f(Z)) ^ 2)
          mod.input.inject((d > 1 and towards(f(p), f(p + 8)) or 0) + (d < 2.4 and t % 20 < 2 and P.ATTACK or 0))
          return
        end
      end
    elseif line == 29 then if t % 90 < 3 then mod.input.inject(P.MAGIC) end
    elseif line == 37 then if t % 200 < 90 then mod.input.inject(P.MAGIC) end
    elseif line == 47 then
      local e, d = nearest(slimes())
      if e then mod.input.inject(towards(f(e + 0x3ec), f(e + 0x3f4)) + ((d < 5 and t % 14 == 0) and P.ATTACK or 0)) elseif t % 40 < 2 then mod.input.inject(P.ATTACK) end
    elseif t % 40 < 2 then mod.input.inject(P.ATTACK) end
  end, 20000)
end

local co = coroutine.create(function()
  check('the fight at the end of the first lesson', wait(function() return r(LINE) == 23 and #slimes() == 5 end, 600) and r(STAGE) == 0, #slimes())
  check('the row is on by default', cfg.get('tutorial') == true and cfg.preset_value('stock', 'tutorial') == false)

  -- new ones that the lesson calls while she stands at the edge and looks out
  for _, on in ipairs({ false, true }) do
    cfg.set('tutorial', on)
    w(X, CX + 27.9); w(Z, CZ); w(0x9c48ee8, -math.pi / 2); w(0x9e6dd7c, -math.pi / 2); frames(2)
    local had = {}; for _, e in ipairs(slimes()) do had[e] = true end
    m.write_i32(ACTORS, 10); frames(2); m.write_i32(ACTORS, 0)
    local n, far = 0, 0
    for _, e in ipairs(slimes()) do if not had[e] then n = n + 1; far = math.max(far, out(f(e + 0x3ec), f(e + 0x3f4))); m.write_i32(e + 0x424, 0) end end
    if on then check('on: new ones stand inside from the start', n == 5 and far <= LINE_AT + .01, n .. ', furthest ' .. far)
    else check('off: new ones appear outside', n == 5 and far > REACH, n .. ', furthest ' .. far) end
  end

  cfg.set('tutorial', false)
  hunt(3600, 1000)
  check('off: slimes get where she cannot reach', s.far > 0 and s.max > REACH, told())

  -- switched on while some are outside: they walk in
  for k, e in ipairs(slimes()) do local a = k * 1.2; w(e + 0x3ec, CX + 37 * math.sin(a)); w(e + 0x3f4, CZ + 37 * math.cos(a)); w(e + 0x410, f(e + 0x3ec)); w(e + 0x418, f(e + 0x3f4)); w(e + 0x3f8, 0); w(e + 0x400, 0) end
  cfg.set('tutorial', true)
  s = { n = 0, max = 0, far = 0, times = 0, step = 0, was = {}, at = {} }
  look(); s.step = 0
  for _ = 1, 90 do frames(1); look() end
  s.max = 0; look()
  check('switched on: those outside come in at a walk', s.max <= LINE_AT + .01 and s.step < .25, ('after 1.5 s furthest %.1f, biggest step %.2f'):format(s.max, s.step))
  hunt(3600, 1000)
  check('on: never out of reach', s.far == 0 and s.max <= LINE_AT + .01, told())

  -- one on the line, she at her own limit: the first blow meets it
  local e = slimes()[1]
  for _, o in ipairs(slimes()) do if o ~= e then m.write_i32(o + 0x424, 0) end end
  for a = 0, 5 do
    frames(60); wait(function() return G.heroine.state() == 'free' end, 200)
    m.write_i32(e + 0x430, 120)
    local sx, sz = math.sin(a), math.cos(a)
    w(e + 0x3ec, CX + 30.95 * sx); w(e + 0x3f4, CZ + 30.95 * sz); w(e + 0x410, CX + 20 * sx); w(e + 0x418, CZ + 20 * sz); w(e + 0x3f8, 0); w(e + 0x400, 0); w(e + 0x428, 1000)
    m.write_i32(0x9c48ee0, -1); w(X, CX + 27.9 * sx); w(Z, CZ + 27.9 * sz); w(0x9c48ee8, -a); w(0x9e6dd7c, -a); frames(20)
    for _ = 1, 3 do mod.input.inject(towards(f(e + 0x3ec), f(e + 0x3f4))); frames(1) end mod.input.inject(P.ATTACK); frames(25)
    check(('a blow from inside meets one on the line (%d)'):format(a), f(e + 0x428) < 1000 and out(f(e + 0x3ec), f(e + 0x3f4)) <= LINE_AT + .01, ('hp %.0f, she %.1f, it %.1f out, %.1f apart, facing %.2f'):format(f(e + 0x428), out(f(X), f(Z)), out(f(e + 0x3ec), f(e + 0x3f4)), math.sqrt((f(e + 0x3ec) - f(X)) ^ 2 + (f(e + 0x3f4) - f(Z)) ^ 2), f(0x9c48ee4)))
  end

  -- to the end: "beat them all", the event, the magic lesson, the last five, out on the plains
  for _, e in ipairs(slimes()) do w(e + 0x428, 5) end
  check('all of them beaten', hunt(6000, nil, true), told())
  local t = 0
  check('then the event and the lesson about magic', wait(function() t = t + 1; if t % 20 < 2 then mod.input.inject(P.ATTACK) end return r(STAGE) == 1 end, 6000))
  s = { n = 0, max = 0, far = 0, times = 0, step = 0, was = {}, at = {} }
  check('the lesson about magic goes to its end', lessons(), 'line ' .. r(LINE))
  check('and no slime was out of reach in it', s.far == 0 and s.max <= LINE_AT + .01, told())

  -- the plains after the lessons: nothing is held, the riddle works
  check('she is free', wait(function() return G.map.free() end, 900))
  local far2, purple = 0, {}
  for _, e in ipairs(slimes()) do far2 = math.max(far2, out(f(e + 0x3ec), f(e + 0x3f4))) end
  frames(60)
  for _, e in ipairs(slimes(12)) do purple[#purple + 1] = out(f(e + 0x3ec), f(e + 0x3f4)) end
  check('the four purple slimes stand at their place, far outside', #purple == 4 and math.min(unpack(purple)) > 190, purple[1])
  check('the green ones too', #slimes() == 22 and far2 > 250, #slimes() .. ', ' .. far2)
  wait(function() return r(0x9b27398) >= 960 end, 300)
  local before = G.map.hidden_chest()
  for _, e in ipairs(slimes(12)) do m.write_i32(e + 0x424, 0) end
  check('the hidden chest rises when they are gone', wait(function() return G.map.hidden_chest() == 'closed' end, 300) and before == 'hidden', tostring(before) .. ' → ' .. tostring(G.map.hidden_chest()))
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
