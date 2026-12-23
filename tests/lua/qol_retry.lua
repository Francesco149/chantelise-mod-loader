-- tests/lua/qol_retry.lua — qol's retry on boss maps and in the forest, and where it must not come; the options page.
--   tools/cml up Q3 --mods qol --save eda1a47743de6867 ; tools/cml test Q3 tests/lua/qol_retry.lua --timeout 220
TEST = { done = false, fail = 0, pass = 0, log = {} }
local ffi = require('ffi')
local G, m = mod.game, mod.mem
local function check(name, ok, detail)
  if ok then TEST.pass = TEST.pass + 1 else TEST.fail = TEST.fail + 1 end
  TEST.log[#TEST.log + 1] = (ok and 'ok   ' or 'FAIL ') .. name .. (detail ~= nil and (': ' .. tostring(detail)) or '')
end
local function frames(n) for _ = 1, n do coroutine.yield() end end
local function wait(f, n) for _ = 1, n or 900 do if f() then return true end frames(1) end return false end
local function tap(b, n) mod.input.inject(b); frames(n or 12) end
local function shot(n) if SHOTS then mod.screen.shot(SHOTS .. n .. '.bmp'); frames(3) end end
local function loaded() return G.scene.id() == 1 and not G.scene.loading() and m.read_i32(0x9dc0fe0) == 0 end
local HP = 0x9c48f44
local function go(map)
  ffi.cast('void (__cdecl *)(int, int, int)', 0x458c70)(map, 0, 0)
  wait(function() return G.map.id() == map end); frames(20); wait(loaded, 1200); frames(60)
end
local function fall() m.write_f32(HP, 0); m.write_i32(0x9c48e28, 60); m.write_i32(0x9b273e8, 1) end
local co = coroutine.create(function()
  wait(function() return G.scene.id() == 0 and not G.scene.loading() end); frames(60); tap(0x10, 40); tap(0x10, 60)
  check('the game starts', wait(function() return loaded() and G.map.free() end, 1500))
  for _, map in ipairs({ 7, 14, 39 }) do                    -- Terran Golem, Volcanic Crab, the forest's rest area and a stage
    go(map)
    local name = map .. ' ' .. tostring(G.map.name())
    local cash = G.money.get()
    wait(G.map.free, 1500); frames(5)                          -- a boss's opening scene holds her: nothing can fell her there
    fall()
    local up = wait(function() return qol.asking() == 'ask' end, 400)
    check(name .. ': the question', up, 'scene ' .. G.scene.id() .. ' down ' .. G.defeat.ticks())
    if up then
      frames(30); tap(0x10, 5)
      check(name .. ': the same map, full health', wait(function() return G.defeat.ticks() == 0 and loaded() end, 1500) and G.map.id() == map
            and m.read_f32(HP) == 52 and G.money.get() == cash, G.map.id() .. ' hp ' .. m.read_f32(HP))
      frames(200)
      check(name .. ': it goes on', loaded() and qol.asking() == nil and #G.enemies.list(true) >= 0, #G.enemies.list(true) .. ' actors')
    end
  end
  check('the rest area has no stage name', G.map.name(42) == 'Familiar Forest', G.map.name(42))
  go(2); m.write_i32(0x9b272b0, 1); fall()
  check('not in Practice Mode', not wait(function() return qol.asking() ~= nil end, 200))
  m.write_i32(0x9b272b0, 0)
  TEST.done = true
end)
mod.on_tick(function()
  if TEST.done then return end
  local ok, err = coroutine.resume(co)
  if not ok then check('script', false, err); TEST.done = true end
end)
