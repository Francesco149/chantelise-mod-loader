-- core/lua/places.lua — mod.game.places: every place in the game's order, its hidden chest, how far she is, and the live
-- values of the present place's chest condition.  Reads only.  Facts: ../chantelise-foss docs/engine/maps.md, src/*.c (the
-- scripts name each counter used here).  Kinds are the game's place numbers (map record +0x104).
-- The chunk gets the other builders (world.lua's B): what a place is comes from mod.game.map.
local B = ...

local SLOTS, STRIDE, SLOT = 0x9c3c368, 17068, 0x9b272ac
local SCENE, MAP, PRACTICE, SURVIVAL, STORY = 0x9b27284, 0x9b272dc, 0x9b272b0, 0x9b272b8, 0x9b2741c
local MARKS = 0x9dbe6bc                              -- the tick scripts' own counters
local ONCE = 0x9b272e8                               -- per kind: the hidden chest has risen since the world map / town
local HER_X, HER_Y, HER_Z = 0x9c48d90, 0x9c48d94, 0x9c48d98
local DOING, DOING_FOR, WET = 0x9c48ed0, 0x9c48ed4, 0x9c48ec4
local ACTORS, ACTOR, OBJECTS, OBJECT = 0x57fd30, 2848, 0x9ce3728, 668

-- the world map's places in its order, their stages (kinds) in the order of its lists; the seventh of a ruin is hidden
-- until the chests of the first six are taken (hidden_taken 0x446c10).  open = the slot's flag that shows it on the map
local AREAS = {
  { id = 'plains',   name = 'The Plains',      place = 1, stages = { 1 } },
  { id = 'terran',   name = 'Terran Ruins',    place = 2, open = 0x37b4, stages = { 2, 3, 4, 6, 7, 8, 9 }, secret = 9 },
  { id = 'ignan',    name = 'Ignan Ruins',     place = 3, open = 0x37b5, stages = { 10, 11, 12, 13, 14, 15, 16 }, secret = 16 },
  { id = 'aquan',    name = 'Aquan Ruins',     place = 4, open = 0x37b6, stages = { 18, 19, 20, 21, 22, 23, 24 }, secret = 24 },
  { id = 'zephyran', name = 'Zephyran Ruins',  place = 5, open = 0x37b7, stages = { 26, 27, 28, 29, 30, 31, 32 }, secret = 32 },
  { id = 'palace',   name = 'Sealed Palace',   place = 6, open = 0x37b8, stages = { 34, 35, 36, 37, 38, 39, 41 }, secret = 41 },
  { id = 'forest',   name = 'Familiar Forest', place = 7, open = 0x37b9, stages = { 43, 44, 46, 47 } },
}
local AREA_OF, INDEX = {}, {}
for _, a in ipairs(AREAS) do for i, k in ipairs(a.stages) do AREA_OF[k], INDEX[k] = a, i end end

function B.places(mem, sym, hook, log)
  local M = {}
  local map = B.map(mem, sym, hook, log)
  local r, rf, u8 = mem.read_i32, mem.read_f32, mem.read_u8
  local function slot() return SLOTS + STRIDE * r(SLOT) end
  local function flag(off) return u8(slot() + off) ~= 0 end

  -- ── the list ──
  local function open(a) return a.open == nil or flag(a.open) or flag(0x379f) end
  -- listed by the world map: the first, then each once the one before was got through
  local function listed(a, i)
    if not open(a) then return false end
    if i == 1 or flag(0x379f) then return true end
    return flag(0x3a70 + a.stages[i - 1])
  end
  -- the hidden chest of a place: 'none' | 'hidden' | 'appeared' (it stands there) | 'taken' | 'missed' (it rose, she
  -- left it: not again before the world map, the town or a restart)
  function M.chest(kind)
    if not AREA_OF[kind] then return 'none' end
    local taken = u8(slot() + 0x3738 + kind) == 2
    if M.here() == kind then
      local state = map.hidden_chest()
      if state and state ~= 'hidden' then
        if state == 'closed' and not taken then return 'appeared' end
        return 'taken'
      end
      if not taken and u8(ONCE + kind) ~= 0 then return 'missed' end
      return taken and 'taken' or 'hidden'
    end
    return taken and 'taken' or 'hidden'
  end
  -- { kind, name, area, index, secret, boss, open, listed, through, beaten, chest, best (ticks or nil), here }
  function M.stage(kind)
    local a = AREA_OF[kind]
    if not a then return nil end
    local i, s = INDEX[kind], slot()
    local best = r(s + 0x3b38 + 4 * kind)
    local name = kind == 1 and 'The Plains' or map.name(kind)
    return { kind = kind, name = name, area = a.id, index = i, secret = a.secret == kind, boss = map.boss(kind), open = open(a),
             listed = listed(a, i), through = u8(s + 0x3a70 + kind) ~= 0, beaten = u8(s + 0x3ad4 + kind) ~= 0,
             chest = M.chest(kind), best = best > 0 and best or nil, here = M.here() == kind }
  end
  -- { { id, name, open, taken, total, stages = { kind, ... } }, ... } in the world map's order
  function M.areas()
    local t = {}
    for _, a in ipairs(AREAS) do
      local taken = 0
      for _, k in ipairs(a.stages) do if u8(slot() + 0x3738 + k) == 2 then taken = taken + 1 end end
      t[#t + 1] = { id = a.id, name = a.name, open = open(a), taken = taken, total = #a.stages, stages = { unpack(a.stages) } }
    end
    return t
  end
  function M.list()
    local t = {}
    for _, a in ipairs(AREAS) do for _, k in ipairs(a.stages) do t[#t + 1] = M.stage(k) end end
    return t
  end
  function M.total()
    local taken, total = 0, 0
    for _, a in ipairs(M.areas()) do taken, total = taken + a.taken, total + a.total end
    return taken, total
  end
  -- the kind of the place she stands in (in the field or with a menu over it); nil elsewhere and in the Survival Dungeon
  function M.here()
    local sc = r(SCENE)
    if not (sc == 1 or sc == 9 and r(0x9dc1024) == 1) then return nil end   -- 9: the pause menu, opened over the field
    if r(SURVIVAL) ~= 0 then return nil end
    local k = map.kind()
    return AREA_OF[k] and k or nil
  end

  -- ── the main story's next goal ──
  -- the last stage of an area's first six that the world map lists
  local function furthest(a)
    local k = a.stages[1]
    for i = 2, math.min(6, #a.stages) do if listed(a, i) then k = a.stages[i] end end
    return k
  end
  local function at(id, area)
    for _, a in ipairs(AREAS) do
      if a.id == area then return { id = id, area = area, kind = furthest(a), name = map.name(furthest(a)) } end
    end
    return { id = id }
  end
  -- { id = 'plains' | 'people' | 'shop' | 'teller' | 'town' | 'terran' | 'ignan' | 'aquan' | 'zephyran' | 'palace' | 'done',
  --   area, kind, name (the furthest stage reached there) }.  Flags: src/town.c, src/boss.c (docs/engine/events.md)
  function M.story()
    if r(STORY) == 1 and not flag(0x37bc) then return { id = 'plains' } end
    if not flag(0x37bd) then
      if flag(0x37bc) then return { id = 'teller' } end
      if flag(0x37ac) and flag(0x37ad) then return { id = 'shop' } end
      return { id = 'people' }
    end
    if not flag(0x37be) then return at('terran', 'terran') end
    if not flag(0x37bf) then return { id = 'teller' } end
    if not flag(0x37c4) then return at('ignan', 'ignan') end
    if not flag(0x37c5) then return { id = 'town' } end
    if not flag(0x37cf) then
      if flag(0x37cc) or flag(0x37cd) or flag(0x37ce) then return { id = 'town' } end
      return at('aquan', 'aquan')
    end
    if not flag(0x37d0) then return { id = 'teller' } end
    if not flag(0x37d5) then return at('zephyran', 'zephyran') end
    if flag(0x37d4) then return { id = 'town' } end
    if not flag(0x37e5) then return at('palace', 'palace') end
    return { id = 'done' }
  end

  -- ── live values of the present place's chest condition ──
  local function actor_count(kind, alive_only)
    local n = 0
    for i = 0, 127 do
      local e = ACTORS + ACTOR * i
      local st = r(e + 0x424)
      if st ~= 0 and (not alive_only or st == 1) and (kind == nil or r(e + 0x420) == kind) then n = n + 1 end
    end
    return n
  end
  -- map objects of a kind: still whole (state 0), all
  local function things(kind)
    local whole, all = 0, 0
    for i = 0, 99 do
      local o = OBJECTS + OBJECT * i
      if r(o + 0x88) == kind then
        all = all + 1
        if r(o + 0x264) == 0 then whole = whole + 1 end
      end
    end
    return whole, all
  end
  local function marks(n)
    local c = 0
    for i = 0, n - 1 do if r(MARKS + 4 * i) ~= 0 then c = c + 1 end end
    return c
  end
  local function mark(i) return r(MARKS + 4 * i) end
  local function from(x, z) local dx, dz = x - rf(HER_X), z - rf(HER_Z) return math.sqrt(dx * dx + dz * dz) end
  local function fishing() return r(DOING) == 16 and math.min(120, r(DOING_FOR)) or 0 end
  local function count(what, have, need) return { type = 'count', what = what, have = have, need = need } end
  local function broken(what, kind)
    local whole, all = things(kind)
    return count(what, all - whole, all)
  end
  local function failed(why, retry) return { type = 'failed', why = why, retry = retry or 'reenter' } end
  local function held_fish(o) o = o or {}; o.type, o.what, o.have, o.need = 'time', 'fish', fishing(), 120 return o end
  -- came in by the far door: three conditions want the front one
  local function backwards() return r(0x9dbe610) == 1 end

  local COND = {
    -- counted() plains.c: purple slimes (12), from the script's tick 960 and past the lessons (part 0x9b272a8: 2 or -1)
    [1] = function()
      local part = r(0x9b272a8)
      if part ~= 2 and part ~= -1 then return { type = 'phase', what = 'lessons' } end
      local n = 0
      for i = 0, 127 do local e = ACTORS + ACTOR * i; if r(e + 0x424) ~= 0 and r(e + 0x420) == 12 then n = n + 1 end end
      return { type = 'left', what = 'slimes', have = n }
    end,
    -- ruin_hall_tick(): the room cleared, one more purple slime comes (0x9dbe644), then that one
    [2] = function()
      if r(0x9dbe644) == 0 then return { type = 'left', what = 'foes', have = actor_count(nil) } end
      return { type = 'phase', what = 'extra' }
    end,
    -- marks_stood(): her sword meets a wall at -30 < x < 30, 3 < z < 34
    [3] = function()
      local x, z = rf(HER_X), rf(HER_Z)
      return { type = 'spot', near = x > -30 and x < 30 and z > 3 and z < 34 }
    end,
    [4] = function() return broken('torches', 3) end,                    -- grand_stair_tick()
    [6] = function() return broken('barrels', 4) end,                    -- hall_tick()
    -- cave_tick(): one beaten here (the list 0x5dbc24), and it was the skeleton (actor kind 3)
    [7] = function()
      local m, n = r(MAP), 0
      for i = 0, 1023 do
        local p = 0x5dbc24 + 8 * i
        local v = r(p)
        if v == m then n = n + 1 end
        if v == -1 then break end
      end
      if n == 0 then return { type = 'phase', what = 'nobody' } end
      if n == 1 and r(0x5dfca4) == 1 and r(0x5ddc6c) == 3 then return { type = 'phase', what = 'right' } end
      return failed('order', 'worldmap')
    end,
    -- golem_tick(): from tick 970 both arms (actor kinds 5, 6) with their counter (+0xa1c) at 160
    [8] = function()
      local down, lying = 0, 0
      for i = 0, 127 do
        local e = ACTORS + ACTOR * i
        local k = r(e + 0x420)
        if (k == 5 or k == 6) and r(e + 0x424) ~= 0 and rf(e + 0x428) <= 0 then
          down = down + 1
          if r(e + 0xa1c) >= 160 then lying = lying + 1 end
        end
      end
      return { type = 'count', what = 'arms', have = down, need = 2, lying = lying }
    end,
    [9] = function() return { type = 'time', what = 'water', have = math.min(600, r(WET)), need = 600 } end,  -- map_tick_9()
    [10] = function() return count('rocks', marks(5), 5) end,            -- marks_stood(), nest_hall_tick()
    [11] = function() return broken('barrels', 4) end,                   -- volcano_path_tick()
    -- red_slime_hall_tick(): cleared with the four barrels whole (mark 0), then break one
    [12] = function()
      local whole = things(4)
      if mark(0) == 1 then return { type = 'phase', what = 'now' } end
      if whole < 4 then return failed('barrel') end
      return { type = 'left', what = 'foes', have = actor_count(nil) - actor_count(40) }
    end,
    [13] = function() return { type = 'left', what = 'shells', have = actor_count(24) } end,     -- ambush_tick()
    -- nine_marks_tick(): all nine passed without ever holding nothing (0x9e6d7f8) or being below y 20
    [14] = function()
      local o = count('lap', marks(9), 9)
      o.holding, o.high = mem.read_u16(0x9e6d7f8) ~= 0, rf(HER_Y) >= 20
      return o
    end,
    [15] = function() return count('pits', marks(4), 4) end,             -- crab_tick(), ai.c: the crab thrown out of a pit
    -- colliseum_tick(): more than 600 ticks in a row above y -0.2
    [16] = function() return { type = 'time', what = 'high', have = math.min(600, mark(0)), need = 600, up = rf(HER_Y) > -0.2 } end,
    -- far_shore_tick(): from the front, never in water, within 15 of (48, 287)
    [18] = function()
      if backwards() then return failed('back') end
      if r(WET) ~= 0 then return failed('wet') end
      return { type = 'dry' }
    end,
    -- ruins_bridge_tick(): both ends of the railing with y 6.5 and up in between
    [19] = function() local o = count('ends', marks(2), 2); o.on = rf(HER_Y) >= 6.5 return o end,
    [20] = function() return { type = 'spot' } end,                      -- spiral_corridor_tick()
    -- ledge_path_tick(): eight places, then the big one (actor kind 81)
    [21] = function()
      if mark(9) == 0 then return count('graves', marks(8), 8) end
      return { type = 'phase', what = 'big' }
    end,
    -- spirit_room_tick(): every candlestick (object kind 14), then the spirit that comes
    [22] = function()
      if mark(0) ~= 0 then return { type = 'phase', what = 'ghost' } end
      return broken('candles', 14)
    end,
    [23] = function() return count('beams', math.min(3, mark(6)), 3) end,   -- jelly_tick(), shottick.c
    -- waterways_tick(): nobody beaten (mark 0), then stand at (100, -302) below y -23
    [24] = function() if mark(0) ~= 0 then return failed('beaten') end return { type = 'peace' } end,
    [26] = function() return held_fish() end,                            -- nest_bridge_tick(): her state 16 for 120 ticks
    -- bug_tomb_tick(): from the front, never in water, within 5 of (0, 106) above y 25
    [27] = function()
      if backwards() then return failed('back') end
      if r(WET) ~= 0 then return failed('wet') end
      return { type = 'dry' }
    end,
    -- terraces_tick(): from the front, within 12 of (0, 84), never below y 25 (mark 0)
    [28] = function()
      if backwards() then return failed('back') end
      if mark(0) ~= 0 then return failed('fell') end
      return { type = 'high' }
    end,
    [29] = function() return { type = 'left', what = 'shells', have = actor_count(25) } end,     -- garden_tick()
    -- tempest_path_tick(): from the front, to (-62, 257) above y 87 within 1800 ticks of the map
    [30] = function()
      local t = r(0x9b272b4)
      if backwards() then return failed('back') end
      if t >= 1800 and M.chest(30) == 'hidden' then return failed('slow') end
      return { type = 'limit', have = math.min(t, 1800), need = 1800 }
    end,
    -- wyvern_tick(): no horn left (actor kinds 48, 49)
    [31] = function()
      local left = actor_count(48, true) + actor_count(49, true)
      return count('horns', 2 - left, 2)
    end,
    [32] = function() return count('spots', marks(13), 13) end,          -- map_tick_32()
    [34] = function() return count('platforms', marks(7), 7) end,        -- cloister_tick()
    -- crates_tick(): every crystal (object kind 21) gone while one barrel stands (mark 0), then the barrel
    [35] = function()
      local crystals, all = things(21)
      local barrels = things(4)
      if mark(0) ~= 0 then return { type = 'phase', what = 'now' } end
      if barrels == 0 then return failed('barrel') end
      return count('crystals', all - crystals, all)
    end,
    -- palace_gate_tick(): the way open (0x9dbe614), up past z 68 (mark 0), back past z -67
    [36] = function()
      if mark(0) ~= 0 then return { type = 'phase', what = 'return' } end
      if r(0x9dbe614) ~= 0 then return { type = 'phase', what = 'door' } end
      return { type = 'phase', what = 'notyet', foes = actor_count(nil) }
    end,
    -- shade_fell(): she was struck by the balls (61), the ice (58) and the fire (60)
    [37] = function()
      local o = count('spells', marks(3), 3)
      o.hit = { wind = mark(0) ~= 0, ice = mark(1) ~= 0, fire = mark(2) ~= 0 }
      return o
    end,
    [38] = function() return { type = 'spot' } end,                      -- kind_38_float_hit()
    [39] = function() return count('circles', marks(3), 3) end,          -- last_battle_tick()
    -- lonely_ship_tick(): a fish held at z < -166
    [41] = function() return held_fish({ near = rf(HER_Z) < -166 }) end,
    [43] = function() return broken('barrels', 4) end,                   -- map_tick_43()
    -- forest_second_tick(): all gone, one more comes (0x9dbe688), then that one
    [44] = function()
      if r(0x9dbe688) == 0 then return { type = 'left', what = 'foes', have = actor_count(nil) } end
      return { type = 'phase', what = 'extra' }
    end,
    [46] = function() return held_fish() end,                            -- forest_cave_tick()
    [47] = function() return count('glue', math.min(3, r(0x9dbe690)), 3) end,   -- map_tick_47()
  }
  -- → nil when not in a place with a chest; else { kind, chest, type, ... }:
  --   'count' what have need · 'time' what have need (ticks, up to need) · 'limit' have need (ticks used of allowed)
  --   'left' what have (still to beat) · 'phase' what · 'spot' near · 'failed' why retry ('reenter' | 'worldmap') ·
  --   'dry' 'high' 'peace' (nothing spoilt yet).  chest 'appeared' / 'taken' / 'missed' carry no values
  function M.progress()
    local k = M.here()
    if not k or not COND[k] then return nil end
    local chest = M.chest(k)
    local o = {}
    if chest == 'hidden' or chest == 'taken' and select(1, map.hidden_chest()) == 'hidden' then o = COND[k]() end
    o.kind, o.chest = k, chest
    return o
  end
  return M
end

return B
