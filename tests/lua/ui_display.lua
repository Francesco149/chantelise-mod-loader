-- tests/lua/ui_display.lua — the mod `display` (../chantelise-mods) through its page, on the title:
--   tools/cml up R --save SHA --mods display --cfg width=854 height=480 aspect=fill ; tools/cml test R tests/lua/ui_display.lua
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. detail) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local P, m = mod.input.PAD, mod.mem
local function press(b, n) for _ = 1, n or 1 do mod.input.inject(b); frames(8) end end
local function I(a) return m.read_i32(a) end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function changes() return mod.screen.resets() + mod.screen.applied() end   -- a window's settings change without a Reset (soft_apply)
local function settled(r0) return wait(function() return changes() > r0 and not mod.gfx.wanted().pending end, 300) end
local st = mod.ui.native.state
local function row(n) while st().row < n do press(P.D) end while st().row > n do press(P.U) end end
local function info() return mod.screen.info() end
local co = coroutine.create(function()
  wait(function() return I(0x9b27284) == 0 and I(0x9b27434) == 0 and I(0x9e9f20c) > 60 end)
  local opt
  for i = 0, I(0x9e9f1f4) - 1 do if I(0x9e9f1d8 + 4 * i) == 2 then opt = i end end
  press(P.D, opt); press(P.A); wait(function() return I(0x9e9f204) == 10 end); frames(4)
  press(P.U); press(P.R); press(P.D)
  check('the page', st().title == 'Display Settings')
  local r0, w0 = changes(), info().out_w
  row(1); press(P.R)
  check('a resolution waits', changes() == r0 and info().out_w == w0)
  press(P.A)
  check('Button 1 applies it', settled(r0) and info().out_w ~= w0, info().out_w .. 'x' .. info().out_h)
  r0 = changes(); row(3); press(P.R)
  check('aspect 4:3 at once', settled(r0) and not info().wide)
  r0 = changes(); press(P.C)
  check('Button 3: Auto again', settled(r0) and mod.gfx.wanted().aspect == 'fill')
  r0 = changes(); row(2); press(P.R); press(P.A)
  check('render scale 2x', settled(r0) and info().scale == 2)
  r0 = changes(); row(0); press(P.R); press(P.A)
  check('borderless', settled(r0) and info().display == 'borderless', info().out_w .. 'x' .. info().out_h)
  row(8); press(P.A); check('fog off', I(0x9b27690) == 1); press(P.C); check('fog on', I(0x9b27690) == 0)
  row(9); press(P.L); check('the counter on', I(0x9b27628) == 0)
  row(7); press(P.R); check('frame rate', mod.gfx.interp().fps ~= 0, tostring(mod.gfx.interp().fps))
  check('the page still stands after the resets', st().title == 'Display Settings' and I(0x9e9f208) == 3)
  TEST.done = true
end)
mod.on_frame(function()
  if coroutine.status(co) == 'suspended' then
    local ok, err = coroutine.resume(co)
    if not ok then TEST.fail = TEST.fail + 1; TEST.log[#TEST.log + 1] = 'ERROR ' .. tostring(err); TEST.done = true end
  end
end)
return 'started'
