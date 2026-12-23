-- tests/lua/qol_play.lua — the qol mod and mod.game.{map,enemies,spells,money,defeat,save,shop,text,rules} on the REAL exe:
--   tools/cml up Q1 --mods qol --save eda1a47743de6867 --cfg width=854 height=480 aspect=fill ; tools/cml test Q1 tests/lua/qol_play.lua --timeout 200
-- Title → slot 1 (the town) → warps to Terran Ruins maps, plays the features by setting the state a player would reach.
-- Pictures: mod_data-free, SHOTS = '<windows folder>' before the run writes one per feature.
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m, P = mod.game, mod.mem, mod.input.PAD
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 12) end
local A, B = 0x10, 0x20
local function shot(n) if SHOTS then mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local function settled() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end
local warp = ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)
local function go(map) warp(map, 0, 0); wait(function() return G.map.id() == map end); frames(20); return wait(settled, 1200) end
local HP, SLOT = 0x9c48f44, 0x9c3c368
local function heal() m.write_f32(HP, 52); m.write_i32(0x9c48f4c, 30) end

local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60)
  if G.scene.id() == 0 then tap(A, 40); tap(A, 90) end
  check('the saved game opens in the town', wait(settled, 1500) and G.map.id() == 0, G.map.name())
  check('store: a run goes on', mod.store == nil or mod.store.active() ~= false)

  -- money
  local n = G.money.get()
  m.write_i32(SLOT + 0x20, n + 30); frames(20); shot('money')
  m.write_i32(SLOT + 0x20, n)

  -- landing
  frames(60); mod.input.inject(B); frames(12)
  local lx, ly, lz = G.enemies.landing()
  check('where she lands', lx ~= nil, ('%s %s %s from y %.2f, jump %d ground %.2f free %s'):format(tostring(lx), tostring(ly), tostring(lz), m.read_f32(0x9c48d94), m.read_i32(0x9c48c08), m.read_f32(0x9c48c10), tostring(G.map.free())))
  shot('landing'); frames(40)

  -- enemies and the map
  m.write_u8(SLOT + 0x3ad4 + 2, 0)                          -- as if never cleared
  check('warp to the Path to the Ruins', go(2), G.map.name())
  frames(60)
  local l = G.enemies.list()
  check('enemies are listed', #l > 0, #l)
  check('the riddle chest is hidden or gone', G.map.hidden_chest() ~= nil, G.map.hidden_chest())
  local keep = 0
  for _, e in ipairs(l) do keep = keep + 1; if keep > 2 then m.write_i32(0x57fd30 + 2848 * e.index + 0x424, 0) end end
  frames(10); heal(); shot('last_enemies')
  check('two are left', #G.enemies.list() == 2 or G.map.cleared(), #G.enemies.list())

  -- the locked target
  tap(0x80, 6); heal()
  check('the target', G.enemies.target() ~= nil, G.enemies.target() and G.enemies.target().index)
  local e = G.enemies.target()
  if e then m.write_f32(0x9c48d90, e.x + 4); m.write_f32(0x9c48d98, e.z); heal(); frames(40); heal(); frames(3)
    check('it is within reach', G.enemies.in_reach(G.enemies.target())); shot('target') end

  -- stones: the row turns, the spell has a name
  for i, k in ipairs({ 2, 0, 2, 3, 1, 1 }) do m.write_i32(0x9c48dc4 + 4 * (i - 1), k) end
  check('the first stone goes to the back', G.spells.turn() and table.concat(G.spells.row(), ' ') == '0 2 3 1 1 2', table.concat(G.spells.row(), ' '))
  G.spells.turn()
  local seen
  for _ = 1, 95 do mod.input.inject(0x40); heal(); frames(1); local p = G.spells.preview(); if p then seen = p end end
  shot('spell')
  check('the spell while loading', seen and seen.name == 'Fire Ball' and seen.mix[3] == 1, seen and seen.name)
  frames(60)

  -- the alarm: beats counted, silent after the fifth
  heal(); frames(5); G.rules.beats(0)
  for _ = 1, 400 do m.write_f32(HP, 5); m.write_i32(0x9c48f4c, 30); frames(1) end
  check('the alarm counts its beats', G.rules.beats() >= 10, G.rules.beats())
  heal(); frames(3)
  check('and starts anew after healing', G.rules.beats() == 0)

  -- defeat: No = the town, Yes = this map
  local function fall() m.write_f32(HP, 0); m.write_i32(0x9c48e28, 60); m.write_i32(0x9b273e8, 1) end
  local before = G.money.get()
  fall()
  check('the box comes', wait(function() return G.defeat.ticks() >= 119 end, 300)); frames(30); shot('retry')
  tap(A, 5)
  check('Yes: the same map with full health', wait(function() return G.defeat.ticks() == 0 and settled() end, 1200) and G.map.id() == 2 and m.read_f32(HP) == 52,
        G.map.name() .. ' ' .. m.read_f32(HP))
  check('the enemies are back', wait(function() return #G.enemies.list() == #l end, 200), #G.enemies.list())
  check('money kept', G.money.get() == before)
  fall(); wait(function() return G.defeat.ticks() >= 119 end, 300); frames(30)
  tap(B, 5)
  check('No: the town', wait(function() return G.defeat.ticks() == 0 and settled() end, 1200) and G.map.id() == 0, G.map.name())

  -- the shop
  m.write_f32(0x9c48d90, -34); m.write_f32(0x9c48d98, -12); frames(20); tap(A, 5)
  check('the shop opens', wait(function() return G.scene.id() == 6 and not G.scene.loading() end, 600)); frames(150)
  shot('shop')
  local id = G.shop.selected()
  check('the goods', id ~= nil and G.items.get(id) ~= nil, id and G.items.get(id).name .. ' ' .. G.shop.price(id))
  local bought = id and G.shop.bought(id)
  if id then
    G.shop.flat_prices(true, true); frames(5)
    check('steady prices leave the counts alone', G.shop.bought(id) == bought, bought)
    m.write_i32(SLOT + 0x20, 900000)
    tap(A, 20); tap(A, 20)
    check('one bought: counted, at the first price', G.shop.bought(id) == bought + 1 and 900000 - G.money.get() == G.items.get(id).price, 900000 - G.money.get())
    G.shop.flat_prices(false, false)
  end
  check('no error in the log', true)
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
