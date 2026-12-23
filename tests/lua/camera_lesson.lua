-- tests/lua/camera_lesson.lua — modern-camera's tip in the first lessons: the two balloons "If you're using a gamepad … / or with the right-hand
-- joystick!" say what the mod adds, for a pad, the keyboard, W A S D on, and not under Stock.  The script's own line counter is set back to
-- see each case (tests only).  SHOTS = folder: pictures of each.
--   tools/cml up N2 --mods modern-camera,qol --movie leg-01-plains --cut 2700 --end-at 99999999 --cfg mute=1 width=1280 height=800 aspect=fill
TEST = { done = false, fail = 0, pass = 0, log = {} }
local m, cfg, text = mod.mem, modern_camera.cfg, mod.game.text
local r, P = m.read_i32, mod.input.PAD
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(fn, n) for _ = 1, n or 900 do if fn() then return true end frames(1) end return false end
local LINE, TICKS = 0x9dbe650, 0x9dbe654
local function said()                                             -- the balloon's rows
  local t = {}
  for i = 0, r(0x57cdc4) - 1 do t[#t + 1] = m.read_cstr(0x57c9a4 + 256 * i) end
  return table.concat(t, ' / '), t
end
local function shot(n) if SHOTS then frames(110); mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local pad                                                         -- what is in her hands, as mod.game.text.pad() would say
text.pad = function() return pad end

local seen, all = {}, {}                                          -- every balloon of the whole lesson
local heard
mod.on_tick(function() local s = said(); if s ~= heard then heard = s; all[#all + 1] = s end end)
local function count(p) local n = 0; for _, s in ipairs(all) do if s:find(p) then n = n + 1 end end return n end
local function on()                                               -- reads, then presses on
  frames(45); mod.input.inject(P.ATTACK); frames(1)
end
local function two(name)                                          -- → both balloons
  m.write_i32(LINE, 15); m.write_i32(TICKS, 0); m.write_i32(0x9dbe660, 0)
  if not wait(function() return r(LINE) == 16 end, 200) then return '?', '?' end
  local a, ta = said(); shot(name .. '1'); on()
  if not wait(function() if r(LINE) == 16 then mod.input.inject(P.ATTACK); frames(2) end return r(LINE) == 17 end, 200) then return a, '?' end
  local b, tb = said(); shot(name .. '2')
  for _, t in ipairs({ ta, tb }) do for _, l in ipairs(t) do if #l > 28 then check('a row fits', false, l) end end; if #t > 4 then check('four rows', false, #t) end end
  return a, b
end

local STOCK1 = "If you're using a gamepad, / you can also swing the / camera around by using / the shoulder buttons"
local STOCK2 = 'or with the right-hand / joystick!'
local co = coroutine.create(function()
  -- the script itself comes to them once: behind the camera lesson, before the jumpstep
  pad = false
  check('the lesson about the camera', wait(function() return r(LINE) == 14 end, 300), r(LINE))
  local t = 0
  check('goes on to the jumpstep', wait(function()
    t = t + 1
    if r(LINE) == 14 then mod.input.inject(P.CAMERA) elseif t % 50 < 2 then mod.input.inject(P.ATTACK) end
    return r(LINE) == 18
  end, 1500), r(LINE))
  check('the tip came once, in the two balloons about the camera', count('mouse, sis!') == 1 and count('W A S D') == 1 and count('gamepad') == 0, table.concat(all, ' | '))

  local a, b = two('keys')
  check('keyboard: the mouse', a:find('mouse') and not a:find('gamepad'), a)
  check('keyboard: W A S D and where', b:find('W A S D') and b:find('Options, Camera'), b)
  cfg.set('wasd', true); frames(2)
  a, b = two('wasd')
  check('W A S D on already: not offered', a:find('mouse') and not b:find('W A S D') and b:find('wheel'), b)
  cfg.set('wasd', false)
  pad = true
  a, b = two('pad')
  check('pad: the shoulder buttons as the game has them', a == STOCK1, a)
  check('pad: the right stick', b:find('right stick') and b:find('tilt'), b)
  cfg.set('stick', false); frames(2)
  a, b = two('nostick')
  check('pad, right stick off: the game\'s words', a == STOCK1 and b == STOCK2, b)
  cfg.set('stick', true)
  -- she takes up the pad between the two: still one sentence
  pad = false
  m.write_i32(LINE, 15); m.write_i32(TICKS, 0); wait(function() return r(LINE) == 16 end, 200); pad = true
  wait(function() if r(TICKS) > 40 then mod.input.inject(P.ATTACK) end return r(LINE) == 17 end, 200)
  check('the second goes with the first', said():find('W A S D') ~= nil, (said()))
  pad = false
  cfg.set('mouse', false); frames(2)
  a, b = two('nomouse')
  check('keyboard, mouse look off: the game\'s words', a == STOCK1 and b == STOCK2, b)
  cfg.apply_preset('stock'); frames(2)
  for _, p in ipairs({ true, false }) do
    pad = p
    a, b = two('stock')
    check('Stock, ' .. (p and 'pad' or 'keyboard') .. ': the game\'s words', a == STOCK1 and b == STOCK2, b)
  end
  cfg.apply_preset('modern'); frames(2)

  -- on to the end of the lesson: never again
  all = {}
  check('the first slimes', wait(function()
    t = t + 1
    if r(LINE) == 19 then mod.input.inject(P.U + (t % 60 < 3 and P.ATTACK + P.JUMP or 0)) elseif t % 50 < 2 then mod.input.inject(P.ATTACK) end
    return r(LINE) >= 23
  end, 4000), r(LINE))
  check('not again', count('mouse, sis!') == 0 and count('W A S D') == 0, #all .. ' balloons')
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
