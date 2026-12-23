-- core/lua/world.lua — more mod.game.* builders (see game.lua): the place, enemies, spells, money, items, the shop,
-- saves, texts, defeat, rules.  Facts and names: ../chantelise-foss docs/engine/{maps,actors,heroine,ui,system}.md, src/*.c.
-- Hooks sit at call sites of the game's logic (never of its drawing, but for the shop's price list) and do nothing until a
-- mod sets a policy.  Every setter takes nil / false to go back to the game as it is.
local ffi = require('ffi')
local B = {}

local SCENE, SLOT, STORY = 0x9b27284, 0x9b272ac, 0x9b2741c
local MAP, PRACTICE, SURVIVAL, FLOOR = 0x9b272dc, 0x9b272b0, 0x9b272b8, 0x9b272bc
local CLEARING, DOWN, SCRIPT_PAD, STAGE = 0x9b273ec, 0x9b273e8, 0x9b273a4, 0x9b272a8
local PAGES = { 0x9b2728c, 0x9b27290, 0x9b27294, 0x9b27298, 0x9b2729c }      -- event, merchant, exchange, church, forest gate
local LIVE, STRIDE = 0x9c3c368, 17068
local HP, STONES, LOADED, NLOADED, LEAVING = 0x9c48f44, 0x9c48dc4, 0x9c48ddc, 0x9c48e04, 0x9c48e18
local V_V = ffi.typeof('int (__cdecl *)(void)')
local V_I = ffi.typeof('int (__cdecl *)(int)')
local V_II = ffi.typeof('int (__cdecl *)(int, int)')
local V_S = ffi.typeof('int (__cdecl *)(const char *)')
local V_PROJ = ffi.typeof('int (__cdecl *)(float, float, float, float *)')
local V_GROUND = ffi.typeof('int (__cdecl *)(float, float, float, void *)')
local FADE_CLOSE = 0x458680

-- one error in a listener takes that listener out, not the game's call
local function each(list, log, what, ...)
  for i = #list, 1, -1 do
    local ok, err = pcall(list[i], ...)
    if not ok then log(('[game] %s listener error (removed): %s'):format(what, tostring(err))); table.remove(list, i) end
  end
end
local function sites(hook, target, spec)
  local n = 0
  for _, s in ipairs(hook.calls_to(target)) do hook.callsite(s, spec); n = n + 1 end
  return n
end

-- ── the place ──
local AREAS = { { 0, 'town', 'Town' }, { 1, 'plains', 'Plains' }, { 9, 'terran', 'Terran Ruins' }, { 16, 'ignan', 'Ignan Ruins' },
                { 25, 'aquan', 'Aquan Ruins' }, { 33, 'zephyran', 'Zephyran Ruins' }, { 41, 'palace', 'Sealed Palace' }, { 47, 'forest', 'Familiar Forest' } }
local BOSS = { [8] = true, [15] = true, [23] = true, [31] = true, [38] = true, [47] = true }
local CHEST = { [0] = 'closed', 'open', 'opening', 'hidden' }
function B.map(mem)
  local M = {}
  local r = mem.read_i32
  local function s() return LIVE + STRIDE * r(SLOT) end
  function M.id() return r(MAP) end
  function M.kind(id) return r(0x9c5b01c + 6968 * (id or r(MAP))) end
  function M.area(kind)
    kind = kind or M.kind()
    for _, a in ipairs(AREAS) do if kind <= a[1] then return a[2], a[3] end end
  end
  -- the game's own name of a stage (the world map's lists 0x52d530: name, kind, ...); one without a name: its area's
  local names
  function M.name(kind)
    if not names then
      names = {}
      for a = 0x52d538, 0x52db20, 4 do
        local p = mem.read_u32(a)
        if p >= 0x52dbf8 and p < 0x52de6c and p ~= 0x52dc2c then   -- not "Record", not the three tutorials
          local k = r(a + 4)
          if k > 1 and k < 48 and not names[k] then names[k] = mem.read_cstr(p) end
        end
      end
    end
    kind = kind or M.kind()
    return names[kind] or select(2, M.area(kind))
  end
  function M.boss(kind) return BOSS[kind or M.kind()] or false end
  function M.practice() return r(PRACTICE) ~= 0 end
  function M.survival() return r(SURVIVAL) ~= 0 end
  function M.floor() return r(SURVIVAL) ~= 0 and r(FLOOR) + 1 or nil end
  function M.prologue() return r(STORY) ~= 0 end
  function M.cleared() return r(0x9dbe614) ~= 0 end
  function M.time() return r(0x9b272b4) end
  -- in the field, nothing over it, no script holding her: what the player does counts now
  function M.free()
    if r(SCENE) ~= 1 or r(0x9dc0fdc) ~= 0 or r(0x9dc0fe0) ~= 0 or r(SCRIPT_PAD) ~= -1 or r(DOWN) ~= 0 or r(CLEARING) ~= 0 then return false end
    for _, a in ipairs(PAGES) do if r(a) ~= 0 then return false end end
    return r(0x9dc1014) == 0
  end
  -- the save's record of a place: its hidden chest (0 never seen, 2 taken), cleared once, got through
  function M.record(kind)
    kind = kind or M.kind()
    return { chest = mem.read_u8(s() + 0x3738 + kind), cleared = mem.read_u8(s() + 0x3ad4 + kind) ~= 0, through = mem.read_u8(s() + 0x3a70 + kind) ~= 0,
             best = r(s() + 0x3b38 + 4 * kind) }
  end
  -- the chests standing here now: { index, hidden (the riddle's one) , state, x, y, z }
  function M.chests()
    local t = {}
    for i = 0, 99 do
      local o = 0x9ce3728 + 668 * i
      local k = r(o + 0x88)
      if k == 7 or k == 8 then
        t[#t + 1] = { index = i, hidden = k == 8, state = CHEST[r(o + 0x264)] or 'closed', x = mem.read_f32(o), y = mem.read_f32(o + 4), z = mem.read_f32(o + 8) }
      end
    end
    return t
  end
  -- the hidden chest's state here ('hidden' until its riddle is solved), nil: the place has none
  function M.hidden_chest()
    for _, c in ipairs(M.chests()) do if c.hidden then return c.state, c end end
  end
  -- the map objects of a kind (docs/engine/maps.md "Kinds"): { index, state, hp, x, y, z }
  function M.objects(kind)
    local t = {}
    for i = 0, 99 do
      local o = 0x9ce3728 + 668 * i
      if r(o + 0x88) == kind then
        t[#t + 1] = { index = i, state = r(o + 0x264), hp = r(o + 0x260), x = mem.read_f32(o), y = mem.read_f32(o + 4), z = mem.read_f32(o + 8) }
      end
    end
    return t
  end
  return M
end

-- ── her place on the screen and the HUD ──
function B.hud(mem)
  local M = {}
  local r, f = mem.read_i32, mem.read_f32
  local out = ffi.new('float[8]')
  -- a point of the world on the 640 x 480 screen: x, y, in front of the camera?  (wider screens go on past 0 and 640)
  function M.project(x, y, z)
    ffi.cast(V_PROJ, 0x478c80)(x, y, z, out)
    return out[0], out[1], ffi.cast('int *', out)[2] < 0
  end
  -- the gauges are up: no bars, no banner, past the first lesson
  function M.up()
    return r(SCENE) == 1 and r(0x52764c) ~= 0 and r(STAGE) ~= 0 and r(STAGE) ~= 1 and f(0x9b272a0) == 0 and not (r(STORY) ~= 0 and r(0x9b27398) < 800)
       and not (r(SURVIVAL) ~= 0 and r(0x9b272c0) < 160)
  end
  -- drawing with the HUD's own pictures (bmp/pc_gage.tga, 512 x 512), inside a drawing pass only
  local SETTEX = ffi.typeof('long (__stdcall *)(void *, unsigned, void *)')
  local at, uv = ffi.new('float[4]'), ffi.new('float[4]')
  local function sheet()
    local dev = ffi.cast('void **', 0x9e6f69c)[0]
    ffi.cast(SETTEX, ffi.cast('void ***', dev)[0][61])(dev, 0, ffi.cast('void **', 0x9e55a18)[0])
  end
  -- a square piece (texels) turned by `angle` round x, y, `half` its side from there
  function M.turned(x, y, half, angle, l, t, rr, b, argb)
    sheet()
    at[0], at[1], at[2], at[3] = x, y, half, angle
    uv[0], uv[1], uv[2], uv[3] = l / 512, t / 512, rr / 512, b / 512
    ffi.cast('void (__cdecl *)(const float *, const float *, unsigned)', 0x407160)(at, uv, argb)
  end
  -- the small gauge enemies show when hit: its middle, full and now in points (at most 300 wide)
  function M.gauge(x, y, full, hp)
    if full > 300 then hp, full = hp * 300 / full, 300 end
    sheet()
    ffi.cast('void (__cdecl *)(float, float, float, float)', 0x407830)(x, y, full, math.max(0, hp))
    ffi.cast(V_V, 0x405e00)()
  end
  -- a point of the world on the HUD's map (144 x 144 at 8, 8), and whether it lies in it
  function M.on_map(x, z)
    local mx, mz = 80 - x * .5 + f(0x9c48d90) * .5, 80 - z * .5 + f(0x9c48d98) * .5
    return mx, mz, mx >= 8 and mz >= 8 and mx <= 144 and mz <= 144
  end
  return M
end

-- ── enemies ──
local NOT_SHOWN = { [12] = true, [24] = true, [25] = true }      -- the purple slime and two hermits: not on the HUD's map either
function B.enemies(mem)
  local M = {}
  local r, f = mem.read_i32, mem.read_f32
  local function one(i)
    local e = 0x57fd30 + 2848 * i
    if r(e + 0x424) ~= 1 then return nil end
    local k = r(e + 0x420)
    local t = 0x5249f8 + 100 * k
    return { index = i, kind = k, hp = f(e + 0x428), max = f(e + 0x42c), x = f(e + 0x3ec), y = f(e + 0x3f0), z = f(e + 0x3f4),
             aim = { f(e + 0x3e0), f(e + 0x3e4), f(e + 0x3e8) }, hidden = r(e + 0xaa4) > 0, gauge = r(e + 0x43c), size = f(t + 0x30) * f(t + 0x24) }
  end
  function M.get(i) return one(i) end
  -- every living one; all = also those the HUD's map leaves out
  function M.list(all)
    local t = {}
    for i = 0, 127 do
      local e = one(i)
      if e and (all or not NOT_SHOWN[e.kind]) then t[#t + 1] = e end
    end
    return t
  end
  function M.target() local i = r(0x9c48ee0); return i >= 0 and i < 128 and one(i) or nil end
  -- the locked target's edge is within the first blow's reach (radius 3, 2 ahead; she has to face it)
  function M.in_reach(e)
    local dx, dz, dy = e.x - f(0x9c48d90), e.z - f(0x9c48d98), e.y - f(0x9c48d94)
    return math.sqrt(dx * dx + dz * dz) < 5 + e.size and math.abs(dy) < 6
  end
  -- where she comes down if she goes on as she moves now: x, y, z; nil on the ground or over nothing
  local hit = ffi.new('char[128]')
  local function ground(x, y, z)
    if ffi.cast(V_GROUND, 0x42ebd0)(x, y, z, hit) == 0 then return nil end
    return ffi.cast('float *', hit)[3]
  end
  function M.landing()
    if r(0x9c48c08) == 0 and f(0x9c48c10) > f(0x9c48d94) - .5 then return nil end
    local x, y, z, vx, vy, vz = f(0x9c48d90), f(0x9c48d94), f(0x9c48d98), f(0x9c48d9c), f(0x9c48da0), f(0x9c48da4)
    for i = 1, 90 do
      x, y, z = x + vx, y + vy, z + vz
      vx, vz, vy = vx * .99, vz * .99, vy * .95 - .03
      if vy < 0 and i % 3 == 0 then
        local g = ground(x, y, z)
        if g and g >= y - .5 then return x, g, z end
      end
    end
  end
  return M
end

-- ── stones and spells ──
local COLOUR = { [0] = 'wind', 'earth', 'fire', 'water' }
local SPELL = { [0] = { 'Thunder Ball', 'Blitz', 'Tornado', 'Sylphie' }, { 'Hammerball', 'Super Armor', 'Meteor Impact', 'Golem' },
                { 'Fire Ball', 'Clusterbomb', 'Fire Wall', 'Salamander' }, { 'Aqua Splash', 'Icicle Edge', 'Heal', 'Aqua' } }
function B.spells(mem)
  local M = {}
  local r = mem.read_i32
  local function read(at, n) local t = {} for i = 0, n - 1 do local k = r(at + 4 * i); if k >= 0 and k <= 3 then t[#t + 1] = k end end return t end
  M.COLOUR = COLOUR
  function M.name(colour, step) return SPELL[colour] and SPELL[colour][step] end   -- as the pause menu's Spell List has them
  function M.row() return read(STONES, 6) end                        -- newest first: 0 wind, 1 earth, 2 fire, 3 water
  function M.loaded() return read(LOADED, math.min(r(NLOADED), 4)) end
  function M.most() return mem.read_i16(LIVE + STRIDE * r(SLOT) + 0x26) end
  -- the spell these stones make (default: the loaded ones): { name, colour, step, mix = { [colour] = n } }
  function M.preview(st)
    st = st or M.loaded()
    if not st[1] then return nil end
    local step, mix = 0, {}
    for _, k in ipairs(st) do if k == st[1] then step = step + 1 else mix[k] = (mix[k] or 0) + 1 end end
    return { name = SPELL[st[1]][step], colour = st[1], step = step, mix = mix }
  end
  -- the front stone goes to the back of the row, so the next one is loaded first.  Not while a spell is made.
  function M.turn()
    local row = M.row()
    if #row < 2 or r(NLOADED) ~= 0 or r(LEAVING) ~= 0 then return false end
    for i = 1, #row do mem.write_i32(STONES + 4 * (i - 1), row[i % #row + 1]) end
    return true
  end
  return M
end

-- ── money and pick-ups ──
function B.money(mem, _, hook, log)
  local M = {}
  local r = mem.read_i32
  local function at() return LIVE + STRIDE * r(SLOT) + 0x20 end
  function M.get() return r(at()) end
  local factor, hooked
  -- coins count f times (1 or nil: as they are).  The number that rises over her shows what she got
  function M.coins(f)
    factor = f ~= 1 and f or nil
    if not factor or hooked then return end
    hooked = true
    hook.callsite(0x4717e9, { pre = function(c)        -- hertick.c pickups(): the coin is in the purse, its number about to rise
      if not factor then return end
      local n = r(c.esp + 12)
      local more = math.floor(n * factor + .5) - n
      mem.write_i32(at(), math.min(9999999, r(at()) + more))
      mem.write_i32(c.esp + 12, n + more)
    end })
  end
  -- things within 2.5 are taken by themselves as with a Backscratcher (items), coins fly to her as with a Cat Statue
  -- (coins).  Call it every tick: the game sets both words anew from what she wears when the pause menu closes.  The game
  -- only asks "not 0", so ours is a 2: it is never taken for something worn.  Unlike the Backscratcher: nothing through a
  -- wall, nothing while a script holds her
  local ITEMS, COINS, pick_hooked = 0x9c48f0c, 0x9c48f10, false
  local t, hit = ffi.new('float[1]'), ffi.new('char[128]')
  local function wall_between(i)
    local f = mem.read_f32
    local it = 0x9cd2808 + 128 * i
    local x, y, z = f(0x9c48d90), f(0x9c48d94) + 1, f(0x9c48d98)
    return ffi.cast('int (__cdecl *)(float, float, float, float, float, float, float *, void *)', 0x42f110)(
             x, y, z, f(it) - x, f(it + 4) + .6 - y, f(it + 8) - z, t, hit) ~= 0
  end
  function M.auto_pickup(items, coins)
    for at, on in pairs({ [ITEMS] = items, [COINS] = coins }) do
      local v = r(at)
      if on and v == 0 then mem.write_i32(at, 2) elseif not on and v == 2 then mem.write_i32(at, 0) end
    end
    if items and not pick_hooked then
      pick_hooked = true
      hook.callsite(0x471826, { pre = function(c)                    -- hertick.c pickups(): the nearest thing is about to be taken
        if r(ITEMS) == 2 and (r(SCRIPT_PAD) ~= -1 or wall_between(r(0x9c48dc0))) then c.skip = true end
      end })
    end
  end
  return M
end

-- ── items and the shop ──
local ITEM = 0x9e8bc70
function B.items(mem)
  local M = {}
  local r = mem.read_i32
  function M.get(id)
    if id < 0 or id > 127 or r(ITEM + 596 * id) == 0 then return nil end
    local e = ITEM + 596 * id
    return { id = id, price = r(e + 4), amount = r(e + 8), type = r(e + 12), name = mem.read_cstr(e + 20), desc = { mem.read_cstr(e + 84), mem.read_cstr(e + 340) } }
  end
  function M.count(id)
    local s, n = LIVE + STRIDE * r(SLOT), 0
    for i = 0, r(s + 0x362c) - 1 do if mem.read_i8(s + 0x2c + i) == id then n = n + 1 end end
    return n
  end
  function M.worn(id)
    local s, n = LIVE + STRIDE * r(SLOT), 0
    for k = 0, 4 do if r(s + 0x3634 + 4 * k) == id then n = n + 1 end end
    return n
  end
  return M
end

function B.shop(mem, _, hook, log)
  local M = {}
  local r = mem.read_i32
  local function s() return LIVE + STRIDE * r(SLOT) end
  local BUY, SELL = 0x322c, 0x342c
  function M.open() return r(SCENE) == 6 or r(0x9b27290) == 1 end
  function M.tab() return r(0x9e9e680) end                          -- 0 buy, 1 sell, 2 talk, 3 exit
  function M.selected()
    local t = M.tab()
    if t > 1 then return nil end
    local row, n = r(0x9e8bb10 + 4 * t), r(t == 0 and 0x9e9e670 or 0x9e88dd8)
    if row >= n then return nil end
    return t == 0 and r(0x9e89108 + 4 * row) or r(0x9e889d8 + 8 * row)
  end
  function M.bought(id) return r(s() + BUY + 4 * id) end
  function M.sold(id) return r(s() + SELL + 4 * id) end
  local flat_buy, flat_sell, hooked = false, false, false
  -- what it costs now, and after `more` have been bought
  function M.price(id, more)
    local p = r(ITEM + 596 * id + 4)
    if flat_buy then return p end
    return p * 2 ^ (M.bought(id) + (more or 0))
  end
  -- prices that stand still: the shop sees counts of 0 while it works and draws; the real counts are kept, and what was
  -- traded is added to them, so a save and stock prices are as if nothing had been changed
  local keep = { [BUY] = ffi.new('int[128]'), [SELL] = ffi.new('int[128]') }
  local inside = {}
  local function hide()
    for off, on in pairs({ [BUY] = flat_buy, [SELL] = flat_sell }) do
      if on then
        local p = ffi.cast('int *', s() + off)
        ffi.copy(keep[off], p, 512); ffi.fill(p, 512)
        inside[off] = true
      end
    end
  end
  local function show()
    for off in pairs(inside) do
      local p = ffi.cast('int *', s() + off)
      for i = 0, 127 do p[i] = p[i] + keep[off][i] end
      inside[off] = nil
    end
  end
  function M.flat_prices(buy, sell)
    flat_buy, flat_sell = buy and true or false, sell and true or false
    if hooked or not (flat_buy or flat_sell) then return end
    hooked = true
    sites(hook, 0x479b50, { pre = hide, post = show })
    sites(hook, 0x47a6d0, { pre = hide, post = show })
  end
  return M
end

-- ── defeat ──
function B.defeat(mem, _, hook, log)
  local M = {}
  local r = mem.read_i32
  function M.ticks() return r(DOWN) end                             -- 0: she stands; 1 .. 120, waits there for button 1
  -- keeps the game from asking for button 1 (call it every tick from on_tick while something else is asked)
  function M.hold() if r(DOWN) == 120 then mem.write_i32(DOWN, 119) end end
  function M.leave()                                                -- the game's own way on, as if button 1 was pressed
    if r(DOWN) < 119 then return end
    ffi.cast(V_II, FADE_CLOSE)(0, 17)
    mem.write_i32(DOWN, 121)
  end
  -- the pause menu's Restart (Practice Mode has it): this place anew, its enemies back, full health, no stones.  A spent
  -- Soul Pendant is whole again, as after the walk over the world map.  Nothing else is touched
  function M.restart()
    if r(SCENE) ~= 1 or r(SURVIVAL) ~= 0 then return false end
    local s = LIVE + STRIDE * r(SLOT)
    for i = 0, 4 do if r(s + 0x3634 + 4 * i) == 50 then mem.write_i32(s + 0x4298 + 4 * i, 0) end end
    mem.write_i32(0x9dc102c, 1)
    return true
  end
  -- the game's Yes / No box: ask(text) opens it on Yes; answer() once a tick from on_tick: nil open, true, false, or
  -- 'closed'.  Drawn by the mod (its own picture is only loaded with a shop): box() → { open 0..1, no = the hand is on No }
  local buf = ffi.new('char[256]')
  function M.ask(text) ffi.copy(buf, text:sub(1, 255)); ffi.cast(V_S, 0x4798f0)(buf) end
  function M.answer()
    local a = ffi.cast(V_I, 0x479930)(1)
    if a == 1 then return true elseif a == 2 then return false elseif a == 0 then return 'closed' end
  end
  function M.cancel() if r(0x9e8bb68) > 0 then mem.write_i32(0x9e88ddc, 1) end end   -- shuts it without an answer
  function M.box() return { open = math.min(1, r(0x9e8bb68) / 8), no = r(0x9e88de4) ~= 0 } end
  return M
end

-- ── rules ──
function B.rules(mem, _, hook, log)
  local M = {}
  local r = mem.read_i32
  local factor, hooked
  local function scaled(n) return n > 0 and math.max(1, math.floor(n * factor + .5)) or n end
  -- she takes f times the harm, never less than 1 (1 or nil: as it is); the red number shows it
  function M.damage(f)
    factor = f ~= 1 and f or nil
    if not factor or hooked then return end
    hooked = true
    hook.callsite(0x439e64, { pre = function(c)                     -- hits.c her(): n is pushed and kept in ebx for the number
      if factor then local n = scaled(r(c.esp)); mem.write_i32(c.esp, n); c.ebx = n end
    end })
    for _, site in ipairs({ 0x47164b, 0x447c4e }) do                -- poison; falling off the map
      hook.callsite(site, { pre = function(c) if factor then mem.write_i32(c.esp, scaled(r(c.esp))) end end })
    end
  end
  -- the heart that beats at a fifth of her health: fn(nth beat since it began) → false = not this one; nil = the game's
  local beat, beat_hooked, nth = nil, false, 0
  function M.low_health(fn)
    beat = fn
    if beat_hooked or not fn then return end
    beat_hooked = true
    hook.callsite(0x4767d4, { pre = function(c)
      nth = nth + 1
      if beat and beat(nth) == false then c.skip = true end
    end })
  end
  function M.low() return mem.read_f32(HP) * 5 <= r(LIVE + STRIDE * r(SLOT) + 12) end
  function M.beats(n) if n then nth = n end return nth end
  return M
end

-- ── saves ──
function B.save(mem, _, hook, log, _, _, x)
  local M = {}
  local r = mem.read_i32
  local before, hooked = {}, false
  function M.slot() return r(SLOT) end
  -- slot i (0 .. 2): { empty, ticks, health, money }
  function M.info(i)
    local s = LIVE + STRIDE * (i or r(SLOT))
    return { empty = r(s + 8) == 0, ticks = r(s + 8), health = r(s + 12), money = r(s + 0x20) }
  end
  -- fn(slot) just before save.dat is written (slot -1: options, an unlock, a slot deleted)
  function M.on_write(fn)
    before[#before + 1] = fn
    if hooked then return end
    hooked = true
    sites(hook, 0x464950, { pre = function(c) each(before, log, 'save.on_write', r(c.esp)) end })
  end
  -- the pause menu's Save, without the menu: → true, or false where that menu could not save.  Main thread, from on_tick
  function M.write()
    if r(STORY) == 1 or r(SURVIVAL) ~= 0 or r(0x9dc0fdc) ~= 0 or r(0x9dc0fe8) ~= 0 then return false end
    local scene, map = r(SCENE), r(MAP)
    if scene ~= 1 and scene ~= 8 then return false end
    local kind = r(0x9c5b01c + 6968 * map)
    local s = LIVE + STRIDE * r(SLOT)
    mem.write_i32(s + 0x3630, scene == 1 and (map == 0 and 1 or (kind >= 42 and kind <= 48) and 2) or 0)
    -- the call goes past our call sites: the listeners and mod.store are told here
    each(before, log, 'save.on_write', r(SLOT))
    ffi.cast(V_I, 0x464950)(r(SLOT))
    if x and x.store and x.store.written then x.store.written(r(SLOT)) end
    return true
  end
  -- save.dat read again, as the title does when it opens; only there
  function M.reload()
    if r(SCENE) ~= 0 then return false end
    ffi.cast(V_V, 0x4648b0)()
    return true
  end
  return M
end

-- ── texts ──
function B.text(mem, _, hook, log, _, _, ex)
  local M = {}
  local list, hooked, buf = {}, false, nil
  -- fn(text) → another text or nil: what the sisters say in a bubble (at most four lines, <BR> between them)
  function M.on_bubble(fn)
    list[#list + 1] = fn
    if hooked then return end
    hooked = true
    buf = ffi.new('char[4][256]')                                   -- the callee copies the text at once
    local k = 0
    sites(hook, 0x407070, { pre = function(c)
      local s0 = mem.read_cstr(mem.read_u32(c.esp + 12))
      local s = s0
      if not s then return end
      for _, f in ipairs(list) do
        local ok, t = pcall(f, s)
        if ok and type(t) == 'string' and #t < 256 then s = t end
      end
      if s ~= s0 then
        k = (k + 1) % 4
        ffi.copy(buf[k], s)
        mem.write_u32(c.esp + 12, tonumber(ffi.cast('uintptr_t', buf[k])))
      end
    end })
  end
  -- what an action's button is called: action 1 .. 7 (attack, jump, magic, camera, pause, turn left, turn right);
  -- pad = true: the pad's (Xbox / Deck letters), else the key.  nil: nothing bound
  local PAD = { 'A', 'B', 'X', 'Y', 'LB', 'RB', 'View', 'Menu', 'L3', 'R3' }
  local KEY = { [0x01] = 'Esc', [0x0e] = 'Backspace', [0x0f] = 'Tab', [0x1c] = 'Enter', [0x1d] = 'Ctrl', [0x2a] = 'Shift', [0x36] = 'Right Shift', [0x38] = 'Alt',
                [0x39] = 'Space', [0xc8] = 'Up', [0xd0] = 'Down', [0xcb] = 'Left', [0xcd] = 'Right' }
  for row, first in pairs({ ['1234567890'] = 0x02, QWERTYUIOP = 0x10, ASDFGHJKL = 0x1e, ZXCVBNM = 0x2c }) do
    for i = 1, #row do KEY[first + i - 1] = row:sub(i, i) end
  end
  function M.button(action, pad)
    for row = 0, 1 do
      local v = mem.read_i16(0x9b27630 + 22 * row + 2 * (3 + action))
      if pad and v >= 40 then
        local b = (v - 40) % 22
        if b < 4 then return ({ [0] = 'Up', 'Right', 'Down', 'Left' })[b] end
        if b >= 20 then return b == 20 and 'RT' or 'LT' end
        return PAD[b - 3] or ('Button ' .. (b - 3))
      elseif not pad and v >= 1 and v <= 39 then
        return KEY[mem.read_u8(0x52bdc7 + v)]
      end
    end
  end
  -- is a button or key (the names above) one of the game's own here?  → its action 1 .. 7, or nil
  function M.bound(name, pad) for a = 1, 7 do if M.button(a, pad) == name then return a end end end
  -- a mod's own button, so that two mods do not both act on one press: claim('qol', 'L3') → true, or false and who has it;
  -- claim('qol', nil) gives it back.  First come, first served.  Names: L3 R3 View …, or a key's
  local claims = {}
  function M.claim(who, name)
    for k, w in pairs(claims) do if w == who then claims[k] = nil end end
    if not name then return true end
    if claims[name] then return false, claims[name] end
    claims[name] = who
    return true
  end
  -- what the player used last: true = a pad
  local pad = false
  if ex and ex.on_tick then
    ex.on_tick(function()
      local g = ex.input.gamepad()
      if g and ((g.buttons or 0) ~= 0 or math.abs(g.lx) + math.abs(g.ly) + math.abs(g.rx) + math.abs(g.ry) > .5) then pad = true
      elseif ex.input.mask() ~= 0 then pad = false end
    end)
  end
  function M.pad() return pad end
  -- "Button 3: back" → "X: back" or "C: back"; a button with nothing bound keeps its number
  function M.named(s) return (tostring(s):gsub('Button (%d)', function(d) return M.button(tonumber(d), pad) end)) end
  return M
end

return B
