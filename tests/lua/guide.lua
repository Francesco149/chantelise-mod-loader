-- mod.game.places and the mod guide on the real exe, from the title screen, with a Chapter 5 save:
--   tools/cml up R --save 17667fb639ba7290 --mods guide --cfg width=854 height=480 aspect=fill keepactive=1
--   tools/cml test R tests/lua/guide.lua --timeout 200
-- Warps about and breaks things in this run only (the save on disk is never written).
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local ffi = require('ffi')
local P, m, ui = mod.game.places, mod.mem, mod.ui.native
local I, W = m.read_i32, m.write_i32
local PAD = mod.input.PAD
local function press(b, n) for _ = 1, n or 1 do mod.input.inject(b); frames(8) end end
local function warp(kind)
  W(0x9b272b0, 0); W(0x9dbe610, 0)
  local map = ffi.cast('int (__cdecl *)(int)', 0x468770)(kind)
  ffi.cast('int (__cdecl *)(int, int, int)', 0x458c70)(map, 0, 0)
  ffi.cast('int (__cdecl *)(void)', 0x46ea50)()
  frames(20)
  local ok = wait(function() W(0x9c48f4c, 1000); return P.here() == kind and mod.game.map.free() end, 1800)
  frames(90)
  return ok
end
local function break_things(kind, n)
  for i = 0, 99 do
    local o = 0x9ce3728 + 668 * i
    if n > 0 and I(o + 0x88) == kind and I(o + 0x264) == 0 then W(o + 0x264, 1); n = n - 1 end
  end
end
local function text() local _, lines = guide.lines(550) local t = {} for _, l in ipairs(lines) do t[#t + 1] = l[1] end return table.concat(t, ' ') end

local co = coroutine.create(function()
  -- the title: Start Game, slot 1, on into the town
  wait(function() return I(0x9b27284) == 0 and I(0x9e9f20c) > 60 end)
  press(PAD.A); frames(60); press(PAD.A); frames(60); press(PAD.A)
  check('in the town', wait(function() return I(0x9b27284) == 1 and mod.game.map.free() and mod.game.map.id() == 0 end, 1800))

  -- the list
  local list, taken, total = P.list(), P.total()
  taken, total = P.total()
  check('forty hidden chests in seven areas', #list == 40 and total == 40 and #P.areas() == 7, #list)
  check('the game\'s order and names', list[2].kind == 2 and list[2].name == 'Path to the Ruins' and list[8].name == 'Insect King\'s Lair', list[2].name .. ' / ' .. list[8].name)
  local s, n = 0x9c3c368 + 17068 * I(0x9b272ac), 0
  for _, st in ipairs(list) do if m.read_u8(s + 0x3738 + st.kind) == 2 then n = n + 1 end end
  check('taken is the save\'s byte', n == taken, taken)
  check('the story stands at the palace', P.story().id == 'palace', P.story().id)
  check('no place in the town', P.here() == nil and P.progress() == nil)
  guide.press()
  check('in the town the button says where next', guide.panel and text():find('Sealed Palace') ~= nil, text())
  guide.press()
  check('and closes on the second press', guide.panel == nil)

  -- Grand Staircase: the torches
  check('warp to the Grand Staircase', warp(4))
  local o = P.progress()
  check('torches to put out', o and o.type == 'count' and o.what == 'torches' and o.have == 0 and o.need == 9, o and o.have)
  check('chest hidden', P.chest(4) == 'hidden', P.chest(4))
  guide.press()
  check('first press: the nudge', guide.panel and guide.panel.step == 1 and text():find('dark') ~= nil, text())
  guide.press()
  check('second press: the answer with the live count', guide.panel.step == 2 and text():find('torch') and text():find('0 of 9'), text())
  break_things(3, 5); frames(5)
  check('the count follows', P.progress().have == 5 and text():find('5 of 9'), text())
  break_things(3, 4); frames(10)
  check('the chest appears', P.chest(4) == 'appeared' and mod.game.map.hidden_chest() == 'closed', P.chest(4))
  check('the panel says so', text():find('chest is here') ~= nil, text())
  guide.press()
  check('third press: closed', guide.panel == nil)

  -- a spoiled condition
  check('warp to the Tomb', warp(27))
  check('dry so far', P.progress().type == 'dry')
  W(0x9c48ec4, 5); frames(3)
  local p = P.progress()
  check('wet: failed, with the way out', p.type == 'failed' and p.why == 'wet' and p.retry == 'reenter', p.why)
  guide.press()
  check('the nudge says it is spoiled', text():find('Spoiled') ~= nil, text())
  guide.press()
  check('the answer says why', text():find('wet') ~= nil, text())
  guide.press()

  -- the switches
  local cfg = guide.config
  cfg.set('hints', 'off'); guide.press()
  check('hints off: the button does nothing', guide.panel == nil)
  cfg.set('hints', 'nudge'); guide.press(); guide.press()
  check('nudge only: one step', guide.panel == nil)
  cfg.set('hints', 'all')

  -- every answer fits under the map and above the row of stones, with the longest live lines a panel can have
  local worst, which = 0, 0
  local kinds = {}
  for _, st in ipairs(P.list()) do kinds[#kinds + 1] = st.kind end
  local W2 = 372 - 36
  for _, k in ipairs(kinds) do
    local h = guide.texts.places[k]
    local n = #ui.wrap(h.solution, W2, 0.85) + (guide.texts.rod[k] and #ui.wrap(guide.texts.ui.rod, W2, 0.85) or 0)
    local longest = 0
    for _, s in pairs(guide.texts.progress.failed) do longest = math.max(longest, #ui.wrap(s, W2, 0.85)) end
    n = n + math.max(2, longest)
    if n > worst then worst, which = n, k end
  end
  local bottom = 158 + 60 + 21 * worst
  check('the tallest answer ends above y 390', bottom <= 390, ('kind %d: %d lines, bottom %d'):format(which, worst, bottom))

  -- the page in the pause menu
  press(PAD.PAUSE); wait(function() return I(0x9b27284) == 9 end); frames(30)
  local hub
  for i = 0, I(0x9e6f6f8) - 1 do if I(0x9e88740 + 4 * i) == 3 then hub = i end end
  for _ = 1, 8 do if I(0x9e88778) == hub then break end press(PAD.U) end
  press(PAD.A); wait(function() return I(0x9e8877c) == 10 end, 60); frames(8)
  local st = ui.state()
  check('the Guide page opens', st.host == 'hub' and st.title == 'Guide', st.title)
  local rows = guide.page.rows
  check('Next, this place, the areas, the total', rows[1].label:find('Sealed Palace') and rows[2].label == 'This stage' and rows[#rows].label == 'All chests', rows[1].label)
  check('the cursor is on this place', ui.state().row == 1, ui.state().row)
  press(PAD.A); frames(5)
  check('its hint page, cursor on the nudge', guide.view[1] == 'stage' and guide.view[2] == 27 and ui.state().row == 1, guide.view[1])
  press(PAD.A); check('nudge', guide.view[3] == 1)
  press(PAD.A); check('answer', guide.view[3] == 2)
  press(PAD.A); check('hidden again', guide.view[3] == 0)
  press(PAD.C); frames(3)
  check('Button 3 goes back', guide.view[1] == 'top', guide.view[1])
  press(PAD.D, 2); press(PAD.A); frames(3)
  check('an area: its stages', guide.view[1] == 'area' and #guide.page.rows >= 2, guide.view[1])
  press(PAD.B); frames(20); press(PAD.B)
  check('out again', wait(function() return I(0x9b27284) == 1 end, 90))
  TEST.done = true
end)
mod.on_tick(function()
  if coroutine.status(co) == 'suspended' then
    local ok, err = coroutine.resume(co)
    if not ok then TEST.fail = TEST.fail + 1; TEST.log[#TEST.log + 1] = 'ERROR ' .. tostring(err); TEST.done = true end
  end
end)
return 'started'
