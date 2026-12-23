-- tests/lua/ui.lua — mod.ui.native on the real exe, from the title screen:
--   tools/cml up R --save SHA --mods ui_demo --cfg width=854 height=480 aspect=fill ; tools/cml test R tests/lua/ui.lua
-- (a save whose slot 1 is in use: the second half opens the pause menu in the field)
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. detail) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local P = mod.input.PAD
local function press(b, n) for _ = 1, n or 1 do mod.input.inject(b); frames(8) end end
local function hold(b, n) for _ = 1, n do mod.input.inject(b); frames(1) end; frames(8) end
local ui, m = mod.ui.native, mod.mem
local function I(a) return m.read_i32(a) end
local function st() return ui.state() end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local v = ui_demo

local co = coroutine.create(function()
  check('pages registered', st().pages == 3 and v ~= nil, ('pages %d'):format(st().pages))
  wait(function() return I(0x9b27284) == 0 and I(0x9b27434) == 0 and I(0x9e9f20c) > 60 end)
  local opt                                              -- the main menu's row of item 2
  for i = 0, I(0x9e9f1f4) - 1 do if I(0x9e9f1d8 + 4 * i) == 2 then opt = i end end
  press(P.D, opt); press(P.A)
  check('title Options open', wait(function() return I(0x9e9f208) == 3 and I(0x9e9f204) == 10 end))
  frames(5)
  check('starts on the game page', st().host == 'title' and st().page == 0 and not st().header)
  local music = I(0x9c5a94c)
  press(P.L); check('the game page edits its value', I(0x9c5a94c) == music - 1); press(P.R)
  local function sum()                                   -- both copies of the three saves, the options
    local h = 0
    for _, r in ipairs{ { 0x9c3c368, 3 * 17068 }, { 0x9c4e140, 3 * 17068 }, { 0x9c5a940, 0x40 } } do
      for a = r[1], r[1] + r[2] - 4, 4 do h = (h * 33 + m.read_u32(a)) % 4294967291 end
    end
    return h
  end
  local before = sum()
  press(P.D, 2)
  hold(P.U, 60)
  check('a held Up stops at the first row', not st().header and I(0x9e9f210) == 0)
  press(P.U)
  check('Up on row 0: the header', st().header and I(0x9e9f210) == 0)
  press(P.R)
  check('Right: the mod page, its header', st().page == 1 and st().header and st().title == 'Demo Page' and v.opened == 1)
  press(P.D)
  check('Down: first row', st().row == 0 and not st().header)
  press(P.R)
  check('Right steps a choice', v.size == 3 and v.changed == 1)
  press(P.C)
  check('Button 3 puts the default back', v.size == 2)
  press(P.D); press(P.A)
  check('Button 1 switches a toggle', v.flag == false)
  press(P.D); press(P.R, 2)
  check('a number steps', v.n == 4)
  press(P.D); press(P.R)
  check('a greyed row is dead', I(0x9c5a94c) == music)
  press(P.D, 4)
  check('scrolled to the last row', st().row == 7 and st().top == 3, ('row %d top %d'):format(st().row, st().top))
  press(P.A)
  check('Button 1 presses a button; toast', v.pressed == 1 and #ui.toasts() == 1)
  press(P.D)
  check('the title goes round', st().row == 0 and st().top == 0)
  check('the game values are untouched', I(0x9c5a94c) == music)
  -- the mouse: messages to the game's window, places in 640 x 480
  local ffi = require('ffi')
  pcall(ffi.cdef, 'int __stdcall PostMessageA(void *, unsigned, unsigned, long); int __stdcall GetClientRect(void *, long *);')
  local u, hw = ffi.load('user32'), ffi.cast('void *', I(0x9e6f65c))
  local rc = ffi.new('long[4]'); u.GetClientRect(hw, rc)
  local function mouse(msg, x, y, w)
    local k = rc[3] / 480
    u.PostMessageA(hw, msg, w or 0, math.floor((x - 320) * k + rc[2] / 2) + 65536 * math.floor(y * k)); frames(6)
  end
  mouse(0x200, 200, 266 + 28 * 2 + 10)
  check('mouse: pointing chooses a row', st().row == 2, 'row ' .. st().row)
  mouse(0x201, 420, 266 + 28 * 2 + 10, 1); mouse(0x202, 420, 266 + 28 * 2 + 10)
  check('mouse: a click on the value steps it', v.n == 4.5, tostring(v.n))
  mouse(0x20a, 420, 266 + 28 * 2 + 10, 0x10000 * (65536 - 120))
  check('mouse: the wheel scrolls', st().top == 1 and st().row == 3, ('row %d top %d'):format(st().row, st().top))
  local x = 320 + ui.measure('Demo Page') / 2 + 22
  mouse(0x200, x, 240); mouse(0x201, x, 240, 1); mouse(0x202, x, 240)
  check('mouse: the header\'s arrow', st().page == 0 and st().header)
  press(P.L); press(P.D)
  press(P.B)
  check('Button 2 closes Options', wait(function() return I(0x9e9f204) == 0 end, 60) and v.closed == 2, 'closed ' .. v.closed)
  check('saves and options as before the page was used', sum() == before)
  frames(20); press(P.A)
  wait(function() return I(0x9e9f208) == 3 and I(0x9e9f204) == 10 end); frames(5)
  check('opens on the game page again', st().page == 0 and not st().header)
  press(P.B); wait(function() return I(0x9e9f204) == 0 end, 60); frames(10)

  press(P.U, opt); press(P.A); wait(function() return I(0x9e9f204) == 10 end); frames(5); press(P.A)
  check('in the game', wait(function() return I(0x9b27284) == 1 and not mod.game.scene.loading() and I(0x9b27434) == 0 end, 1500))
  local drawn = {}
  for _, w in ipairs{ 'field', 'pause', 'top' } do ui.on_draw(function() drawn[w] = (drawn[w] or 0) + 1 end, w) end
  frames(60)
  check('on_draw field once a frame', math.abs((drawn.field or 0) - 60) <= 2 and not drawn.pause, tostring(drawn.field))
  press(P.Y)
  wait(function() return I(0x9b27284) == 9 end); frames(30)
  local n = I(0x9e6f6f8)
  check('the entry stands in the list', n == 8 and I(0x9e88740 + 16) == 3 and I(0x9e88740 + 20) == 3, 'rows ' .. n)
  press(P.U, 3)
  check('on our entry', I(0x9e88778) == 5)
  press(P.A); wait(function() return I(0x9e8877c) == 10 end, 60); frames(5)
  check('our entry opens its page', st().host == 'hub' and st().title == 'Demo Entry' and not st().header)
  press(P.A)
  check('its toggle', v.flag == true)
  press(P.B)
  check('Button 2 closes it, the menu stays', wait(function() return I(0x9e8877c) == 0 end, 60) and I(0x9b27284) == 9)
  frames(20); press(P.U); press(P.A); wait(function() return I(0x9e8877c) == 10 end, 60); frames(5)
  check('Options: the game page', st().host == 'pause' and st().page == 0)
  press(P.U); press(P.R); press(P.D)
  check('its mod page', st().title == 'Demo Page' and st().row == 0)
  press(P.D, 7); press(P.D)
  check('the pause page does not go round', st().row == 7 and st().top == 2, ('row %d top %d'):format(st().row, st().top))
  press(P.B); wait(function() return I(0x9e8877c) == 0 end, 60); frames(20); press(P.B)
  check('back in the field', wait(function() return I(0x9b27284) == 1 end, 60) and (drawn.pause or 0) > 0)
  check('the pad words are the game\'s own again', m.read_u16(0x9e6d7fc) == 0)
  TEST.done = true
end)
mod.on_frame(function()
  if coroutine.status(co) == 'suspended' then
    local ok, err = coroutine.resume(co)
    if not ok then TEST.fail = TEST.fail + 1; TEST.log[#TEST.log + 1] = 'ERROR ' .. tostring(err); TEST.done = true end
  end
end)
return 'started'
