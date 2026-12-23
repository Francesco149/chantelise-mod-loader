-- core/lua/game.lua — mod.game.* builders: each gets (mem, sym, hook, log, cfg_get, cfg_set, extras) and returns its table.
-- Engine facts: ../chantelise-foss/docs/engine/*.md.  All addresses are the exe's fixed VAs (core/engine.h).
local B = {}

function B.scene(mem)
  local I = mem.i32 and mem or mem
  local M = {}
  local NAME = { [0] = "title", [1] = "field", [3] = "staff_roll", [6] = "shop", [8] = "world_map", [9] = "pause", [10] = "crawl", [11] = "church" }
  function M.id() return mem.read_i32(0x9b27284) end
  function M.name() return NAME[M.id()] or "other" end
  function M.loading() return mem.read_i32(0x9dc0fdc) ~= 0 or mem.read_i32(0x9dc0fe8) ~= 0 end
  return M
end

-- ── mod.game.camera ── camera_tick() 0x43e790 steps once per drawn frame; ../chantelise-foss/docs/engine/heroine.md "The camera and the lock-on".
-- Two halves.  The heading (turn, set_heading) is the game's: walking is relative to it, so it changes play like the camera
-- buttons do.  The drawn view (override, set_fov) is the picture's only: it goes in after camera_tick() and the retail view
-- is put back once the frame is drawn, so the logic (who can be aimed at, how deep an actor is) never sees it.
local ffi, bit = require('ffi'), require('bit')
local FN_VOID = ffi.typeof('void (__cdecl *)(void)')
local PI, TAU = math.pi, 2 * math.pi
local function wrap(a) return a - TAU * math.floor((a + PI) / TAU) end

function B.camera(mem, sym, hook, log, cfg_get, cfg_set, x)
  local C = {}
  local EYE, LOOK_AT = 0x9b27580, 0x9b27598              -- retail's smoothed eye / look point
  local V_EYE, V_LOOK = 0x9e6dcfc, 0x9e6dd08             -- what the view is made of
  local VIEW, VIEW_KEPT, PROJ = 0x9e6dc7c, 0x9e88978, 0x9e6dcbc
  local HEAD, WANT, FOV = 0x9e6dd7c, 0x9c48ee8, 0x9e6dd80
  local AIM, SCRIPTED, CUT = 0x9c48ee0, 0x9b272e4, 0x9b275b0
  local PAUSE, HOLD = 0x9dc1014, 0x9dbe5d4               -- either set: camera_set() leaves camera_tick() out
  local BILL = 0x9b276a4                                 -- three matrices: about x, about y, both (what turns a sheet to the camera)
  local rf, ri, wf = mem.read_f32, mem.read_i32, mem.write_f32
  local function v3(a) return { rf(a), rf(a + 4), rf(a + 8) } end
  C.wrap = wrap

  function C.eye() return v3(V_EYE) end                  -- retail's between frames; shown() = what was drawn
  function C.look() return v3(V_LOOK) end
  function C.heading() return rf(HEAD) end
  function C.heading_target() return rf(WANT) end
  function C.scripted() return ri(SCRIPTED) ~= 0 end
  function C.distance() return rf(0x9b27378) + rf(0x527498) end      -- a boss map's offset + 12
  function C.height() return rf(0x9b2737c) + rf(0x5274a0) end        -- … + 3, over the look point
  function C.look_height() return rf(0x9b27380) + rf(0x52749c) end   -- … + 0.6
  function C.lock() local i = ri(AIM); return i >= 0 and i or nil end
  function C.set_lock(i) mem.write_i32(AIM, i or -1) end
  function C.lock_target()
    local i = C.lock()
    if not i then return end
    local e = 0x57fd30 + 2848 * i
    return { index = i, kind = ri(e + 0x420), x = rf(e + 0x3ec), y = rf(e + 0x3f0), z = rf(e + 0x3f4) }
  end
  -- who has the camera: "free" = the player, in the field
  function C.state()
    local sc = ri(0x9b27284)
    if sc ~= 1 then return sc == 9 and 'pause' or 'scene' end
    if ri(0x9dc0fdc) ~= 0 or ri(0x9dc0fe8) ~= 0 then return 'loading' end
    if ri(PAUSE) ~= 0 then return 'pause' end
    if ri(0x9b2728c) ~= 0 then return 'event' end
    if ri(0x9b27290) ~= 0 or ri(0x9b27294) ~= 0 or ri(0x9b27298) ~= 0 or ri(0x9b2729c) ~= 0 then return 'menu' end
    if not (rf(0x9c48f44) > 0) then return 'down' end
    local d = ri(0x9c48ed0)
    if d >= 12 and d <= 18 then return 'fishing' end
    if ri(SCRIPTED) ~= 0 or ri(0x9b273a4) ~= -1 then return 'scripted' end
    if ri(HOLD) ~= 0 then return 'hold' end              -- the stop of a heavy blow: a few ticks, nothing moves
    return 'free'
  end

  -- ── heading ──
  local function turn_eye(d)                             -- the smoothed eye goes round with it: no lag, no short cut through her
    local c, s = math.cos(d), math.sin(d)
    local ex, ez, lx, lz = rf(EYE), rf(EYE + 8), rf(LOOK_AT), rf(LOOK_AT + 8)
    local px, pz = ex - lx, ez - lz
    wf(EYE, lx + px * c - pz * s); wf(EYE + 8, lz + px * s + pz * c)
  end
  local lock_o, left = nil, nil                          -- lock_follow options; the heading as this tick left it
  -- turn by d radians now (+ = as button 0x400, to the right).  Only while state() is "free".
  function C.turn(d)
    if d == 0 or C.state() ~= 'free' then return false end
    wf(HEAD, wrap(rf(HEAD) + d))
    if C.lock() then if lock_o then lock_o.offset = (lock_o.offset or 0) + d end
    else wf(WANT, wrap(rf(WANT) + d)) end
    turn_eye(d)
    return true
  end
  -- the heading to take: retail eases to it (0.063 a tick); snap = be there at once
  function C.set_heading(r, snap)
    if C.state() ~= 'free' then return false end
    if snap then local d = wrap(r - rf(HEAD)); wf(HEAD, wrap(r)); turn_eye(d) end
    wf(WANT, wrap(r))
    return true
  end
  -- while a target is locked: {rate = most radians a tick (retail 0.063), offset = radians beside it (turn() adds to it)};
  -- nil = retail's own.  Eased, never past the target.
  function C.lock_follow(o) lock_o = o end
  x.on_tick(function()
    if lock_o and left and C.lock() and C.state() == 'free' then
      local want = wrap(rf(WANT) + (lock_o.offset or 0))
      local rate = lock_o.rate or 0.063
      local d = wrap(want - left)
      local s = rate > 0.063 and d * 0.25 or d
      if math.abs(s) < 0.002 then s = d end
      s = math.max(-rate, math.min(rate, s))
      wf(HEAD, wrap(left + s))
    end
    left = rf(HEAD)
  end)

  -- ── the drawn view ──
  local layers = {}
  local shown, before, before2 = nil, nil, nil           -- {eye, look} of the last drawn frames
  local keep, fov, skin45 = nil, nil, true
  local D3 = ffi.typeof('void *(__stdcall *)(float *, float)')
  local D3M = ffi.typeof('void *(__stdcall *)(float *, const float *, const float *)')
  local ROT_X, ROT_Y, MUL = ffi.cast(D3, 0x4810c1), ffi.cast(D3, 0x48115d), ffi.cast(D3M, 0x4806e0)
  local VIEW_MADE = ffi.cast(FN_VOID, 0x401640)
  local FP = ffi.typeof('float *')
  local PERSP = ffi.cast(ffi.typeof('void *(__stdcall *)(float *, float, float, float, float)'), 0x481733)
  local pm = ffi.new('float[16]')
  local function put(p)
    local e, l = p.eye, p.look
    for k = 0, 2 do wf(V_EYE + 4 * k, e[k + 1]); wf(V_LOOK + 4 * k, l[k + 1]) end
    VIEW_MADE()
    local dx, dy, dz = e[1] - l[1], e[2] - l[2], e[3] - l[3]
    if dx == 0 and dz == 0 then dz = 0.01 end
    ROT_X(ffi.cast(FP, BILL), 1.57 - math.atan2(math.sqrt(dx * dx + dz * dz), dy))
    ROT_Y(ffi.cast(FP, BILL + 64), math.atan2(dx, dz) + PI)
    MUL(ffi.cast(FP, BILL + 128), ffi.cast(FP, BILL), ffi.cast(FP, BILL + 64))
  end
  local function keep_retail()
    if not keep then keep = { pose = mem.read_bytes(V_EYE, 24), view = mem.read_bytes(VIEW, 64), bill = mem.read_bytes(BILL, 192) } end
  end
  local was_cut = false
  local P = { eye = { 0, 0, 0 }, look = { 0, 0, 0 } }
  local function ticked()
    before2, before, shown = before, shown, nil
    if #layers == 0 then return end
    for k = 0, 2 do P.eye[k + 1] = rf(V_EYE + 4 * k); P.look[k + 1] = rf(V_LOOK + 4 * k) end
    P.cut, P.state, P.heading = was_cut, C.state(), rf(HEAD)
    if was_cut then before, before2 = nil, nil end
    local any = false
    for i = #layers, 1, -1 do
      local ok, r = pcall(layers[i].fn, P)
      if not ok then log('[camera] override dropped: ' .. tostring(r)); table.remove(layers, i)
      elseif r then any = true end
    end
    if any then
      keep_retail()
      put(P)
    end
    -- kept for frames without a camera_tick() and for the view per refresh
    shown = { eye = { unpack(P.eye) }, look = { unpack(P.look) }, own = any }
  end
  local function set_pre()
    was_cut = ri(CUT) ~= 0
    if fov then wf(FOV, fov) end
    if (ri(PAUSE) ~= 0 or ri(HOLD) ~= 0) and shown and shown.own then keep_retail(); put(shown) end
  end
  -- skinned models have a projection of their own in c2..c5, written when a model is loaded (0x4043f0, far 50000)
  local SVSC = ffi.typeof('int32_t (__stdcall *)(void *, uint32_t, const void *, uint32_t)')
  local cm = ffi.new('float[16]')
  local function proj_post()
    if not fov and skin45 then return end
    local far = 50000 / (1 - 50000)
    for i = 0, 15 do cm[i] = 0 end
    cm[0], cm[5], cm[10], cm[11], cm[14] = rf(PROJ), rf(PROJ + 20), far, far, -1     -- transposed
    local dev = ffi.cast('void ***', mem.read_u32(0x9e6f69c))
    ffi.cast(SVSC, dev[0][0x13c / 4])(dev, 2, cm, 4)
    skin45 = not fov
  end
  local function drawn()                                 -- the frame is out: retail's view back for the logic
    if keep then
      if mem.read_bytes(VIEW_KEPT, 64) == mem.read_bytes(VIEW, 64) then mem.write_bytes(VIEW_KEPT, keep.view) end
      mem.write_bytes(V_EYE, keep.pose); mem.write_bytes(VIEW, keep.view); mem.write_bytes(BILL, keep.bill)
      keep = nil
    end
    if fov and rf(FOV) == fov then
      wf(FOV, 45)
      local asp = rf(PROJ + 20) / rf(PROJ)
      if math.abs(asp - 4 / 3) < 1e-5 then asp = 4 / 3 end
      PERSP(pm, 45 * 0.01745329238474369, asp, 1, 500)   -- the exe's own function: the bits retail would have left
      if rf(0x9e88938 + 20) == rf(PROJ + 20) then wf(0x9e88938, pm[0]); wf(0x9e88938 + 20, pm[5]) end   -- the copy sun_draw() keeps
      wf(PROJ, pm[0]); wf(PROJ + 20, pm[5])
    end
  end
  -- per display refresh (interp.c): the pose between the last two frames, then each layer's late(p)
  local LP = { eye = { 0, 0, 0 }, look = { 0, 0, 0 } }
  local function late(u)
    local a, b = before, shown
    if u < 0 then a, b, u = before2, before, u + 1 end
    if not (a and b and shown) then return end
    for k = 1, 3 do
      LP.eye[k] = a.eye[k] + (b.eye[k] - a.eye[k]) * u
      LP.look[k] = a.look[k] + (b.look[k] - a.look[k]) * u
    end
    LP.alpha, LP.state = u, C.state()
    local any = false
    for i = #layers, 1, -1 do
      if layers[i].late then
        local ok, r = pcall(layers[i].late, LP)
        if not ok then log('[camera] late dropped: ' .. tostring(r)); layers[i].late = nil elseif r then any = true end
      end
    end
    if any then return LP.eye[1], LP.eye[2], LP.eye[3], LP.look[1], LP.look[2], LP.look[3] end
  end
  local installed
  local function install()
    if installed ~= nil then return installed end
    installed = false
    local n = 0
    for _, s in ipairs(hook.calls_to(0x43e790)) do if s == 0x4413d2 and hook.callsite(s, { post = ticked }) then n = n + 1 end end
    for _, s in ipairs(hook.calls_to(0x481733)) do if s == 0x441410 and hook.callsite(s, { post = proj_post }) then n = n + 1 end end
    if n ~= 2 then log('[camera] call sites not found: no overrides'); return false end
    local m = 0
    for _, s in ipairs(hook.calls_to(0x4413c0)) do if hook.callsite(s, { pre = set_pre }) then m = m + 1 end end
    x.on_render(nil, drawn)
    if x.interp_view then x.interp_view(late) end
    log(('[camera] overrides ready (%d draw sites)'):format(m))
    installed = m > 0
    return installed
  end
  -- override(fn[, {late = fn}]) → off().  fn(p) per drawn frame, after retail's camera: p.eye / p.look {x, y, z} to edit,
  -- p.state, p.heading, p.cut (retail jumped there: no easing); return true = draw from it.  Newest first registered last.
  function C.override(fn, o)
    if not install() then return nil end
    local l = { fn = fn, late = o and o.late }
    table.insert(layers, 1, l)
    return function() for i, k in ipairs(layers) do if k == l then table.remove(layers, i) return end end end
  end
  function C.shown() return shown and { eye = { unpack(shown.eye) }, look = { unpack(shown.look) } } or { eye = C.eye(), look = C.look() } end
  -- vertical field of view in degrees for everything the field draws; nil = 45, retail's
  function C.set_fov(d) install(); fov = d and d ~= 45 and math.max(20, math.min(100, d)) or nil end
  function C.fov() return fov or 45 end

  -- ── the collision mesh (docs/engine/maps.md) ──
  local RAY = ffi.cast(ffi.typeof('int32_t (__cdecl *)(float, float, float, float, float, float, float *, void *)'), 0x42f110)
  local GROUND = ffi.cast(ffi.typeof('int32_t (__cdecl *)(float, float, float, void *)'), 0x42ebd0)
  local at, hit = ffi.new('float[1]'), ffi.new('union { float f[24]; int32_t i[24]; }')
  -- the nearest front face on the way from (x, y, z) by (dx, dy, dz) → fraction, normal's y, material kind; nil = free
  function C.ray(px, py, pz, dx, dy, dz)
    if ri(0x9b27284) ~= 1 or ri(0x9dc0fdc) ~= 0 then return nil end
    if RAY(px, py, pz, dx, dy, dz, at, hit) == 0 then return nil end
    return at[0], hit.f[1], ri(0x5e1520 + 152 * hit.i[4] + 3112992 * hit.i[5])
  end
  -- the ground under a point (searched from 1.5 above it, 28.5 down) → y, normal's y; nil = none
  function C.ground(px, py, pz)
    if ri(0x9b27284) ~= 1 or ri(0x9dc0fdc) ~= 0 then return nil end
    ffi.fill(hit, 96)
    if GROUND(px, py, pz, hit) ~= 1 then return nil end
    return hit.f[3], hit.f[1]
  end
  -- a world point on the 640 × 480 picture (retail's on_screen, live view) → x, y, in front?
  function C.project(px, py, pz) local sx, sy, d = mem.project(px, py, pz); return sx, sy, d < 0 end
  return C
end

-- ── mod.game.heroine ── her record 0x9c48b88 (heroine.md "Her record"), read only
function B.heroine(mem)
  local H, rf, ri = {}, mem.read_f32, mem.read_i32
  local DO = { [0] = 'free', 'down', 'blow1', 'blow2', 'blow3', 'air1', 'air2', 'earth', 'earth_air', 'earth_land', [11] = 'bend', [12] = 'cast', [14] = 'wait',
               [15] = 'reel', [16] = 'land', [17] = 'late', [18] = 'lost', [20] = 'charge_fire', [21] = 'charge_water', [22] = 'charge_earth', [24] = 'charge_poison',
               [25] = 'charge_paralysis', [26] = 'charge_void', [27] = 'charge_darkness' }
  function H.pos() return rf(0x9c48d90), rf(0x9c48d94), rf(0x9c48d98) end
  function H.velocity() return rf(0x9c48d9c), rf(0x9c48da0), rf(0x9c48da4) end
  function H.facing() return rf(0x9c48ee4) end                       -- 0 = +z; "away from the camera" = -camera.heading()
  function H.ground() return rf(0x9c48c10) end                       -- -100 = none
  function H.on_ground() return rf(0x9c48d94) == rf(0x9c48c10) end
  function H.state() local d = ri(0x9c48ed0); return DO[d] or 'other', ri(0x9c48ed4), d end   -- name, ticks in it, number
  function H.dodging() return ri(0x9c48c04) > 0 end
  function H.health() return rf(0x9c48f44) end
  function H.safe() return ri(0x9c48f4c) end                         -- ticks nothing can hit her
  function H.in_water() return ri(0x9c48e48) == 1 end
  function H.equipment() local t = {} for i = 0, 15 do t[i] = ri(0x9c48efc + 4 * i) end return t end
  return H
end

return B
