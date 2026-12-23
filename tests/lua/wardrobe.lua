-- tests/lua/wardrobe.lua — the recolour half of mod.assets and the mod wardrobe on the real exe, from the title screen:
--   tools/cml up R --save aa25900b --mods wardrobe --cfg width=854 height=480 aspect=fill ; tools/cml test R tests/lua/wardrobe.lua
-- (a save whose slot 1 is in use)
TEST = { done = false, fail = 0, pass = 0, log = {} }
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail and (' - ' .. detail) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local P = mod.input.PAD
local function press(b, n) for _ = 1, n or 1 do mod.input.inject(b); frames(8) end end
local ui, m, A, W = mod.ui.native, mod.mem, mod.assets, wardrobe
local function I(a) return m.read_i32(a) end
local function st() return ui.state() end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local ELISE, CHANTE, WINGS, PAUSE = 'bmp/chr/chr00.bmp', 'bmp/chr/chr01.bmp', 'bmp/chr/chr02.bmp', 'bmp/status_up.tga'
local function H(p) return A.hash(p) or 'nil' end

local co = coroutine.create(function()
  check('loaded', W and #W.mine.elise == 10 and #W.mine.chante == 7 and #W.order == 9)
  wait(function() return I(0x9b27284) == 0 and I(0x9b27434) == 0 and I(0x9e9f20c) > 60 end)
  local e0, c0, w0 = H(ELISE), H(CHANTE), H(WINGS)
  check('the sheets are in memory at the title', e0 ~= 'nil' and c0 ~= 'nil' and w0 ~= 'nil', e0)
  check('all original: nothing was transformed', A.stats().transforms == 0)
  local opt
  for i = 0, I(0x9e9f1f4) - 1 do if I(0x9e9f1d8 + 4 * i) == 2 then opt = i end end
  press(P.D, opt); press(P.A)
  check('title Options open', wait(function() return I(0x9e9f208) == 3 and I(0x9e9f204) == 10 end)); frames(5)
  press(P.U)
  for _ = 1, 8 do if st().title == 'Wardrobe' then break end press(P.R) end
  check('the Wardrobe page', st().title == 'Wardrobe')
  press(P.D, 2); press(P.R); frames(12)
  check('Outfit, Right: the first preset, on both sisters', W.cfg.get('elise_preset') == W.order[1] and W.cfg.get('chante_preset') == W.order[1])
  check('all three sheets recoloured', H(ELISE) ~= e0 and H(CHANTE) ~= c0 and H(WINGS) ~= w0)
  TEST.at = 'title'; frames(TEST_PAUSE or 1)
  press(P.D, 2); press(P.R); frames(12)
  local cols = W.colours()
  check('a region changed: Custom, her other colours kept', W.cfg.get('elise_preset') == 'Custom' and cols.elise_eyes == W.palettes[W.order[1]].elise_eyes
        and cols.elise_hair ~= W.palettes[W.order[1]].elise_hair, tostring(cols.elise_hair))
  check("Chante keeps the preset", W.cfg.get('chante_preset') == W.order[1])
  W.set('elise_hair', '#c0262c')
  press(P.C); press(P.R)
  check('Button 3, Right: the hue turns', W.colours().elise_hair ~= '#c0262c' and st().row == 3, W.colours().elise_hair)
  press(P.U, 3); press(P.R)
  check('Sister: the rows are Chante\'s', #W.page.rows == 3 + 7 + 1 and st().row == 0)
  TEST.at = 'chante'; frames(TEST_PAUSE or 1)
  press(P.D, 1); local c1 = H(CHANTE); local e1 = H(ELISE)
  W.cfg.set('match', false); press(P.R); frames(12)
  check('without Match only Chante changes', H(CHANTE) ~= c1 and H(ELISE) == e1 and W.cfg.get('elise_preset') == 'Custom')
  press(P.U, 2)                                       -- round to the last row? the header first
  for _ = 1, 14 do if st().row == #W.page.rows - 1 then break end press(P.D) end
  press(P.A); frames(14)
  check('Reset: original again, byte for byte', H(ELISE) == e0 and H(CHANTE) == c0 and H(WINGS) == w0 and next(W.colours()) == nil)
  W.cfg.set('match', true); W.wear('elise', 'Midnight'); frames(12)
  local hm = H(ELISE)
  local r0 = mod.screen.resets()
  mod.screen.lose_device()
  check('device reset', wait(function() return mod.screen.resets() > r0 end, 300)); frames(20)
  check('the colours survive it', H(ELISE) == hm and hm ~= e0, H(ELISE))
  press(P.B); wait(function() return I(0x9e9f204) == 0 end, 60); frames(20)
  press(P.U, opt); press(P.A); wait(function() return I(0x9e9f204) == 10 end); frames(5); press(P.A)
  check('in the game', wait(function() return I(0x9b27284) == 1 and not mod.game.scene.loading() and I(0x9b27434) == 0 end, 1500))
  frames(60)
  check('recoloured in the field', H(ELISE) == hm)
  TEST.at = 'field'; frames(TEST_PAUSE or 1)
  local n0 = A.stats().plans
  check("the pause picture's regions are found before it is needed", wait(function() return A.stats().plans == 4 end, 300) and not A.slot(PAUSE),
        ('%d, then %d plans'):format(n0, A.stats().plans))
  press(P.Y); wait(function() return I(0x9b27284) == 9 end); frames(30)
  local s0 = H(PAUSE)
  check('the pause picture is in memory', s0 ~= 'nil', s0)
  local t0, clock = A.stats(), os.clock()
  W.wear('elise', 'Sakura'); W.apply()
  local ms = (os.clock() - clock) * 1000
  frames(12)
  check('a preset in the pause menu recolours it', H(PAUSE) ~= s0)
  check('with its segmentation kept', A.stats().plans == t0.plans and A.stats().plan_bytes < 16 * 2 ^ 20,
        ('%d plans, %d KB, all in memory reloaded in %.0f ms'):format(t0.plans, t0.plan_bytes / 1024, ms))
  TEST.at = 'pause'; frames(TEST_PAUSE or 1)
  W.reset(); frames(12)
  check('Reset in the field', H(ELISE) == e0)
  TEST.done = true
end)
mod.on_frame(function()
  if coroutine.status(co) ~= 'dead' then
    local ok, e = coroutine.resume(co)
    if not ok then check('no Lua error', false, tostring(e)); TEST.done = true end
  end
end)
