-- tests/lua/qol_rows.lua — the qol rows that qol_play / _save / _retry leave out: automatic pick-up, the last-enemy arrows, boss gauge, steady
-- sale value, the Preset row and Restore a Save through the page.
--   tools/cml up Q4 --mods qol --save eda1a47743de6867 --cfg width=854 height=480 aspect=fill ; tools/cml test Q4 tests/lua/qol_rows.lua --timeout 400
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m, cfg, fs, ui = mod.game, mod.mem, qol.cfg, mod.fs, mod.ui.native
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 14) end
local function shot(n) if SHOTS then mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local R, L, U, D, A = 1, 2, 4, 8, 0x10
local HP, SLOT, X, Y, Z = 0x9c48f44, 0x9c3c368, 0x9c48d90, 0x9c48d94, 0x9c48d98
local function settled() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end
local function go(map)
  ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)(map, 0, 0)
  wait(function() return G.map.id() == map end); frames(20); return wait(settled, 2000)
end
local function start() wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60); tap(A, 40); tap(A, 60); return wait(settled, 1500) end
local function safe() m.write_f32(HP, 52); m.write_i32(0x9c48f4c, 30) end

-- one pick-up in slot 0 (kinds 0..3 stones, 4..6 coins of 100, 50, 10; state 0 flies, 1 lies)
local P = 0x9cd2808
local function put(kind, dx, dy, dz, state, age)
  if m.read_i32(0x57fd08) == 0 then m.write_i32(0x57fd08, 1) end
  for i = 0, 31 do m.write_i32(P + 4 * i, 0) end
  m.write_f32(P, m.read_f32(X) + dx); m.write_f32(P + 4, m.read_f32(Y) + dy); m.write_f32(P + 8, m.read_f32(Z) + dz)
  m.write_f32(P + 0x30, 1); m.write_i32(P + 0x38, state); m.write_i32(P + 0x2c, age or 0); m.write_i32(P + 0x28, kind)
end
local function there() return m.read_i32(P + 0x28) ~= -1 end
local function clear() m.write_i32(P + 0x28, -1); for i = 0, 5 do m.write_i32(0x9c48dc4 + 4 * i, -1) end end
local function row() return table.concat(G.spells.row(), ' ') end

local function pickup()
  go(2)
  for _, e in ipairs(G.enemies.list(true)) do if e.index > 0 then m.write_i32(0x57fd30 + 2848 * e.index + 0x424, 0) end end
  safe()
  for _, c in ipairs({ { 'off', false, false }, { 'items', true, false }, { 'coins', false, true }, { 'both', true, true } }) do
    cfg.set('pickup', c[1]); frames(3); clear()
    put(2, 1, 0, 1, 1); frames(30); safe()
    check('pick-up ' .. c[1] .. ': a stone', there() == not c[2] and row() == (c[2] and '2' or ''), row())
    clear(); local n = G.money.get()
    put(5, 5, 1, 5, 0, 100); frames(120); safe()
    check('pick-up ' .. c[1] .. ': a coin 7 away', G.money.get() - n == (c[3] and 50 or 0) and there() == not c[3], G.money.get() - n)
  end
  clear(); for i = 0, 5 do m.write_i32(0x9c48dc4 + 4 * i, i % 4) end
  local full = row()
  put(2, 1, 0, 1, 1); frames(30); safe()
  check('six stones held: the seventh stays', there() and row() == full, row())
  clear(); put(2, 1, 0, 1, 1)
  for _ = 1, 30 do m.write_i32(0x9b273a4, 0); safe(); frames(1) end
  check('a script holds her: it stays', there() and row() == '')
  m.write_i32(0x9b273a4, -1); frames(10)
  -- a wall: the nearest one round her in the town, she 1.6 before it, the stone .7 behind it
  clear(); go(0)
  local ray, t, hit = ffi.cast('int (__cdecl *)(float, float, float, float, float, float, float *, void *)', 0x42f110), ffi.new('float[1]'), ffi.new('char[128]')
  local best
  for a = 0, 31 do
    local dx, dz = math.sin(a * math.pi / 16) * 80, math.cos(a * math.pi / 16) * 80
    if ray(m.read_f32(X), m.read_f32(Y) + 1, m.read_f32(Z), dx, 0, dz, t, hit) ~= 0 and math.abs(ffi.cast('float *', hit)[1]) < .1 and (not best or t[0] < best.t) then
      best = { t = t[0], dx = dx / 80, dz = dz / 80 }
    end
  end
  check('a wall in the town', best ~= nil, best and best.t * 80)
  if best then
    local d = best.t * 80 - 1.6
    m.write_f32(X, m.read_f32(X) + best.dx * d); m.write_f32(Z, m.read_f32(Z) + best.dz * d); frames(5)
    ray(m.read_f32(X), m.read_f32(Y) + 1, m.read_f32(Z), best.dx * 4, 0, best.dz * 4, t, hit)
    local w = t[0] * 4 + .5
    put(3, best.dx * w, 0, best.dz * w, 1); frames(30)
    check('behind the wall: it stays', w < 2.4 and there() and row() == '', ('%.2f away'):format(w))
    clear(); put(3, -best.dx * w, 0, -best.dz * w, 1); frames(30)
    check('as far on her side: taken', not there() and row() == '3', row())
  end
  cfg.set('pickup', 'off'); frames(3)
  check('off again: nothing worn, nothing forced', m.read_i32(0x9c48f0c) == 0 and m.read_i32(0x9c48f10) == 0)
  clear()
end

local function arrows()
  m.write_u8(SLOT + 0x3ad4 + 18, 0)
  check('the Wetlands', go(16), G.map.name())
  local px, pz = m.read_f32(X), m.read_f32(Z)
  local far, fd = nil, 0
  for _, e in ipairs(G.enemies.list()) do local d = (e.x - px) ^ 2 + (e.z - pz) ^ 2; if d > fd then far, fd = e, d end end
  for _, e in ipairs(G.enemies.list(true)) do if e.index ~= far.index then m.write_i32(0x57fd30 + 2848 * e.index + 0x424, 0) end end
  check('one far enemy', math.sqrt(fd) > 144, math.sqrt(fd))
  local bearing = math.atan2(far.x - px, far.z - pz)
  local seen = 0
  for k = 0, 3 do
    local h = bearing + k * math.pi / 2 + .35
    for _ = 1, 70 do m.write_f32(0x9c48ee8, h); m.write_f32(0x9e6dd7c, h); safe(); frames(1) end
    wait(function() return m.read_i32(0x57cdf0) <= 0 end, 300)        -- the place's name is gone
    local e = G.enemies.get(far.index)
    -- the view matrix itself: right of the camera (vx), above it (vy), in front (RH: vz < 0)
    local M = ffi.cast('float *', 0x9e6dc7c)
    local vx = e.x * M[0] + (e.y + 1) * M[4] + e.z * M[8] + M[12]
    local vz = e.x * M[2] + (e.y + 1) * M[6] + e.z * M[10] + M[14]
    local a = qol.arrows()[1]
    local vis = vz < 0 and math.abs(vx / vz) < .6
    local txt = ('view %.0f, %.0f arrow %s'):format(vx, vz, a and ('%.0f, %.0f angle %.2f'):format(a[2], a[3], a[4]) or 'none')
    if a then
      seen = seen + 1
      check('heading ' .. k .. ': the arrow is on the enemy\'s side', (a[2] - 320) * vx > 0 and (vz < 0 or a[3] > 240), txt)
      check('heading ' .. k .. ': its tip points outward', -math.sin(a[4]) * (a[2] - 320) - math.cos(a[4]) * (a[3] - 240) > 0)
    else check('heading ' .. k .. ': none while it is in the picture', vis, txt) end
    shot('arrow' .. k)
  end
  check('arrows were seen', seen >= 2, seen)
end

local function bosses()
  cfg.set('boss_gauge', true)
  for _, map in ipairs({ 7, 14 }) do
    go(map); wait(function() return qol.boss() ~= nil end, 900); safe()
    local parts = {}
    for _, e in ipairs(G.enemies.list(true)) do parts[#parts + 1] = ('%d:%d/%d'):format(e.kind, e.hp, e.max) end
    local b = qol.boss()
    check(map .. ': a gauge', b ~= nil, table.concat(parts, ' '))
    if b then
      local at = 0x57fd30 + 2848 * b.index + 0x428
      check(map .. ': of a boss, full', m.read_i32(0x5249f8 + 100 * b.kind) == 1 and b.hp == b.max, b.kind .. ' ' .. b.hp)
      m.write_f32(at, b.max / 2); safe(); frames(3)
      check(map .. ': half', qol.boss() and math.abs(qol.boss().hp - b.max / 2) < 1); shot('boss' .. map)
      m.write_f32(HP, 0); m.write_i32(0x9c48e28, 60); m.write_i32(0x9b273e8, 1); frames(5)
      check(map .. ': gone when she falls', qol.boss() == nil)
      wait(function() return qol.asking() == 'ask' end, 400); frames(30); tap(A, 5)
      wait(function() return G.defeat.ticks() == 0 and G.scene.id() == 1 and not G.scene.loading() end, 1500)
      wait(settled, 1500); wait(function() return qol.boss() ~= nil end, 900)
      b = qol.boss()
      check(map .. ': full again after a retry', b and b.hp == b.max, b and b.hp)
      if b then m.write_f32(0x57fd30 + 2848 * b.index + 0x428, 0); safe(); frames(3) end
      local q = qol.boss()
      check(map .. ': gone when it is beaten', q == nil or q.hp <= 0, q and q.kind .. ' ' .. q.hp)
    end
  end
  cfg.set('boss_gauge', false)
end

local function sale()
  go(0)
  local s = SLOT
  local n = m.read_i32(s + 0x362c)
  for i = 0, 2 do m.write_u8(s + 0x2c + n + i, 0) end               -- three Tough Gloves more
  m.write_i32(s + 0x362c, n + 3)
  m.write_i32(s + 0x342c, 4)                                        -- four sold before
  m.write_f32(X, -34); m.write_f32(Z, -12); frames(20); tap(A, 5)
  wait(function() return G.scene.id() == 6 and not G.scene.loading() end, 600); frames(150)
  tap(R, 20)
  local function sell() local c = G.money.get(); tap(A, 25); tap(A, 25); return G.money.get() - c end
  for _ = 1, 20 do if G.shop.selected() == 0 then break end tap(D) end
  local full = G.items.get(0).price / 2
  local one = sell()
  check('stock: the fifth sells for less', one == math.floor(full * .97 ^ 4), one)
  cfg.set('flat_sell', true); frames(3)
  local a = sell()
  check('steady: the full half', a == full and G.shop.sold(0) == 6, a .. ', sold ' .. G.shop.sold(0))
  a = sell()
  check('steady: again', a == full and G.shop.sold(0) == 7, a .. ', sold ' .. G.shop.sold(0))
  cfg.set('flat_sell', false); frames(3)
  -- the line in the money bar with the longest help text, and with the widest numbers
  tap(L, 20)
  for _ = 1, 20 do if G.shop.selected() == 1 then break end tap(D) end
  check('the longest help text', G.shop.selected() == 1, G.items.get(1).name); shot('shop_long')
  m.write_i32(s + 0x322c + 4, 7); m.write_i32(s + 0x20, 9999999); frames(3); shot('shop_wide'); m.write_i32(s + 0x322c + 4, 0)
end

local function page()
  ffi.cast('void (__cdecl *)(void)', 0x465390)()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(90)
  tap(D); tap(D); tap(A, 50)
  tap(U); for _ = 1, 8 do if ui.state().title == 'Quality of Life' then break end tap(R, 20) end
  check('the page', ui.state().title == 'Quality of Life')
  tap(D)
  local schema = cfg.schema()
  local function all(id)
    for k in pairs(schema) do if cfg.get(k) ~= cfg.preset_value(id, k) then return false, k .. ' = ' .. tostring(cfg.get(k)) end end
    return true
  end
  check('Convenience at first', cfg.preset() == 'convenience', cfg.preset())
  -- the row stops at its ends: Stock, Convenience, Assisted
  for _, w in ipairs({ { L, 'stock' }, { R, 'convenience' }, { R, 'assisted' }, { L, 'convenience' }, { L, 'stock' }, { R, 'convenience' } }) do
    tap(w[1], 16)
    local ok, why = all(w[2]); check('Preset row: ' .. w[2], ok and cfg.preset() == w[2], why or cfg.preset())
    if w[2] == 'assisted' then shot('preset') end
  end
  check('they differ', cfg.preset_value('stock', 'retry') == false and cfg.preset_value('assisted', 'damage') == '50' and cfg.preset_value('convenience', 'damage') == '100')

  -- Restore a Save: a second version, the older one picked with Left / Right
  local SAVE = fs.join(fs.game_dir, 'save.dat')
  local first = fs.read(SAVE)
  qol.backup()
  local b = first:sub(1, 0x20) .. string.char(1, 2, 0, 0) .. first:sub(0x25)     -- slot 1 with 513 pix
  fs.write(SAVE, b); G.save.reload(); qol.backup()
  local rows = qol.page.rows
  local at; for i, w in ipairs(rows) do if w.label == 'Restore a Save' then at = i end end
  for _ = 1, 40 do if ui.state().row == at - 1 then break end tap(D, 8) end
  check('on the row', ui.state().row == at - 1, at .. ' ' .. tostring(rows[at].value())); shot('restore')
  check('two versions', #qol.versions() == 2, #qol.versions())
  tap(R); tap(A, 20)
  check('Confirm put the older one back', fs.read(SAVE) == first and rows[at].value() == 'Restored', rows[at].value())
  check('in memory too', G.save.info(0).money == m.read_i32(0x9c4e140 + 0x20) and G.save.info(0).money ~= 513, G.save.info(0).money)
end

local co = coroutine.create(function()
  check('the game starts', start())
  for _, f in ipairs({ { 'pickup', pickup }, { 'arrows', arrows }, { 'bosses', bosses }, { 'sale', sale }, { 'page', page } }) do
    if not ONLY or ONLY:find(f[1]) then f[2]() end
  end
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
