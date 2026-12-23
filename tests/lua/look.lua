-- tests/lua/look.lua — every screen of the game once, for looking at (not a test: it only counts what it reached).  All mods:
--   tests/look.py R 1280x800 OUTDIR   (starts the run, sets SHOTS and ONLY, turns the pictures into PNG)
-- SHOTS = 'Z:\\...\\' : where NAME.bmp go; ONLY = nil or { name = true }: only these parts (disguise: only when asked for)
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m, P, ui = mod.game, mod.mem, mod.input.PAD, mod.ui.native
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 12) end
local function shot(n) mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end
local function part(n) return not ONLY or ONLY[n] end
local function field() return G.scene.id() == 1 and not G.scene.loading() end
local function settled() return field() and G.map.free() end
local warp = ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)
local event = ffi.cast('void (__cdecl *)(int, int, int)', 0x447400)
local HP, SLOT = 0x9c48f44, 0x9c3c368
local function heal() m.write_f32(HP, 52); m.write_i32(0x9c48f4c, 30) end
local function skip() for _ = 1, 1500 do if m.read_i32(0x9b2728c) == 0 then return end mod.input.inject(P.A); frames(1); mod.input.inject(P.MAGIC); frames(1) end end
local function go(map) warp(map, 0, 0); wait(function() return G.map.id() == map end); frames(20); return wait(settled, 1500) end
local function stand(x, z) m.write_f32(0x9c48d90, x); m.write_f32(0x9c48d98, z); frames(20) end
-- all pages of a menu with the camera's button; the first is the game's own
local function pages(prefix, shotfirst)
  local names, first = {}, ui.state().page
  for i = 1, 12 do
    local s = ui.state()
    names[#names + 1] = s.title or 'Options'
    if i > 1 or shotfirst then
      shot(prefix .. i .. '_' .. (s.title or 'Options'):gsub('%W', ''))
      local p = 0
      while p < 3 and s.title do                             -- and what is further down a long page
        for _ = 1, 5 do tap(P.D, 5) end
        local n = ui.state()
        if n.top == s.top or n.title ~= s.title then break end
        s = n; p = p + 1; shot(prefix .. i .. '_' .. (s.title or 'Options'):gsub('%W', '') .. '_' .. p)
      end
    end
    tap(P.S2, 14)
    if ui.state().page == first then break end
  end
  return names
end
local function talk(a, b, name, n)
  event(a, b, 0)
  if not check('event ' .. a .. ',' .. b, wait(function() return m.read_i32(0x9b2728c) == 1 end, 600)) then end
  frames(120)
  for i = 1, n or 1 do frames(70); shot(name .. i); if i < (n or 1) then tap(P.A, 20) end end
  for _ = 1, 1500 do if m.read_i32(0x9b2728c) == 0 then break end mod.input.inject(P.A); frames(1); mod.input.inject(P.MAGIC); frames(1) end
  check('it ends', wait(settled, 600))
end

local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(90)
  if part('title') then
    shot('01_title')
    tap(P.D); tap(P.D); tap(P.A, 60)                          -- Start, Delete, Options
    check('Options of the title', m.read_i32(0x9e9f208) == 3)
    TEST.log[#TEST.log + 1] = 'title pages: ' .. table.concat(pages('02_options_', true), ' | ')
    tap(P.B, 60); tap(P.U); tap(P.U)
  end
  tap(P.A, 60); tap(P.A, 90)                                 -- Start Game, slot 1
  check('a game', wait(function() return field() or G.scene.id() == 8 end, 1500))
  if G.scene.id() == 8 then frames(60); warp(0, 0, 0) end
  if G.map.id() ~= 0 then go(0) end
  wait(settled, 900); frames(60)
  if part('town') then
    shot('03_town')
    local n = G.money.get(); m.write_i32(SLOT + 0x20, n + 30); frames(20); guide.press(); frames(5); shot('03_town_goal'); m.write_i32(SLOT + 0x20, n)
    guide.press(); if guide.panel then guide.press() end
  end
  if part('field') then
    m.write_u8(SLOT + 0x3ad4 + 2, 0)
    check('the field', go(2)); frames(60); heal(); shot('04_field')
    guide.press(); frames(5); shot('04_field_hint'); guide.press(); frames(5); shot('04_field_answer'); guide.press(); frames(5)
    local keep = 0
    for _, e in ipairs(G.enemies.list()) do keep = keep + 1; if keep > 2 then m.write_i32(0x57fd30 + 2848 * e.index + 0x424, 0) end end
    for i, k in ipairs({ 2, 0, 2, 3, 1, 1 }) do m.write_i32(0x9c48dc4 + 4 * (i - 1), k) end
    heal(); tap(P.CAMERA, 6)
    local e = G.enemies.target()
    if e then stand(e.x + 4, e.z) end
    heal(); tap(P.ATTACK, 8); shot('05_fight')
    guide.press(); for _ = 1, 60 do mod.input.inject(P.MAGIC); heal(); frames(1) end
    shot('05_fight_everything'); guide.press(); guide.press(); frames(60); heal()
    check('a boss', go(14)); frames(240); heal(); shot('05_boss')
  end
  if part('pause') then
    if G.map.id() ~= 2 then go(2) end
    frames(150); heal()
    tap(P.PAUSE, 60)
    check('the pause menu', wait(function() return G.scene.id() == 9 end, 200)); frames(60); shot('06_pause')
    local list, n = 0x9e88740, m.read_i32(0x9e6f6f8)
    local seen = {}
    for i = 0, n - 1 do
      local ty = m.read_i32(list + 4 * m.read_i32(0x9e88778))
      if ty == 3 then
        tap(P.A, 40)
        local names = pages('07_pause' .. i .. '_', true)
        TEST.log[#TEST.log + 1] = 'pause entry ' .. i .. ': ' .. table.concat(names, ' | ')
        tap(P.B, 50)
      elseif ty ~= 0 and ty ~= 4 and ty ~= 5 then            -- equipment, items, the book …; not back, the ways out
        tap(P.A, 50); shot('07_pause' .. i .. '_type' .. ty); tap(P.B, 50)
      end
      if G.scene.id() ~= 9 then break end
      tap(P.D, 14)
    end
    for _ = 1, 4 do if G.scene.id() == 9 then tap(P.PAUSE, 60) end if G.scene.id() == 9 then tap(P.B, 60) end end
    check('out of it', wait(settled, 600))
  end
  if part('talk') then
    if G.map.id() ~= 0 then go(0) end
    talk(8, 1, '08_talk_church_', 2)
    talk(3, 1, '08_talk_', 3)
  end
  if ONLY and ONLY.disguise then                              -- Chante asleep (day, night), Elma in Elise's clothes: with --modcfg wardrobe.elise_preset=Aqua ..
    if G.map.id() ~= 0 then go(0) end
    for _, e in ipairs({ { 4, 2 }, { 5, 4 }, { 3, 4 }, { 3, 7 } }) do talk(e[1], e[2], ('13_event_%d_%d_'):format(e[1], e[2]), e[1] == 4 and 14 or 3) end
  end
  if ONLY and ONLY.fish then                                  -- the gauge as while reeling in, by her state alone
    check('water', go(18)); frames(200); shot('14_water')
    m.write_i32(0x9c48ed0, 15); m.write_i32(0x9c48ed4, 0); m.write_i32(0x9c48d68, 20); m.write_f32(0x9c48d50, 45); m.write_i32(0x9c48d58, 70); frames(3); shot('14_fishing_1'); frames(10); shot('14_fishing_2')
    m.write_i32(0x9c48ed0, 0); frames(30)
  end
  if part('shop') then
    if G.map.id() ~= 0 then go(0) end
    stand(-34, -12); tap(P.A, 5)
    check('the shop', wait(function() return G.scene.id() == 6 and not G.scene.loading() end, 600)); frames(150); shot('09_shop')
    tap(P.R, 30); shot('09_shop_2')
    for _ = 1, 4 do if G.scene.id() == 6 and G.shop.tab() < 3 then tap(P.R, 30) end end
    tap(P.A, 90)
    check('out of it', wait(settled, 900))
  end
  if part('church') then
    if G.map.id() ~= 0 then go(0) end
    m.write_u8(SLOT + 0x37bf, 1); m.write_u8(SLOT + 0x37c3, 1); m.write_u8(SLOT + 0x37c5, 0)
    stand(23, 42); tap(P.A, 30)
    if not wait(function() return G.scene.id() == 11 end, 400) then
      for _ = 1, 700 do if m.read_i32(0x9b2728c) == 0 then break end mod.input.inject(P.A); frames(1); mod.input.inject(P.MAGIC); frames(1) end
      wait(settled, 300); stand(23, 42); tap(P.A, 30)
    end
    check('the church', wait(function() return G.scene.id() == 11 and not G.scene.loading() end, 900)); frames(200); shot('10_church')
    tap(P.A, 40); shot('10_church_2')
    for _ = 1, 8 do if G.scene.id() == 11 then tap(P.B, 60) end end
    wait(settled, 900)
  end
  if part('fall') then
    if G.map.id() ~= 2 then go(2) end
    m.write_f32(HP, 0); m.write_i32(0x9c48e28, 60); m.write_i32(0x9b273e8, 1)
    check('game over', wait(function() return G.defeat.ticks() >= 119 end, 400)); shot('11_gameover'); frames(40); shot('11_gameover_question')
    tap(P.B, 5); wait(function() return G.defeat.ticks() == 0 and settled() end, 1200)
  end
  if part('map') then
    if G.map.id() ~= 0 then go(0) end
    for _ = 1, 4 do                                         -- the story may have a scene ready there first
      stand(0, -55)
      if wait(function() return G.scene.id() == 8 and not G.scene.loading() end, 300) then break end
      for _ = 1, 1500 do if m.read_i32(0x9b2728c) == 0 then break end mod.input.inject(P.A); frames(1); mod.input.inject(P.MAGIC); frames(1) end
      wait(settled, 600)
    end
    wait(function() return not G.scene.loading() end, 900); check('the world map', G.scene.id() == 8); frames(240); shot('12_worldmap')
    tap(P.A, 60); shot('12_worldmap_list')
  end
  if ONLY and ONLY.staff then                                 -- the staff roll, entered as the game enters a scene
    go(18); skip()
    local v = 'void (__cdecl *)(void)'
    ffi.cast(v, 0x461640)(); m.write_i32(0x9b27284, 3); ffi.cast(v, 0x458b10)(); ffi.cast('void (__cdecl *)(int, int)', 0x458790)(0, 17)
    check('the staff roll', wait(function() return not G.scene.loading() end, 600))
    for i = 1, 14 do frames(400); shot(('15_staff_%02d'):format(i)) end
  end
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
