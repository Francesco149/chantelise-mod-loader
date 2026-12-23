-- core/lua/ui.lua — mod.ui.native: pages in the game's own Options, drawn with the game's frame, glyphs, plates, hand.
-- Embedded into d3d8.dll; ONE instance shared by every mod (built once by lua_host.c with mem, sym, hook, log).
-- Engine facts: ../chantelise-foss docs/engine/ui.md, src/titlemenu.c titledraw.c menu.c pausepages.c pausedraw.c.
--
-- Hosts:
--   title  — tick 0x47c650 (one site, scene_update), page 0x9e9f208 == 3, open 0x9e9f204 0..10, row 0x9e9f210; drawn inside
--            title_screen_draw 0x47d3e0: the frame (0x47d63c), eleven texts at six sites, the hand last (0x47de77)
--   pause  — tick 0x468b30 (one site 0x468aa9), row 0x9e8873c; drawn by 0x46ac10 (one site 0x46bc05), its help line 0x46c213
--   hub    — the pause menu's extra entry: a SECOND row of type 3 (Options) in retail's own list.  Everything retail does
--            for it is what it does for Options (press animation, slide, closing, sounds); we only paint the plate and
--            show our pages instead of the five rows.
-- With at least one mod page the Options page gets a header (the page's name between arrows): Up from the first row
-- reaches it, Left / Right there switch pages.  On a mod page the game's own tick sees only Button 2, which closes Options
-- as always.  Only menu state is written (the hand), and the pad's two edge words, put back right after the call.
local mem, sym, hook, log, assets, frame = ...
local ffi = require('ffi')
local bit = require('bit')
local band, bor, lshift = bit.band, bit.bor, bit.lshift
local floor, max, min, abs, sin = math.floor, math.max, math.min, math.abs, math.sin

local N = {}
N.HOSTS = { 'title', 'pause', 'hub' }

-- ── retail functions (cdecl / COM through FFI; engine thread, inside the game's scene only) ──
local DEV = 0x9e6f69c
local QUAD   = ffi.cast('void (__cdecl *)(float *, float *, const void *, unsigned)', 0x405980)
local FLUSH  = ffi.cast('void (__cdecl *)(void)', 0x405e00)
local STATES = ffi.cast('void (__cdecl *)(void)', 0x47d2e0)
local TEXT   = ffi.cast('double (__cdecl *)(float, float, const char *, unsigned, float)', 0x466d00)
local GLYPH  = ffi.cast('int *(__cdecl *)(const char *)', 0x466ee0)
local SE     = ffi.cast('void (__cdecl *)(int)', 0x47b710)
local HAND_T = ffi.cast('void (__cdecl *)(float, float)', 0x4307b0)     -- the menus' hand, 6 ticks
local HAND_P = ffi.cast('void (__cdecl *)(float, float)', 0x468af0)     -- the pause menu's, 8 ticks
-- ctypes made ONCE: a declaration string per ffi.cast mints a new ctype each call and fills LuaJIT's ctype table
local SETTSS = ffi.typeof('long (__stdcall *)(void *, unsigned, unsigned, unsigned)')   -- vtable 0xfc
local SETTEX = ffi.typeof('long (__stdcall *)(void *, unsigned, void *)')               -- vtable 0xf4
local PPV, PPPV, PINT, PVOID = ffi.typeof('void **'), ffi.typeof('void ***'), ffi.typeof('int *'), ffi.typeof('void *')
local PF, PU, PB = ffi.typeof('float *'), ffi.typeof('unsigned *'), ffi.typeof('unsigned char *')
local OP = { x1 = 4, x2 = 5, add = 7 }                                  -- MODULATE, MODULATE2X, ADD
local MOVE, OK, BACK, NO = 326, 323, 317, 362
N.SE = { move = MOVE, ok = OK, back = BACK, refuse = NO, buy = 333, open = 363 }

local function i32(a) return ffi.cast(PINT, a)[0] end
local function dev() local d = ffi.cast(PPV, DEV)[0]; return d ~= nil and d or nil end
local function vt(d, i, T) return ffi.cast(T, ffi.cast(PPPV, d)[0][i]) end
local function colorop(op) local d = dev(); if d then vt(d, 63, SETTSS)(d, 0, 1, op) end end
local function filter(f) local d = dev(); if d then local S = vt(d, 63, SETTSS); S(d, 0, 17, f); S(d, 0, 16, f) end end   -- 1 point, 2 linear
local function settex(t) local d = dev(); if d then vt(d, 61, SETTEX)(d, 0, ffi.cast(PVOID, t)) end end
local function argb_of(c) return bit.tobit(c or 0xffffffff) % 0x100000000 end
local function winfont() return band(ffi.cast(PB, 0x9b277b0)[0], 1) ~= 0 end   -- chante.ini fontmode2: a Windows font
local fdst, fsrc = ffi.new('float[4]'), ffi.new('float[4]')

-- ── quads ──
-- A mod's quad is centred in widescreen like the menus (outside anchored()): the HUD table keys on the texture, and a mod
-- showing a HUD picture somewhere else must not take that picture's rule.
local anchor_side = nil
local function with_anchor(side, fn, ...)
  local prev = anchor_side
  anchor_side = side
  assets.anchor(side)
  local ok, err = pcall(fn, ...)
  anchor_side = prev
  assets.anchor(prev)
  if not ok then error(err, 0) end
end
local function add(rec, x, y, w, h, l, t, r, b, argb)
  fdst[0], fdst[1], fdst[2], fdst[3] = x, y, w, h
  fsrc[0], fsrc[1], fsrc[2], fsrc[3] = l, t, r, b
  QUAD(fdst, fsrc, rec, argb_of(argb))
end
function N.quad(slot, x, y, w, h, l, t, r, b, argb)
  if not slot then return false end
  local s = ffi.cast(PINT, slot)
  if s[0] == 0 then return false end
  settex(s[0])
  if not anchor_side then assets.anchor('C') end
  add(s, x, y, w, h, l, t, r, b, argb)
  FLUSH()
  if not anchor_side then assets.anchor(nil) end
  return true
end
local white = ffi.new('int[4]', 0, 1, 1, 0)
function N.fill(x, y, w, h, argb)
  settex(0)
  if not anchor_side then assets.anchor('C') end
  add(white, x, y, w, h, 0, 0, 1, 1, argb)
  FLUSH()
  if not anchor_side then assets.anchor(nil) end
end
-- many at once, in one draw call: { x, y, w, h, argb, x, y, … }, moved by dx, dy (a drawing of coloured cells)
function N.fills(t, dx, dy)
  settex(0)
  if not anchor_side then assets.anchor('C') end
  for i = 1, #t, 5 do add(white, t[i] + (dx or 0), t[i + 1] + (dy or 0), t[i + 2], t[i + 3], 0, 0, 1, 1, t[i + 4]) end
  FLUSH()
  if not anchor_side then assets.anchor(nil) end
end

-- ── text in the game's glyphs ──
-- The strings are Shift-JIS; ASCII is itself.  The game's text functions write into the caller's string when they meet a
-- "~" (two bytes, the next letter lost), so every string goes through a copy, "~" as the wide tilde it would become.
local function clean(s)
  return (tostring(s):sub(1, 480):gsub('~', '\129\96'))
end
local buf = ffi.new('char[1024]')
-- sjis(utf8) → the bytes for the game's glyphs (what code page 932 has; the rest "?")
pcall(ffi.cdef, [[int __stdcall MultiByteToWideChar(unsigned, unsigned long, const char *, int, wchar_t *, int);
int __stdcall WideCharToMultiByte(unsigned, unsigned long, const wchar_t *, int, char *, int, const char *, int *);]])
function N.sjis(s)
  s = tostring(s)
  if not s:find('[\128-\255]') then return s end
  local w, o = ffi.new('wchar_t[?]', #s + 1), ffi.new('char[?]', #s * 2 + 2)
  local n = ffi.C.MultiByteToWideChar(65001, 0, s, #s, w, #s + 1)
  n = ffi.C.WideCharToMultiByte(932, 0, w, n, o, #s * 2 + 2, '?', nil)
  return ffi.string(o, n)
end
local widths, nwidths = {}, 0
function N.measure(s, scale)
  s = clean(s)
  local wf = winfont()
  local c = widths[s]
  if not c or c.wf ~= wf then
    ffi.copy(buf, s)
    local w = 0
    if wf then w = tonumber(TEXT(0, -60, buf, 0xffffffff, 1))
    else
      local i = 0
      while buf[i] ~= 0 do
        local g = GLYPH(buf + i)
        if g ~= nil then w = w + (g[1] - 3) * 0.494 end                 -- 0.65 × 0.76
        i = i + (band(buf[i], 0x80) ~= 0 and 2 or 1)
      end
    end
    if nwidths > 2000 then widths, nwidths = {}, 0 end
    c = { w = w, wf = wf }
    widths[s] = c; nwidths = nwidths + 1
  end
  return wf and c.w or c.w * (scale or 1)
end
-- align 'l' | 'c' (x = the middle) | 'r' (x = the right edge).  op: 'x1' (default: white is 0xffffffff), 'x2' (the title's
-- double brightness: white is 0xff7f7f7f), 'add'.  Letters are 20.7 high at scale 1, about y + 5 .. y + 20 inked.
function N.text(x, y, s, argb, scale, align, op)
  scale = scale or 1
  if align == 'c' then x = x - N.measure(s, scale) / 2 elseif align == 'r' then x = x - N.measure(s, scale) end
  s = clean(s)
  ffi.copy(buf, s)
  colorop(OP[op or 'x1'] or 4)
  if not anchor_side then assets.anchor('C') end
  local w = tonumber(TEXT(x, y, buf, argb_of(argb), scale))
  if not anchor_side then assets.anchor(nil) end
  colorop(4)
  return w
end
-- s broken at spaces into lines at most w wide (at most n of them; the last one takes the rest)
function N.wrap(s, w, scale, n)
  local out, line = {}, ''
  for word in tostring(s):gmatch('%S+') do
    local try = line == '' and word or line .. ' ' .. word
    if line ~= '' and N.measure(try, scale) > w and #out + 1 < (n or 99) then out[#out + 1] = line; line = word else line = try end
  end
  out[#out + 1] = line
  return out
end
local function fitted(x, y, s, room, argb, scale, least)   -- shrunk to its room, still centred on the row
  local w = N.measure(s, scale)
  local k = w > room and max(least or 0.6, scale * room / w) or scale
  N.text(x, y + (scale - k) * 11, s, argb, k)
  return N.measure(s, k)
end
function N.se(id) SE(N.SE[id] or id or MOVE) end

-- ── painted labels (core/label.c): text as a texture in the style of the game's painted plates ──
-- label(text, style) → { slot, w, h } (cached per text + style; nil before the device exists).  style: face (GDI name),
-- px (letter height), weight, italic, squeeze (width in %, 100 = the face's own), top / bottom (fill gradient, 0xRRGGBB),
-- edge_rgb, edge (width), shadow (offset), fat (0..4: thicker strokes).  draw_label(l, cx, cy [, argb, scale]) centres it.
N.STYLE = {
  menu     = { face = 'Comic Sans MS', px = 22, weight = 900, squeeze = 84, top = 0xd8d8d8, bottom = 0xb0b0b0, edge_rgb = 0x343434, edge = 2, shadow = 0, fat = 2 },
  menu_sel = { face = 'Comic Sans MS', px = 22, weight = 900, squeeze = 84, top = 0xffff10, bottom = 0xfff000, edge_rgb = 0x1c4a1c, edge = 2, shadow = 0, fat = 2 },
  toast    = { face = 'Comic Sans MS', px = 18, weight = 900, squeeze = 90, top = 0xffffff, bottom = 0xd8e4ff, edge_rgb = 0x14182c, edge = 2, shadow = 1, fat = 1 },
}
local labels = {}
function N.label(text, style)
  style = style or N.STYLE.menu
  local key = table.concat({ text, style.face or '', style.px or 0, style.weight or 0, style.top or 0, style.bottom or 0,
                             style.edge_rgb or 0, style.edge or -1, style.shadow or -1, style.italic and 1 or 0, style.fat or 0,
                             style.squeeze or 100 }, '|')
  local l = labels[key]
  if l == nil then
    if not dev() then return nil end
    local slot, w, h = assets.label(text, style)
    l = slot and { slot = slot, w = w, h = h } or false
    labels[key] = l
  end
  return l or nil
end
function N.draw_label(l, cx, cy, argb, scale)
  if not l then return false end
  scale = scale or 1
  local w, h = l.w * scale, l.h * scale
  return N.quad(l.slot, cx - w / 2, cy - h / 2, w, h, 0, 0, l.w, l.h, argb)
end

-- ── the game's pieces ──
local slots = {}
local function slot(path)
  local s = slots[path]
  if s and mem.read_u32(s) ~= 0 then return s end
  s = assets.slot(path)
  slots[path] = s
  return s
end
N.slot = slot
local WINDOW, PLATES, EQUIP, SYSTEM = 0x9e56d60, 0x9e56728, 0x9e56718, 0x9e56678   -- records: window, statas_win, soubi_win, system
-- the game's window frame (0x46b690: nine pieces of bmp/window.tga, 20 at the edge), by its outer box; argb for fading
function N.panel(x, y, w, h, argb)
  if i32(WINDOW) == 0 then N.fill(x, y, w, h, bor(band(argb or 0xffffffff, 0xff000000), 0x101840)) return false end
  settex(i32(WINDOW))
  if not anchor_side then assets.anchor('C') end
  filter(1)                                                  -- as the game: no seams between the nine pieces
  local rec = ffi.cast(PINT, WINDOW)
  -- quad_add() cuts a place down to whole pixels and leaves the size as it is: at any scale but whole ones the pieces would part by a
  -- pixel or lie over each other.  So the four lines each way are put on whole pixels here.
  local k = i32(0x52bda0) / 640
  local function px(v) return floor(v * k + 0.01) end
  local X, Y = { [0] = px(x), px(x + 20), px(x + w - 20), px(x + w) }, { [0] = px(y), px(y + 20), px(y + h - 20), px(y + h) }
  for r = 0, 2 do for c = 0, 2 do
    add(rec, (X[c] + 0.01) / k, (Y[r] + 0.01) / k, (X[c + 1] - X[c]) / k, (Y[r + 1] - Y[r]) / k, 20 * c, 20 * r, 20 * c + 20, 20 * r + 20, argb)
  end end
  FLUSH()
  filter(2)
  if not anchor_side then assets.anchor(nil) end
  return true
end
-- the same by its middle and inner size, as the game's own calls give it
function N.frame(cx, cy, iw, ih, argb) return N.panel(cx - iw / 2 - 20, cy - ih / 2 - 20, iw + 40, ih + 40, argb) end
-- the pointing hand, its finger 40 right of x, its middle at y; swings with tick
function N.hand(x, y, tick, argb)
  return N.quad(SYSTEM, x - abs(sin((tick or i32(0x9b273ac)) * 0.1)) * 8, y - 20, 40, 40, 192, 0, 232, 40, argb)
end
-- a plate of the pause menu (bmp/statas_win.tga: green with yellow letters = chosen, grey = not), without its word: the
-- ends of the "Save" plate and a clean strip between them, with a label painted on.  Only while the pause menu's pictures
-- are loaded; elsewhere a small window frame with text.  x, y = the cell's corner (224 × 40).
function N.plate(x, y, text, on, argb, glow)
  local a = argb or 0xffffffff
  if i32(PLATES) == 0 then
    N.panel(x, y - 4, 224, 46, a)
    N.text(x + 112, y + 8, text, on and 0xffffff37 or 0xffffffff, 1, 'c')
    return false
  end
  local v = on and 160 or 400
  local g = glow or 0
  local col = bor(band(a, 0xff000000), g * 0x010101)
  local l0, l1, r0 = 288, 358, 464
  if not on then l0, l1, r0 = 312, 384, 496 end
  settex(i32(PLATES)); colorop(7)
  if not anchor_side then assets.anchor('C') end
  local rec, lx = ffi.cast(PINT, PLATES), x + l0 - 288
  local wl, wr = l1 - l0, 512 - r0
  add(rec, lx, y, wl, 40, l0, v, l1, v + 40, col)
  add(rec, x + 224 - wr, y, wr, 40, r0, v, 512, v + 40, col)
  add(rec, lx + wl, y, 224 - wr - wl - (l0 - 288), 40, l1 - 26, v, l1 - 1, v + 40, col)
  FLUSH()
  if not anchor_side then assets.anchor(nil) end
  local l = N.label(text, on and N.STYLE.menu_sel or N.STYLE.menu)
  if l then N.draw_label(l, x + (on and 107 or 131), y + 19, bor(band(a, 0xff000000), g * 0x010101), min(1, (on and 190 or 172) / (l.w - 8))) end
  colorop(4)
  return true
end
-- a window with lines of text
function N.help_box(x, y, lines, w, scale)
  scale = scale or 0.8
  local lh = 26 * scale
  w = w or 0
  if w == 0 then for _, l in ipairs(lines) do w = max(w, N.measure(l, scale)) end; w = w + 40 end
  N.panel(x, y, w, #lines * lh + 26)
  for i, l in ipairs(lines) do N.text(x + 20, y + 12 + (i - 1) * lh, l, 0xffffffff, scale) end
end
-- a list in a window with the hand at the chosen row: list_menu{rows = {label | {label, value, new, dim}…}, sel (1-based),
-- open (0..1: slides in from the right as the title's pages do), tick, x, y (the middle; default 320, 240), width, title, top,
-- visible}.  Render only: the mod owns the state.
function N.list_menu(o)
  local n = #o.rows
  local vis = min(n, o.visible or n)
  local top = max(0, min(o.top or 0, n - vis))
  if o.sel then if o.sel - 1 < top then top = o.sel - 1 elseif o.sel > top + vis then top = o.sel - vis end end
  local w, h = o.width or 300, vis * 32 + (o.title and 34 or 0) + 8
  local cx, cy = (o.x or 320) + (1 - max(0, min(1, o.open or 1))) * 480, o.y or 240
  N.frame(cx, cy, w, h)
  local x, y = cx - w / 2 + 22, cy - h / 2 + 4
  if o.title then N.text(cx, y - 4, o.title, 0xffffff37, 1, 'c'); y = y + 34 end
  for k = 1, vis do
    local r = o.rows[top + k]
    local t = type(r) == 'table'
    local col = t and r.dim and 0xff7f7f7f or (top + k == o.sel and 0xffffff37 or 0xffffffff)
    local ry = y + (k - 1) * 32
    N.text(x, ry, t and (r.label or r[1]) or r, col)
    if t and r.value then N.text(cx + w / 2, ry, r.value, col, 1, 'r') end
    if t and r.new then N.text(cx + w / 2, ry + 4, 'New!', 0xffffff37, 0.7, 'r') end
  end
  if o.sel then N.hand(x - 40, y + (o.sel - 1 - top) * 32 + 14, o.tick) end
end
function N.swatch(x, y, w, h, argb)
  N.fill(x - 2, y - 2, w + 4, h + 4, 0xffffffff)
  N.fill(x - 1, y - 1, w + 2, h + 2, 0xff101830)
  N.fill(x, y, w, h, argb)
end

-- ── pages ──
local pages = {}
local st = { host = nil, page = 0, row = 0, top = 0, header = false }
-- where things stand on a page, per host: the frame's middle and inner size, the first row, the distance between rows, how many
-- are shown, the labels' x, the hand's x left of them and its y from a row's text
local L = {
  title = { cx = 320, cy = 352, w = 460, h = 160, y0 = 266, pitch = 28, vis = 5, hdx = -44, hdy = 14, wrap = true,
            sel = 0xfffefe00, norm = 0xfffefefe, dim = 0xff808080 },
  pause = { cx = 240, cy = 182, w = 430, h = 224, y0 = 77, pitch = 37, vis = 6, hdx = -8, hdy = 0, wrap = false,
            sel = 0xffffffff, norm = 0xffffffff, dim = 0xff808080 },
}
L.hub = L.pause

-- page(menu, title, rows): menu = "options" (title and pause), "title.options", "pause.options", or "pause" = under the
-- pause menu's own extra entry.  Row = { label, value = fn → string | nil, step = fn(dir) → false = nothing changed,
-- activate = fn, alt = fn (Button 3), help = string | fn, enabled = fn, swatch = fn → argb, center = bool }.
-- The page: .rows (may be changed any time), .width (inner width), .visible (rows shown at most), .hidden, .on_open(page),
-- .order (lower = earlier, 50 = as made), .on_close(page), .on_change(page, row) after a row changed something, .draw(slide_x, slide_y, row) for more pictures.
function N.page(menu, title, rows, owner)
  local hosts = (menu == 'title.options' and { title = true }) or (menu == 'pause.options' and { pause = true })
             or (menu == 'pause' and { hub = true }) or { title = true, pause = true }
  local p = { title = title, rows = rows or {}, hosts = hosts, owner = owner }
  pages[#pages + 1] = p
  N.install()
  log(('[ui] page "%s" (%d rows) on %s%s%s'):format(title, #p.rows, hosts.title and 'title ' or '', hosts.pause and 'pause ' or '',
      hosts.hub and 'the pause menu' or ''))
  return p
end
function N.choice(t)
  local r = { label = t.label, help = t.help, enabled = t.enabled, default = t.default }
  local function idx()
    local cur = t.get()
    for i, v in ipairs(t.values) do if v == cur then return i end end
    return nil
  end
  function r.value()
    local i = idx()
    if not i then return t.unknown or tostring(t.get()) end
    return (t.labels and t.labels[i]) or tostring(t.values[i])
  end
  function r.step(dir)
    local i, n = idx(), #t.values
    if not i then i = dir > 0 and 0 or n + 1 end
    local j = i + dir
    if t.wrap then j = (j - 1) % n + 1 elseif j < 1 or j > n then return false end
    t.set(t.values[j])
    return true
  end
  if t.default ~= nil then r.alt = t.alt or function() t.set(t.default) end else r.alt = t.alt end
  return r
end
function N.toggle(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  o.values, o.labels = { true, false }, t.labels or { 'ON', 'OFF' }
  local r = N.choice(o)
  local step = r.step
  function r.activate() t.set(not t.get()) end
  r.step = function(d) if (t.get() and true or false) == (d < 0) then return false end return step(d) end   -- ON is left, as the game's
  return r
end
function N.number(t)
  local r = { label = t.label, help = t.help, enabled = t.enabled, default = t.default, no_button = true }
  function r.value()
    local v = t.get()
    if t.format then return type(t.format) == 'function' and t.format(v) or t.format:format(v) end
    return tostring(v) .. (t.unit or '')
  end
  function r.step(dir)
    local v = t.get()
    local n = v + dir * (t.step or 1)
    n = floor(n * 1e6 + 0.5) / 1e6
    if t.min and n < t.min then n = t.min end
    if t.max and n > t.max then n = t.max end
    if n == v then return false end
    t.set(n)
    return true
  end
  if t.default ~= nil then r.alt = t.alt or function() t.set(t.default) end else r.alt = t.alt end
  return r
end
function N.button(t) return { label = t.label, activate = t.activate, help = t.help, enabled = t.enabled, center = t.center, value = t.value } end

local function host_pages(h)                              -- by .order (50 = as they were made)
  local t = {}
  for i, p in ipairs(pages) do if p.hosts[h] and not p.hidden then t[#t + 1] = p; p.nth = i end end
  table.sort(t, function(a, b)
    local x, y = a.order or 50, b.order or 50
    if x ~= y then return x < y end
    return a.nth < b.nth
  end)
  return t
end
-- our own texts say "Button 3"; the player reads the name of the key or pad button he has there
local function named(s)
  local T = assets.game and assets.game.text
  return T and T.named and s and T.named(s) or s
end
local function enabled(r) return not r.enabled or r.enabled() end
local function call(what, f, ...)
  if not f then return true end
  local ok, v = pcall(f, ...)
  if not ok then log('[ui] ' .. what .. ' error: ' .. tostring(v)) end
  return ok, v
end
local function current() return st.host and host_pages(st.host)[st.page] or nil end
local shown
local switch, row_act, clamp
-- page.select = a row (from 0): the cursor goes there once, on opening or after the row that set it
local function selected(p)
  if p and p.select then st.row, st.header, p.select = p.select, false, nil; clamp(st.host, p) end
end
local function show(p)
  if shown and shown ~= p then call('on_close', shown.on_close, shown) end
  if p and shown ~= p then call('on_open', p.on_open, p); shown = p; selected(p) end
  shown = p
end

-- ── input ──
local PRESSED, REPEAT = 0x9e6d7fc, 0x9e6d7fe
local HX, HY, HT = 0x9e6f6f0, 0x9e6f6f4, 0x9e7bf08      -- the pause menu's hand: place, ticks left
local function vis_of(h, p) return max(1, min(p.visible or L[h].vis, L[h].vis)) end
local function left_of(h, p) return h == 'title' and L.title.cx - (p.width or L.title.w) / 2 + 48 or 56 end   -- the labels' x
local HEAD_Y = 229                                        -- the title's header line
local PAGES_Y = 8                                         -- the pause menu's page counter
local function head_text(h)
  return st.page == 0 and 'Options' or (current() or {}).title or ''
end
local hand_at
local function hand(now)
  local h, l, p = st.host, L[st.host], current()
  local x, y
  if st.header then
    if h == 'title' then x, y = 320 - N.measure(head_text(h)) / 2 - 78, HEAD_Y + 14 else x, y = 28, 5 end
  elseif not p then
    if h == 'title' then x, y = 148, 292 + 32 * i32(0x9e9f210) else x, y = 48, 96 + 40 * i32(0x9e8873c) end
  else
    x, y = left_of(h, p) + l.hdx, l.y0 + l.pitch * (st.row - st.top) + l.hdy
  end
  local k = x * 1000 + y
  if k == hand_at and not now then return end
  hand_at = k
  if h ~= 'title' then
    if now then mem.write_f32(HX, x); mem.write_f32(HY, y); mem.write_f32(HT, 0) else HAND_P(x, y) end
  else HAND_T(x, y) end
end
-- a host seen again after a gap = just opened: the game's own page (the hub: its first)
local last = {}
local function touch(h)
  local f = frame()
  if st.host ~= h or f - (last[h] or -100) > 3 then
    show(nil)
    st.host, st.page, st.row, st.top, st.header, hand_at = h, 0, 0, 0, false, nil
    if h == 'hub' then
      st.page = 1
      local p = current()
      show(p)
      if not p or #p.rows == 0 then st.header = true end
      hand(true)
    end
  end
  last[h] = f
end
-- the mouse (mod.input.mouse, latched per tick): the row under a moving pointer is chosen; left button = the row's action or
-- its next value, right button = the value before (outside the rows: back); the wheel moves the list; the header's arrows turn
-- the page.  A pointer at rest does nothing.
local user32 = ffi.load('user32')
pcall(ffi.cdef, 'int __stdcall GetClientRect(void *, long *);')
local rect = ffi.new('long[4]')
local mbtn = 0
local function mouse_at()
  local m = assets.input and assets.input.mouse()
  if not m then return nil end
  local down = band(m.buttons, bit.bnot(mbtn))
  mbtn = m.buttons
  if m.dx == 0 and m.dy == 0 and down == 0 and m.wheel == 0 then return nil end
  if user32.GetClientRect(ffi.cast(PVOID, i32(0x9e6f65c)), rect) == 0 or rect[3] <= 0 then return nil end
  local k = 480 / rect[3]
  return (m.x - rect[2] / 2) * k + 320, m.y * k, down, m.wheel, m.dx ~= 0 or m.dy ~= 0
end
local function mouse_input(h)
  local x, y, down, wheel, moved = mouse_at()
  if not x then return nil end
  local l, p = L[h], current()
  local left, right = band(down, 1) ~= 0, band(down, 2) ~= 0
  -- the header
  local n = #host_pages(h) + (h == 'hub' and 0 or 1)
  if n > 1 and left then
    local mid, on
    if h == 'title' then mid = 320; on = y >= HEAD_Y - 2 and y < HEAD_Y + 24 and abs(x - 320) < N.measure(head_text(h)) / 2 + 44
    else mid = 306; on = y < 36 and x >= 256 and x < 356 end
    if on then switch(x < mid and -1 or 1); return 'done' end
  end
  if not p then return right and 'back' or nil end
  local iw = p.width or l.w
  local cx = h == 'title' and l.cx or 25 + iw / 2
  local k = floor((y - l.y0 + (l.pitch - 26) / 2) / l.pitch)
  local over = abs(x - cx) < iw / 2 + 16 and k >= 0 and k < min(vis_of(h, p), #p.rows - st.top)
  if wheel ~= 0 and #p.rows > 0 then
    local top = st.top
    st.top = max(0, min(st.top - wheel, #p.rows - vis_of(h, p)))
    if st.top == top then return 'done' end
    st.header = false
    st.row = max(st.top, min(st.row, st.top + vis_of(h, p) - 1))
    if over then st.row = st.top + k end
    SE(MOVE)
    return 'done'
  end
  if over and (moved or left or right) and (st.row ~= st.top + k or st.header) then st.header = false; st.row = st.top + k; SE(MOVE) end
  if not over then return right and 'back' or nil end
  if left or right then
    local r = p.rows[st.row + 1]
    local xl = left_of(h, p)
    local on_value = r.step and x >= xl + (cx + iw / 2 - 8 - xl) * 0.56 - 8     -- a click on the value steps it
    if left and not on_value and (r.activate or not r.step) then row_act(p, r) else row_act(p, r, left and 1 or -1) end
    return 'done'
  end
  return nil
end
function clamp(h, p)
  local n, vis = #p.rows, vis_of(h, p)
  if st.row >= n then st.row = max(0, n - 1) end
  if st.row < st.top then st.top = st.row end
  if st.row > st.top + vis - 1 then st.top = st.row - vis + 1 end
  st.top = max(0, min(st.top, n - vis))
end
local function change(p, what, f, ...)
  local ok, ch = call(what, f, ...)
  if ok and ch ~= false then call('on_change', p.on_change, p, p.rows[st.row + 1]); selected(p) return true end
  return false
end
function switch(dir, keep_row)
  local n = #host_pages(st.host)
  if st.host == 'hub' then
    if n < 2 then return end
    st.page = (st.page - 1 + dir) % n + 1
  else st.page = (st.page + dir) % (n + 1) end
  st.row, st.top, st.header = 0, 0, not keep_row
  local p = current()
  show(p)
  if p and #p.rows == 0 then st.header = true end
  SE(MOVE)
end
function row_act(p, r, dir)                          -- Left / Right (dir) or confirm (nil)
  if not enabled(r) then if not dir then SE(NO) end return end
  if dir then
    if r.step and change(p, 'step', r.step, dir) then SE(MOVE) end
  elseif r.activate then if change(p, 'activate', r.activate) then SE(OK) else SE(NO) end
  elseif r.step and not r.no_button then if change(p, 'step', r.step, 1) then SE(MOVE) end end
end
-- one tick on host h, before the game's own page tick.  → the two words that tick should see (nil = as they are)
local function input(h)
  local list = host_pages(h)
  if #list == 0 then return nil end
  local pr, rp = mem.read_u16(PRESSED) or 0, mem.read_u16(REPEAT) or 0
  -- moves use the game's autorepeat; going onto / off the header and turning pages want a fresh press, so a held
  -- direction stops there
  local U, D, Lf, R = band(rp, 4) ~= 0, band(rp, 8) ~= 0, band(rp, 2) ~= 0, band(rp, 1) ~= 0
  local nU, nD, nL, nR = band(pr, 4) ~= 0, band(pr, 8) ~= 0, band(pr, 2) ~= 0, band(pr, 1) ~= 0
  local A, B, C = band(pr, 0x10) ~= 0, band(pr, 0x20) ~= 0, band(pr, 0x40) ~= 0
  local wrap = L[h].wrap
  local mpr = mouse_input(h)
  if mpr == 'done' then hand(); return 0, 0 elseif mpr == 'back' then B = true end
  if B then return 0x20, 0 end
  if band(pr, 0x600) ~= 0 then switch(band(pr, 0x200) ~= 0 and -1 or 1, not st.header); hand(); return 0, 0 end   -- the camera's two: the next page, from any row
  local p = current()
  if st.header then
    if nL then switch(-1) elseif nR or A then switch(1)
    elseif nD or (nU and wrap) then
      p = current()
      if not p then
        st.header = false
        mem.write_i32(h == 'title' and 0x9e9f210 or 0x9e8873c, nD and 0 or 4)
        SE(MOVE)
      elseif #p.rows > 0 then
        st.header = false; st.row = nD and 0 or #p.rows - 1
        SE(MOVE); clamp(h, p)
      end
    end
    hand()
    return 0, 0
  end
  if not p then                                             -- the game's own page: Up from its first row is ours
    if U and i32(h == 'title' and 0x9e9f210 or 0x9e8873c) == 0 then
      if nU then st.header = true; hand_at = nil; hand(); SE(MOVE) end
      return band(pr, 0xfffb), band(rp, 0xfffb)
    end
    return nil
  end
  local n = #p.rows
  local r = p.rows[st.row + 1]
  if U then
    if st.row > 0 then st.row = st.row - 1; SE(MOVE)
    elseif nU then
      if h == 'hub' and #list < 2 then if n > 1 then st.row = n - 1; SE(MOVE) end
      else st.header = true; SE(MOVE) end
    end
  elseif D and n > 1 then
    if st.row < n - 1 then st.row = st.row + 1; SE(MOVE) elseif nD and (wrap or (h == 'hub' and #list < 2)) then st.row = 0; SE(MOVE) end
  elseif not r then
  elseif Lf or R then row_act(p, r, R and 1 or -1)
  elseif A then row_act(p, r)
  elseif C and enabled(r) and r.alt then if change(p, 'alt', r.alt) then SE(MOVE) end
  end
  clamp(h, p)
  hand()
  return 0, 0
end

-- ── drawing a page ──
local function value_of(r)
  if not r.value then return nil end
  local ok, v = pcall(r.value)
  return ok and (v ~= nil and tostring(v) or nil) or not ok and '?' or nil
end
local function help_of(p)
  local r = not st.header and p and p.rows[st.row + 1]
  local h = r and r.help
  if type(h) == 'function' then local ok, v = pcall(h); h = ok and v or nil end
  if type(h) == 'table' then local t = {} for i, s in ipairs(h) do t[i] = named(s) end return t end
  return named(h)
end
local ARROW_L, ARROW_R, ARROW_U, ARROW_D = '\129\169', '\129\168', '\129\170', '\129\171'
local function render_page(h, dx)
  local l, p = L[h], current()
  if not p then return end
  STATES()
  local iw = p.width or l.w
  local cx = h == 'title' and l.cx + dx or 25 + iw / 2 + dx
  N.frame(cx, l.cy, iw, l.h)
  local xl = left_of(h, p) + dx
  local xr = cx + iw / 2 - 8                                 -- the right end of the values
  local xv = floor(xl + (xr - xl) * 0.56)                    -- where they start, as on the game's page: in a column
  local n, vis = #p.rows, vis_of(h, p)
  for k = 0, min(vis, n - st.top) - 1 do
    local i = st.top + k
    local r = p.rows[i + 1]
    local y = l.y0 + l.pitch * k
    local on = enabled(r)
    local col = not on and l.dim or (i == st.row and not st.header and l.sel or l.norm)
    local v = value_of(r)
    if r.center then N.text(cx, y, r.label, col, 1, 'c')
    else
      fitted(xl, y, r.label, (v and xv or xr) - xl - 16, col, 1)
      if v then
        local vx = xv
        local sw = r.swatch and select(2, pcall(r.swatch))
        if type(sw) == 'number' then N.swatch(xv + 2, y + 6, 14, 14, sw); vx = vx + 26 end
        fitted(vx, y, v, xr - vx, col, 1)
      end
    end
  end
  if st.top > 0 then N.text(xr + 10, l.y0, ARROW_U, l.norm, 0.8, 'c') end
  if st.top + vis < n then N.text(xr + 10, l.y0 + l.pitch * (vis - 1) + 4, ARROW_D, l.norm, 0.8, 'c') end
  local help = help_of(p)
  if h == 'title' then
    if type(help) == 'table' then help = table.concat(help, ' ') end
    if help and help ~= '' then
      local y, w = l.y0 + l.pitch * l.vis, N.measure(help, 0.75)
      if w * 0.85 <= iw + 10 then
        local k = min(0.75, 0.75 * (iw + 10) / w)
        N.text(cx, y + 6 + (0.75 - k) * 11, help, 0xffc0d0ff, k, 'c')
      else                                                    -- two small lines
        for i, s in ipairs(N.wrap(help, iw + 10, 0.62, 2)) do
          N.text(cx, y - 2 + (i - 1) * 15, s, 0xffc0d0ff, min(0.62, 0.62 * (iw + 20) / N.measure(s, 0.62)), 'c')
        end
      end
    end
  else                                                        -- the pause menu's help window
    if type(help) == 'string' then help = N.wrap(help, 536, 1, 2) end
    for i, s in ipairs(help or {}) do if i <= 2 then fitted(48, 372 + (i - 1) * 40, s, 540, 0xffffffff, 1) end end
  end
  if p.draw then call('page draw', p.draw, dx, 0, st.row) end
end
local function render_head_title(dx)
  local on = st.header
  local s = head_text('title')
  local col = on and L.title.sel or L.title.norm
  N.text(320 + dx, HEAD_Y, s, col, 1, 'c')
  local w = N.measure(s) / 2 + 14
  N.text(320 + dx - w, HEAD_Y, ARROW_L, col, 0.9, 'r')
  N.text(320 + dx + w, HEAD_Y, ARROW_R, col, 0.9)
end
local function render_head_pause(h, dx)
  local list = host_pages(h)
  local n, i = #list, st.page
  if h == 'pause' then n = n + 1; i = i + 1 end
  if n < 2 then return end
  local col = st.header and 0xffffff37 or 0xffffffff
  N.text(266 + dx, PAGES_Y, ('%s %d/%d %s'):format(ARROW_L, i, n, ARROW_R), col, 0.85)
  if st.header then N.text(48, 372, 'Left / Right: turn the page.', 0xffffffff)
  elseif h == 'pause' and st.page == 0 and i32(0x9e8873c) == 0 then
    fitted(48, 412, named('Up, or Button 6 / Button 7: more pages, from your mods.'), 540, 0xffffffff, 1)
  end
end
local function pause_hand(dx)                                  -- as pausepages.c hand()
  local x, y = mem.read_f32(HX), mem.read_f32(HY)
  N.quad(EQUIP, x + dx - 30 - abs(sin(i32(0x9e88774) * 0.1)) * 8, y - 8, 40, 40, 352, 192, 392, 232)
end
local function guard(name, f, ...)
  local ok, err = pcall(f, ...)
  if not ok then log('[ui] ' .. name .. ' error: ' .. tostring(err)) end
  return ok
end

-- ── the pause menu's own entry ──
local P_ENT, P_CNT, P_SEL, P_PICK, P_TICKS, P_OPEN = 0x9e88740, 0x9e6f6f8, 0x9e88778, 0x9e88770, 0x9e88774, 0x9e8877c
N.pause_label = nil       -- the entry's label; default: the page's title when there is one page, else "Mods"
local function hub_label()
  local list = host_pages('hub')
  return N.pause_label or (#list == 1 and list[1].title) or 'Mods'
end
local function hub_index()                                      -- the second row of type 3
  local seen = false
  for i = 0, min(i32(P_CNT), 9) - 1 do
    if i32(P_ENT + 4 * i) == 3 then if seen then return i end seen = true end
  end
end
local function hub_add()                                        -- after the game's list is made
  local n = i32(P_CNT)
  if #host_pages('hub') == 0 or n < 1 or n > 8 or hub_index() then return end
  for i = 0, n - 1 do
    if i32(P_ENT + 4 * i) == 3 then
      for k = n - 1, i + 1, -1 do mem.write_i32(P_ENT + 4 * (k + 1), i32(P_ENT + 4 * k)) end
      mem.write_i32(P_ENT + 4 * (i + 1), 3)
      mem.write_i32(P_CNT, n + 1)
      return
    end
  end
end
local function pause_host() local i = hub_index(); return i and i == i32(P_SEL) and 'hub' or 'pause' end
-- the plates (pausedraw.c entries()): where row i is, how bright
local function entry_at(i)
  local sel, picked, slide = i32(P_SEL), i32(P_PICK), min(i32(P_OPEN) * 64, 640)
  local gap = 40
  if picked <= 0 then gap = (640 - slide) * 0.0625 else gap = picked <= 10 and 40 - picked * 4 or 0 end
  if i32(P_ENT + 4 * sel) == 4 then gap = 40 end
  local x = max(0, 256 - 32 * (i32(P_TICKS) - i))
  local ty = i32(P_ENT + 4 * sel)
  if i == sel and (ty == 7 or ty == 3 or ty == 6) then x = x - slide * 0.6 + 420 else x = x + slide + 420 end
  local glow = i == sel and picked < 15 and floor(max(0, sin(picked * 0.20943952)) * 127) or 0
  return x, i * gap, lshift(max(0, min(255, 16 * i32(P_TICKS))), 24), glow
end
-- a plate that stands with the game's own rows: at the right edge of a wide screen, on its way to head a page in the middle
local function home_plate(x, ...)
  anchor_side = 'H'
  assets.anchor('H', x + 112)
  local ok, err = pcall(N.plate, x, ...)
  anchor_side = nil
  assets.anchor(nil)
  if not ok then error(err, 0) end
end
local ent = { k = 0, idx = nil, over = nil, squeeze = 1 }
local function entry_pre(c)                                     -- one plate about to join the batch
  local n, sel = i32(P_CNT), i32(P_SEL)
  if ent.k == 0 then
    ent.idx = hub_index()
    ent.squeeze = n > 8 and 8 / n or 1                          -- nine rows (Practice Mode) in the room of eight
    ent.over = nil
    local on_page = i32(P_OPEN) > 0 and st.page > 0 and current()
    if ent.idx == sel then ent.over = on_page and on_page.title or hub_label()
    elseif on_page and st.host == 'pause' then ent.over = on_page.title end
    if ent.idx and ent.idx ~= sel then
      local x, y, a = entry_at(ent.idx)
      home_plate(x, y * ent.squeeze, hub_label(), false, bor(a, 0xffffff))
      settex(i32(PLATES)); colorop(7)
    end
  end
  local k = ent.k
  ent.k = k + 1
  local i = n - 1 - k                                           -- n-1 .. 0 without the chosen one, which is last
  if k == n - 1 then i = sel elseif i <= sel then i = i - 1 end
  local esp = ffi.cast(PU, c.esp)
  if ent.squeeze ~= 1 then local to = ffi.cast(PF, esp[0]); to[1] = to[1] * ent.squeeze end
  if i == ent.idx or (i == sel and ent.over) then esp[3] = 0; ffi.cast(PF, esp[0])[1] = -200 end
end
local function entries_post()
  if ent.k > 0 and ent.over then
    local x, y, a, glow = entry_at(i32(P_SEL))
    home_plate(x, y * ent.squeeze, ent.over, true, bor(a, 0xffffff), glow)
  end
  ent.k = 0
end

-- ── the game's drawing calls a mod can add to: on_draw(fn, where) ──
-- One call per drawn game frame, after that part of the picture, 2D states set.  "top" = over everything of any scene.
local SITES = { field = 0x4079f0, shop = 0x47a6d0, exchange = 0x430af0, church = 0x430e30, world_map = 0x4788e0, pause = 0x46ba50,
                title = 0x47d3e0, event = 0x45abf0, crawl = 0x467be0, staff_roll = 0x41b280, top = 0x458cb0 }
SITES.map, SITES.hud = SITES.world_map, SITES.field
local hud = {}
function N.on_draw(fn, where)
  where = where or 'field'
  local target = SITES[where]
  if not target then
    local t = {}
    for k in pairs(SITES) do t[#t + 1] = k end
    table.sort(t)
    error('on_draw: where = ' .. table.concat(t, ' | '), 2)
  end
  local list = hud[target]
  if list then list[#list + 1] = fn return fn end
  list = { fn }
  hud[target] = list
  local n = 0
  for _, s in ipairs(hook.calls_to(target)) do
    if s >= 0x45a180 and s < 0x45a840 then                       -- frame_draw's own calls: once a frame
      n = n + 1
      hook.callsite(s, { post = function()
        -- a loader thread uses the device and the game's C runtime, neither locked: no letter may be made meanwhile
        if #list == 0 or i32(0x9dc0fdc) ~= 0 or i32(0x9dc0fe8) ~= 0 then return end
        STATES()
        local i = 1
        while list[i] do
          local ok, err = pcall(list[i])
          if ok then i = i + 1 else log('[ui] on_draw error (handler removed): ' .. tostring(err)); table.remove(list, i) end
        end
        STATES()
      end })
    end
  end
  log(('[ui] on_draw: %s, %d site(s)'):format(where, n))
  return fn
end
function N.off_draw(fn)
  for _, list in pairs(hud) do for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end end
end
-- anchored(side, fn, ...): everything fn draws belongs to the "L" / "R" edge of a wide screen, as the HUD's pieces do
-- (coordinates stay 640 × 480: x 630 is 10 from the right edge at any shape); "C" = the middle.
function N.anchored(side, fn, ...) with_anchor(side, fn, ...) end

-- ── toasts ──
-- toast(text | parts [, { ticks = 210, x = 320, y = 92, id, style, gap = 14, anchor }]): a line that fades by itself, over any
-- scene.  Text in the game's glyphs in a small window; with `style` (or parts = { { text, style }, … }) painted labels
-- instead.  The newest stands at y, older ones move down; a toast with the `id` of a live one takes its place.
local toasts, toast_installed = {}, false
local function toast_draw()
  local now = frame()
  local ys = {}                                              -- each place has its own stack
  for i = #toasts, 1, -1 do
    local t = toasts[i]
    t.age = t.age + max(0, min(3, now - (t.seen or now)))      -- stands still while a loader runs
    t.seen = now
    local age = t.age
    if age > t.ticks then table.remove(toasts, i)
    else
      local place = t.x * 1000 + t.y
      local y = ys[place] or t.y
      local a = max(0, min(1, (age + 1) / 8, (t.ticks - age) / 20))
      local al = lshift(floor(a * 255 + 0.5), 24)
      local dy = (1 - min(1, (age + 1) / 8)) * -12
      with_anchor(t.anchor or 'C', function()
        if t.parts then
          local ls, w, hh = {}, 0, 0
          for _, p in ipairs(t.parts) do local l = N.label(p.text, p.style); if l then ls[#ls + 1] = l; w = w + l.w; hh = max(hh, l.h) end end
          w = w + t.gap * max(0, #ls - 1)
          local x = t.x - w / 2
          for _, l in ipairs(ls) do N.draw_label(l, x + l.w / 2, y + dy + hh / 2, bor(al, 0xffffff)); x = x + l.w + t.gap end
          y = y + hh
        else
          local lines = N.wrap(t.text, 520, 0.9, 3)
          local w = 0
          for _, s in ipairs(lines) do w = max(w, N.measure(s, 0.9)) end
          local h = #lines * 24 + 18
          N.fill(t.x - w / 2 - 15, y + dy + 5, w + 30, max(h, 42) - 10, bor(lshift(floor(a * 150), 24), 0x101838))
          N.panel(t.x - w / 2 - 22, y + dy, w + 44, max(h, 42), bor(al, 0xffffff))
          for k, s in ipairs(lines) do N.text(t.x, y + dy + 9 + (k - 1) * 24, s, bor(al, 0xffffff), 0.9, 'c') end
          y = y + max(h, 42) + 2
        end
      end)
      ys[place] = y
    end
  end
end
function N.toast(text, o)
  o = o or {}
  local t = { ticks = o.ticks or 210, x = o.x or 320, y = o.y or 92, gap = o.gap or 14, id = o.id, anchor = o.anchor, age = 0 }
  if type(text) == 'table' then
    t.parts = {}
    local plain = {}
    for _, p in ipairs(text) do
      if type(p) == 'table' then t.parts[#t.parts + 1] = { text = tostring(p.text or p[1]), style = p.style or p[2] or o.style or N.STYLE.toast }
      else t.parts[#t.parts + 1] = { text = tostring(p), style = o.style or N.STYLE.toast } end
      plain[#plain + 1] = t.parts[#t.parts].text
    end
    t.text = table.concat(plain, ' ')
  else
    t.text = tostring(text)
    if o.style then t.parts = { { text = t.text, style = o.style } } end
  end
  if t.id ~= nil then for i = #toasts, 1, -1 do if toasts[i].id == t.id then table.remove(toasts, i) end end end
  toasts[#toasts + 1] = t
  if not toast_installed then toast_installed = true; N.on_draw(toast_draw, 'top') end
  return t
end
function N.toasts() return toasts end

-- ── hooks ──
local empty = ffi.new('char[4]')
local saved = {}
local function wrap_tick(site, host, open)
  hook.callsite(site, {
    pre = function()
      saved[site] = nil
      local h = host()
      if #host_pages(h) == 0 or not open() then return end
      touch(h)
      local ok, pr, rp = pcall(input, h)
      if not ok then log('[ui] input error: ' .. tostring(pr)); return end
      if pr then
        saved[site] = { mem.read_u16(PRESSED), mem.read_u16(REPEAT) }
        mem.write_u16(PRESSED, pr); mem.write_u16(REPEAT, rp)
      end
    end,
    post = function()
      local s = saved[site]
      if s then mem.write_u16(PRESSED, s[1]); mem.write_u16(REPEAT, s[2]); saved[site] = nil end
    end })
end
local function title_open() return i32(0x9e9f204) end
local function title_page() local p = i32(0x9e9f208); return p == 2 or p == 3 end     -- 2 = Options (or a list) going back out
local function title_mine() return st.host == 'title' and #host_pages('title') > 0 and title_page() and title_open() > 0 end

local installed = false
function N.install()
  if installed then return end
  installed = true
  -- title
  wrap_tick(0x459517, function() return 'title' end, function()
    return i32(0x9b27284) == 0 and i32(0x9e9f208) == 3 and title_open() >= 9 and i32(0x9e9f220) == 0 and i32(0x9e9f200) == 0 end)
  local opts_drawn = false
  hook.callsite(0x47d63c, { pre = function(c)                    -- its frame: Options coming in = ours to reset
    if #host_pages('title') == 0 then return end
    local pg = i32(0x9e9f208)
    if pg == 3 then opts_drawn = true elseif pg ~= 2 then opts_drawn = false end
    if opts_drawn then touch('title') end
    if opts_drawn and st.page > 0 then ffi.cast(PF, c.esp)[1] = -2000 end
  end })
  for _, s in ipairs{ 0x47d766, 0x47d7d5, 0x47d81c, 0x47d863, 0x47d8b1, 0x47d8fc } do   -- its texts
    hook.callsite(s, { pre = function(c)
      if not opts_drawn or st.host ~= 'title' then return end
      local a = ffi.cast(PU, c.esp)
      if st.page > 0 then a[2] = tonumber(ffi.cast('unsigned', empty))
      elseif st.header then a[3] = argb_of(bor(a[3], a[3] >= 0xfffe0000 and 0xfe or 0x7f)) end           -- the chosen row unlit
    end })
  end
  hook.callsite(0x47de77, { pre = function()                     -- before the hand
    if opts_drawn and title_mine() then
      local dx = (10 - title_open()) * 48
      guard('title page', with_anchor, 'C', function()
        if i32(0x9e9f208) == 2 then show(nil) end                -- closing
        if st.page > 0 then render_page('title', dx) end
        render_head_title(dx)
      end)
    end
    -- the loader's line, bottom left, while the main menu stands alone (nil: cml_loader.cfg watermark = 0)
    local w1, w2 = assets.watermark()
    if w1 and title_open() < 5 then
      local a = lshift(0xb0 - 0x22 * title_open(), 24)
      guard('watermark', with_anchor, 'L', function()
        N.text(8, 440, w1, bor(a, 0xffffff), 0.5)
        N.text(8, 452, w2, bor(a, 0xffffff), 0.5)
      end)
    end
  end })
  -- pause: Options and our entry
  wrap_tick(0x468aa9, pause_host, function() return i32(0x9e88780) ~= 0 end)
  hook.callsite(0x46bc05, { pre = function(c)
    local h = pause_host()
    if #host_pages(h) == 0 then return end
    touch(h)
    local dx = min(0, i32(P_OPEN) * 64 - 640)
    if i32(0x9e88780) == 0 then show(nil) end                    -- closing
    if st.page > 0 then
      c.skip = guard('pause page', with_anchor, 'C', function()
        render_page(h, dx)
        render_head_pause(h, dx)
        pause_hand(dx)
      end)
    else guard('pause header', with_anchor, 'C', render_head_pause, h, dx) end
  end })
  hook.callsite(0x46c213, { pre = function(c)                    -- its help line
    if #host_pages(pause_host()) > 0 and (st.page > 0 or st.header) then ffi.cast(PU, c.esp)[2] = tonumber(ffi.cast('unsigned', empty)) end
  end })
  hook.callsite(0x46c4e0, { pre = function(c)                    -- the rows' help, our entry chosen
    if pause_host() == 'hub' then
      local list = host_pages('hub')
      empty[0] = 0
      local names = {}
      for i, p in ipairs(list) do names[i] = p.title end
      ffi.copy(buf, clean(N.pause_help or (#list == 1 and list[1].help) or 'From your mods: ' .. table.concat(names, ', ') .. '.'))
      ffi.cast(PU, c.esp)[2] = tonumber(ffi.cast('unsigned', buf))
    end
  end })
  hook.callsite(0x4593a9, { post = function() guard('hub add', hub_add) end })
  hook.callsite(0x46c104, { pre = function(c) guard('entry', entry_pre, c) end })
  hook.callsite(0x46c143, { post = function() guard('entries', entries_post) end })
  log('[ui] native pages: title Options, pause Options, pause entry')
end
N.install()

function N.state() return { host = st.host, page = st.page, row = st.row, top = st.top, header = st.header, pages = #pages,
                            title = (current() or {}).title } end
function N.pages() local t = {} for i, p in ipairs(pages) do t[i] = p.title end return t end
N.named = named

return N
