-- tests/lua/qol_save.lua — qol: button names, save backups and restore, autosave, assist numbers; mod.store across a save.
--   tools/cml up Q2 --mods qol --save eda1a47743de6867 --modcfg qol.autosave=true qol.damage=50 qol.coins=2 ; tools/cml test Q2 tests/lua/qol_save.lua --timeout 200
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m, fs = mod.game, mod.mem, mod.fs
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 12) end
local function shot(n) if SHOTS then mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local function settled() return G.scene.id() == 1 and not G.scene.loading() and G.map.free() end
local SLOT, HP = 0x9c3c368, 0x9c48f44
local SAVE, BDIR = fs.join(fs.game_dir, 'save.dat'), fs.join(fs.game_dir, 'cml_saves', 'backup')
local function versions() local t = {} for _, e in ipairs(fs.list(BDIR) or {}) do t[#t + 1] = e.name end table.sort(t) return t end
local function go(map)
  ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)(map, 0, 0)
  wait(function() return G.map.id() == map end); frames(20); return wait(settled, 1200)
end
local function start() wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60); tap(0x10, 40); tap(0x10, 60); return wait(settled, 1500) end

local co = coroutine.create(function()
  local first = fs.read(SAVE)
  check('the game starts', start())
  check('button names', G.text.button(1) == 'Z' and G.text.button(3) == 'C', tostring(G.text.button(1)) .. ' ' .. tostring(G.text.button(3)) .. ' pad ' .. tostring(G.text.button(1, true)))
  local t = qol.real_buttons('Press Button 1 to swing your<BR>sword (keyboard Z)!')
  check('a lesson with the real key', t == 'Press the Z key to swing your<BR>sword!', t)
  t = qol.real_buttons('Now press Button 3<BR>(keyboard C)!')
  check('and one with a break before it', t == 'Now press the C key!', t)
  local call = G.text.on_bubble and mod.hook.calls_to(0x407070)
  check('the bubble is hooked', call and #call > 0, call and #call)
  check('no autosave right after loading', fs.read(SAVE) == first)

  -- harm and coins as the game's own functions count them
  m.write_u8(SLOT + 0x3ad4 + 2, 0)
  go(2)
  local coin = 0x9cd2808
  local n = G.money.get()
  m.write_f32(coin, m.read_f32(0x9c48d90)); m.write_f32(coin + 4, m.read_f32(0x9c48d94)); m.write_f32(coin + 8, m.read_f32(0x9c48d98))
  m.write_i32(coin + 0x38, 1); m.write_i32(coin + 0x2c, 0); m.write_i32(coin + 0x28, 5)
  if m.read_i32(0x57fd08) == 0 then m.write_i32(0x57fd08, 1) end
  frames(5)
  check('a coin of 50 counts twice', G.money.get() == n + 100, G.money.get() - n)
  m.write_f32(HP, 52); m.write_i32(0x9c48f4c, 0)
  m.write_f32(0x9c48d94, -400); frames(30)                      -- off the map: 3, so 2 at half (rounded)
  local hp = m.read_f32(HP)
  check('half the harm', hp == 50, 52 - hp)
  wait(settled, 300); frames(90)

  qol.store.set('test', { a = 7, b = 'x' })
  -- autosave on reaching the town; the version before it is kept
  check('no save so far', fs.read(SAVE) == first)
  go(0); wait(function() return fs.read(SAVE) ~= first end, 200)
  local second = fs.read(SAVE)
  check('autosave in the town', second ~= first and #second == 0xc820)
  local kept_store = fs.read(fs.join(fs.game_dir, 'cml_saves', 'slot_0.txt'))
  check('store: written with the save', kept_store ~= nil)
  local v = versions()
  check('one version kept', #v == 1 and fs.read(fs.join(BDIR, v[1], 'save.dat')) == first, #v)

  -- back at the title: restore it through the page's row
  G.scene.id()
  ffi.cast('void (__cdecl *)(void)', 0x465390)()
  check('the title', wait(function() return G.scene.id() == 0 and not G.scene.loading() end, 900)); frames(60)
  if qol then check('restored', qol.restore(v[1]) and fs.read(SAVE) == first and #versions() == 2, #versions()) end
  check('the slot in memory is the old one', G.save.info(0).money == n, G.save.info(0).money)
  -- mod.store: the old save has no mod data, the autosaved one has
  check('store: empty at the title', qol.store.get('test') == nil)
  fs.write(fs.join(fs.game_dir, 'cml_saves', 'slot_0.txt'), kept_store); fs.write(SAVE, second); G.save.reload()
  check('the autosave opens', start())
  local t = qol.store.get('test')
  check('store: what was set is back', type(t) == 'table' and t.a == 7 and t.b == 'x' and qol.store.info().stale == false)
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
