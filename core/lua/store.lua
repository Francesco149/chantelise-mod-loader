-- core/lua/store.lua — mod.store: per-save mod data that follows the game's own saving and loading.
-- Embedded into d3d8.dll; ONE instance shared by every mod (built once by lua_host.c with mem, hook, log, gamedir,
-- mkdir, on_tick); each mod gets a view of its own table (S.view(id)).
--
-- save.dat stays vanilla: the data lives beside it, one text file per slot — <game>\cml_saves\slot_N.txt — stamped with
-- a hash of the slot's 17068 bytes as the file has them.  A slot saved without the loader has another hash: its file is
-- ignored, the store starts empty and info().stale says so.
--
-- The game (chantelise-foss docs/engine/system.md "Saving and loading"): the file block 0x9c4e140 (what was read / is
-- written), the live block 0x9c3c368 (what is played on), 3 slots of 17068 bytes each, slot number 0x9b272ac.
--   save_commit(slot) 0x464950   live slot → file block → save.dat; -1 = no slot (options, an unlock, a slot deleted)
--   save_load() 0x4648b0         save.dat → both blocks: at start and every time the title opens
-- There is no "load slot" call: leaving the title for a game is the load.  What was not saved is gone with the title,
-- mod data included.
local mem, hook, log, gamedir, mkdir, on_tick = ...
local ffi, bit = require('ffi'), require('bit')
local S = {}
local DIR = gamedir .. 'cml_saves\\'
local FILE, STRIDE, NSLOT = 0x9c4e140, 17068, 3
local SCENE, SLOT, STORY = 0x9b27284, 0x9b272ac, 0x9b2741c

local live = {}            -- mod id → table
local listeners = {}       -- { id, fn }
local info = { slot = nil, stale = false, reason = 'boot', loads = 0, saves = 0 }
local run = nil            -- which game this is: { id, start = 'new' | 'continue', slot }; nil at the title
local seq = 0
local function mint()
  seq = seq + 1
  return ('%x-%x-%d'):format(os.time(), math.floor(os.clock() * 1000) % 0x100000, seq)
end

-- ── values: nil / boolean / number / string / tables of those (string or integer keys) ──
local function copy(v, depth)
  if type(v) ~= 'table' then return v end
  depth = depth or 0
  if depth > 16 then error('mod.store: table nested too deep (a cycle?)') end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x, depth + 1) end
  return t
end
local function check(v, depth)
  local tv = type(v)
  if tv == 'nil' or tv == 'boolean' or tv == 'string' then return end
  if tv == 'number' then if v ~= v or v == math.huge or v == -math.huge then error('mod.store: nan / inf') end return end
  if tv ~= 'table' then error('mod.store: cannot keep a ' .. tv) end
  depth = depth or 0
  if depth > 16 then error('mod.store: table nested too deep (a cycle?)') end
  for k, x in pairs(v) do
    if type(k) ~= 'string' and not (type(k) == 'number' and k == math.floor(k)) then error('mod.store: key must be a string or an integer') end
    check(x, depth + 1)
  end
end

-- ── the file format: a data-only literal, read by our own parser (never loadstring: a save file may come from
-- anywhere) ──
local function ser(v, out, ind)
  local tv = type(v)
  if tv == 'string' then out[#out + 1] = ('%q'):format(v):gsub('\\\n', '\\n'):gsub('\r', '\\r')
  elseif tv == 'number' then out[#out + 1] = (v == math.floor(v) and math.abs(v) < 2 ^ 53) and ('%d'):format(v) or ('%.17g'):format(v)
  elseif tv == 'boolean' then out[#out + 1] = tostring(v)
  elseif tv == 'table' then
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
      if type(a) == type(b) then return a < b end
      return type(a) == 'number'
    end)
    out[#out + 1] = '{\n'
    for _, k in ipairs(keys) do
      out[#out + 1] = ind .. ' ['
      ser(k, out, ind)
      out[#out + 1] = '] = '
      ser(v[k], out, ind .. ' ')
      out[#out + 1] = ',\n'
    end
    out[#out + 1] = ind .. '}'
  else out[#out + 1] = 'nil' end
end
function S.encode(v) local out = {}; ser(v, out, ''); return table.concat(out) end
function S.decode(s)
  local i = 1
  local function ws() i = s:find('%S', i) or #s + 1 end
  local value
  local function str()
    local out, j = {}, i + 1
    while true do
      local c = s:sub(j, j)
      if c == '' then error('unterminated string') end
      if c == '"' then i = j + 1; return table.concat(out) end
      if c == '\\' then
        local d = s:sub(j + 1, j + 1)
        local num = s:match('^%d%d?%d?', j + 1)
        if num then out[#out + 1] = string.char(tonumber(num)); j = j + 1 + #num
        else out[#out + 1] = (d == 'n' and '\n') or (d == 'r' and '\r') or (d == 't' and '\t') or d; j = j + 2 end
      else out[#out + 1] = c; j = j + 1 end
    end
  end
  function value(depth)
    ws()
    local c = s:sub(i, i)
    if c == '"' then return str() end
    if c == '{' then
      if depth > 16 then error('nested too deep') end
      local t = {}
      i = i + 1
      while true do
        ws()
        if s:sub(i, i) == '}' then i = i + 1; return t end
        if s:sub(i, i) ~= '[' then error('expected [ at ' .. i) end
        i = i + 1
        local k = value(depth + 1)
        ws(); if s:sub(i, i) ~= ']' then error('expected ] at ' .. i) end
        i = i + 1
        ws(); if s:sub(i, i) ~= '=' then error('expected = at ' .. i) end
        i = i + 1
        if type(k) ~= 'string' and type(k) ~= 'number' then error('bad key at ' .. i) end
        t[k] = value(depth + 1)
        ws(); if s:sub(i, i) == ',' then i = i + 1 end
      end
    end
    local w = s:match('^[%w%.%+%-]+', i)
    if not w then error('unexpected character at ' .. i) end
    i = i + #w
    if w == 'true' then return true elseif w == 'false' then return false elseif w == 'nil' then return nil end
    local n = tonumber(w)
    if not n then error('bad value "' .. w .. '"') end
    return n
  end
  local ok, v = pcall(value, 0)
  if not ok then return nil, v end
  return v
end

local function path(slot) return ('%sslot_%d.txt'):format(DIR, slot) end
local function slot_hash(slot)
  local p, h = ffi.cast('int32_t *', FILE + slot * STRIDE), 0
  for i = 0, STRIDE / 4 - 1 do h = bit.tobit(bit.bxor(bit.rol(h, 5), p[i]) + i) end
  return bit.tohex(h)
end
local function occupied(slot) return (mem.read_i32(FILE + slot * STRIDE + 8) or 0) ~= 0 end
local function fire(reason)
  info.reason = reason
  for _, l in ipairs(listeners) do
    local ok, err = pcall(l.fn, reason, info.slot)
    if not ok then log(('[store] %s on_load error: %s'):format(l.id, tostring(err))) end
  end
end
local function clear() for id in pairs(live) do live[id] = {} end end

local function write(slot)
  local f0 = io.open(path(slot), 'rb')
  local mods, any = {}, false
  for id, t in pairs(live) do if next(t) ~= nil then mods[id] = t; any = true end end
  if f0 then f0:close() elseif not any then return end      -- nothing to say and no older file to replace
  mkdir(DIR)
  local f, err = io.open(path(slot), 'wb')
  if not f then log('[store] cannot write ' .. path(slot) .. ': ' .. tostring(err)); return end
  f:write('-- Chantelise Mod Loader: mod data for save slot ', tostring(slot + 1), ' (kept beside save.dat; the save itself is vanilla)\n')
  f:write(S.encode({ format = 1, slot = slot, checksum = slot_hash(slot), run = run and run.id, mods = mods }), '\n')
  f:close()
  info.slot, info.stale, info.saves = slot, false, info.saves + 1
end
local function read(slot)
  clear()
  info.slot, info.stale, info.loads = slot, false, info.loads + 1
  local f = io.open(path(slot), 'rb')
  if not f then return nil end
  local text = f:read('*a')
  f:close()
  local t, err = S.decode((text:gsub('^%-%-[^\n]*\n', '')))
  if type(t) ~= 'table' or type(t.mods) ~= 'table' then
    log(('[store] slot %d: unreadable mod data (%s): starting empty'):format(slot + 1, tostring(err)))
    info.stale = true
    return
  end
  if t.checksum ~= slot_hash(slot) then
    log(('[store] slot %d was saved without its mod data: starting empty'):format(slot + 1))
    info.stale = true
    return
  end
  for id, v in pairs(t.mods) do if type(v) == 'table' then live[id] = v end end
  return type(t.run) == 'string' and t.run or nil
end

function S.run() return run and { id = run.id, start = run.start, slot = run.slot } or nil end
function S.dir() return DIR end
-- mod.game.save.write called save_commit itself, past the call sites below
function S.written(slot) if run then run.slot = slot end write(slot) end
function S.path(slot) return path(slot) end

-- ── per-mod view ──
function S.view(id)
  live[id] = live[id] or {}
  local V = {}
  function V.get(key, default)
    local v = live[id][key]
    if v == nil then return default end
    return v
  end
  function V.set(key, value)
    if type(key) ~= 'string' then error('mod.store.set: key must be a string') end
    check(value)
    live[id][key] = copy(value)
    return value
  end
  function V.all() return live[id] end
  function V.active() return run ~= nil end                 -- a game is running (not the title, not the credits)
  function V.clear() live[id] = {} end
  -- fn(reason, slot) after the table changed under the mod: "load" (a saved game goes on), "new" (a new game: empty),
  -- "title" (back at the title: empty)
  function V.on_load(fn) listeners[#listeners + 1] = { id = id, fn = fn } end
  function V.info() return { slot = info.slot, stale = info.stale, reason = info.reason, loads = info.loads, saves = info.saves, dir = DIR } end
  return V
end

-- ── hooks ──
local installed = false
function S.install()
  if installed then return end
  installed = true
  local n, arg = 0, nil
  for _, site in ipairs(hook.calls_to(0x464950)) do
    n = n + 1
    hook.callsite(site, { pre = function(c) arg = mem.read_i32(c.esp) end, post = function()
      local ok, err = pcall(function()
        if arg and arg >= 0 and arg < NSLOT then
          if run then run.slot = arg end
          write(arg)
        elseif arg == -1 then                              -- a deleted slot takes its mod data along
          for i = 0, NSLOT - 1 do if not occupied(i) then os.remove(path(i)) end end
        end
      end)
      if not ok then log('[store] save error: ' .. tostring(err)) end
    end })
  end
  local prev = -1
  on_tick(function()
    local scene = mem.read_i32(SCENE)
    if scene == prev then return end
    if scene == 0 then
      clear()
      info.slot, info.stale, run = nil, false, nil
      if prev ~= -1 then fire('title') end
    elseif not run and (scene == 1 or scene == 8) then      -- left the title for a game
      local slot = mem.read_i32(SLOT)
      if mem.read_i32(STORY) == 0 and slot >= 0 and slot < NSLOT and occupied(slot) then
        run = { id = read(slot) or mint(), start = 'continue', slot = slot }
        fire('load')
      else
        clear()
        info.slot, info.stale = slot, false
        run = { id = mint(), start = 'new', slot = slot }
        fire('new')
      end
    end
    prev = scene
  end)
  log(('[store] per-save mod data in %s (%d call sites of save_commit)'):format(DIR, n))
end

return S
