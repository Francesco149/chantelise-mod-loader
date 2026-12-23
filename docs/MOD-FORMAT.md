# Mod format and API

The `mod.toml` fields, the Lua `mod.*` table and the native ABI are the Recettear loader's (`../recettear-mod-loader/docs/MOD-FORMAT.md`, API 1.26) where not listed here.
`[loader] api`: this loader is **1.27** (1.27: `mod.game.text.bound claim pad named`, `page.order`, `page.help`, `ui.fills`); a mod that asks for more is not loaded and the log says so.
This file lists what exists for Chantelise; a row lands with its test. ✅ = works and tested here.

## mod.game.scene ✅
`id()`, `name()` (title field staff_roll shop world_map pause crawl church), `loading()` (a loader thread runs: no file or texture calls).

## Everything else at a glance
Inherited unchanged unless a row below says so: `mod.on_tick on_frame on_present on_render log dir data_dir api_version loader_version edition packaging mem sym hook proc fs image setup`.

| name | what |
|---|---|
| `mod.screen` | `info()` {out_w, out_h, scale, aspect, wide, display, vsync, backend}, `shot(path [, 'output' \| 'game'])`, `presents()`, `resets()`, `applied()` (live changes without a Reset), `reload_hud()`, `lose_device()` (test) |
| `mod.gfx` | `apply{display, width, height, scale, aspect, fullbg, hud, vsync, refresh}` live, `wanted()` {…, pending}, `monitor()`, `modes()`; `interp()`, `interp_set{fps, census, even}`, `interp_trace(n)`, `interp_replay(alpha, path)` (tests; "Even motion" below) |
| `mod.input` | also `key(vk) pressed(vk) mouse_pending() capture(on) mask() pad() consume(bits) inject(bits) block(vk, on)`, the bit tables `PAD` (the game's) and `XPAD` (the pad's) |
| `mod.lockstep` | tests only: `active() frame() hash() dump(path) draw(on)` (`core/lockstep.h`) |

## Even motion below 60 Hz: mod.gfx.interp ✅ (`tests/lua/even.lua`, `tests/even.py`)
How it works: `GRAPHICS.md` "Below 60 Hz". For tests and measurements; `even=` in `cml_loader.cfg` is the player's switch.

| field of `interp()` | what |
|---|---|
| `even` | the setting (`even=`, `interp_set`) |
| `even_on` | in effect now: `pace.c` has a cap and nothing above 60 Hz interpolates. Each tick's draws are recorded, not drawn; the picture shown is the one of its own moment |
| `lag` | ms: moment shown = the refresh minus `lag`; settles just over the longest age of a newest tick at its refresh |
| `shown` | pictures made for a refresh since the start, a count |
| `shown_exact` | of those, the newest tick's as drawn, no blend (after-image, pause, cross-fade, a cut, no pair to blend) |
| `golive` | frames whose kept-back draws were drawn after all: the game needed what is in the target or drew elsewhere |

`interp_set{ even = bool }`: from the next Present, until the game ends (nothing is saved). `interp_trace(n)` `st`: the moment each picture shows.

## ffi: a type string is parsed once ✅ (`tests/lua/ffi_types.lua`)
Plain LuaJIT parses `ffi.cast("void (*)(float)", p)` anew at every call, a function or struct type taking new ids out of 65536: a few thousand frames later every
mod's casts fail with "table overflow" (the guide's and qol's marks did, after under a minute of enemy arrows). The loader keeps one type per string for
`ffi.cast new sizeof alignof offsetof istype typeof`. Not kept: `$` types, `ffi.typeof` of a struct / union (each call its own type, for `ffi.metatype`): at file scope.

## Pads and mod.input ✅ (`tests/pads.sh`)
The loader hands retail every DirectInput pad in the Xbox layout (`core/pads.c`; `padfix = 0` in `cml_loader.cfg` = as retail reads it). Retail takes Rx and Rz past ±900 for
the camera buttons, whatever is bound; on a DualShock those are a trigger resting at −1000 and the stick's vertical: the endless spin. Which pair of axes is the triggers is
seen from their rest (both at the lower end at once), before that guessed (XInput → Rx / Ry is the stick; Z with Rz → Z / Rz). Button numbers are the device's own. Pads
plugged in or out while the game runs are followed (not in lockstep).

| call | what |
|---|---|
| `mod.input.gamepad()` | as Recettear's; without an XInput pad the DirectInput pad used last, same fields, `api` = `"xinput"` / `"dinput"` |
| `mod.input.pads()` | `{[slot] = "name (vid:pid), axes …, right stick on …"}` |
| `mod.input.right_stick(on)` | false: retail does not see the right stick (a mod reads it); keys and bindings stay |
| `mod.input.map(vk, bits \| 0)` | a key or mouse button (1 L, 2 R, 4 M) counts as these `PAD` bits, in the poll itself |
| `mod.input.focused()` | the game's window is in front |
| `mod.input.mouse()` | as Recettear's; motion is left out for 6 ticks around a change of the screen mode, the window's size or the focus and after a stop of 0.25 s: the pointer jumps there with no hand on it (`tests/lua/mouse_jump.lua`) |

## mod.game.camera ✅ (`tests/lua/camera.lua`)
Two halves. **The heading is the game's**: walking is relative to it, so turning it changes play exactly as the game's camera buttons do. **The drawn view is the picture's
only**: tilt, distance, field of view go in after `camera_tick()` and retail's view is put back when the frame is drawn, so the logic (who can be aimed at, how deep an actor
is, which script looks where) never sees them; `rand()` is untouched. Angles in radians, + = to the right (button `0x400`).

| call | what |
|---|---|
| `state()` | who has the camera: `"free"` (the player), `"hold"` (the stop of a heavy blow), `"scripted"`, `"fishing"`, `"down"`, `"event"`, `"menu"`, `"pause"`, `"loading"`, `"scene"` (not the field) |
| `heading()`, `heading_target()` | `0x9e6dd7c`, and what it eases to (0.063 a tick), `0x9c48ee8` |
| `turn(d)` | turn by d now, no easing, no lag; only while `"free"` (→ false else). With a target and `lock_follow{}`: looks beside it |
| `set_heading(r[, snap])` | the heading to ease to; `snap` = be there |
| `lock()`, `lock_target()`, `set_lock(i \| nil)` | the actor aimed at: number; `{index, kind, x, y, z}` |
| `lock_follow{rate, offset} \| nil` | how fast the camera turns to the target (retail 0.063), radians beside it |
| `override(fn[, {late = fn}])` → `off()` | `fn(p)` per drawn frame after retail's camera: edit `p.eye`, `p.look` `{x, y, z}`; `p.state`, `p.heading`, `p.cut` (it jumped: do not ease); return true to draw from it. Several: in the order they were registered. `late(p)`: per display refresh above 60 Hz, the pose between the last two frames at `p.alpha` |
| `shown()`, `eye()`, `look()` | `{eye, look}` last drawn; retail's own |
| `set_fov(deg \| nil)`, `fov()` | vertical, 20..100, stock 45: world, sprites, skinned models (their shader constant), `project()` while drawing |
| `distance()`, `height()`, `look_height()`, `scripted()` | retail's 12, 3, 0.6 with a boss map's offsets; the flag `0x9b272e4` |
| `ray(x, y, z, dx, dy, dz)` | nearest front face of the collision mesh → fraction, normal's y, material kind (7 = invisible); nil = free. Looks at every triangle: 28 µs for 1300 on a busy PC; a few a frame |
| `ground(x, y, z)` | the floor under a point → y, normal's y; nil |
| `project(x, y, z)` | → x, y on 640 × 480, in front? |
| `wrap(a)` | an angle into −π..π |

## mod.game.heroine ✅ (read only)
`pos()`, `velocity()` → x, y, z; `facing()` (0 = +z; away from the camera = −heading); `ground()`, `on_ground()`, `in_water()`; `state()` → name, ticks in it, number (`free down blow1
.. charge_darkness`, heroine.md "What she does"); `dodging()`, `health()`, `safe()` (ticks nothing can hit her), `equipment()` → [0..15].

## mod.ui.native ✅
Pages in the game's own Options and pause menu, toasts, and drawing in the game's look (its window frame, letters, plates, hand and
sounds). `core/lua/ui.lua`; test `tests/lua/ui.lua`, example `tests/mods/ui_demo`. Everything here is for the engine thread, which is where a
mod's callbacks run anyway. For developer panels there is `mod.ui` (ImGui, F10).

```lua
local ui = mod.ui.native
local v = { size = 2, on = true, speed = 1.0 }
ui.page("options", "My Mod", {
  ui.choice{ label = "Size", values = { 1, 2, 3 }, labels = { "Small", "Medium", "Large" }, default = 2,
             get = function() return v.size end, set = function(x) v.size = x end, help = "How large it is." },
  ui.toggle{ label = "Sparkles", get = function() return v.on end, set = function(x) v.on = x end },
  ui.number{ label = "Speed", min = 0.5, max = 2, step = 0.1, format = "%.1f",
             get = function() return v.speed end, set = function(x) v.speed = x end },
  ui.button{ label = "Say hello", activate = function() ui.toast("Hello!") end },
})
```
A mod whose settings are declared in its `mod.toml` needs one line instead: `mod.config.page{ title = "My Mod" }` (below).

### Pages
`page(menu, title, rows)` → the page.

| `menu` | where |
|---|---|
| `"options"` | Options of the title and of the pause menu |
| `"title.options"`, `"pause.options"` | one of the two |
| `"pause"` | under an entry of its own in the pause menu, after Options. One entry for all mods: it bears the page's title if there is one page, else "Mods" (`ui.pause_label`, `ui.pause_help` override); several pages turn with Left / Right on the header |

What the player does: Options opens on the game's page as always. Up from its first row goes to the header (the page's name, arrows beside it); Left / Right there turn
the page, Down goes in. The two camera buttons (LB / RB) turn the page from any row. On a page Up / Down move, Left / Right change the value, Button 1 does the row's action (or the next value), Button 3 the row's `alt`
(by custom: back to the default), Button 2 leaves Options. Mouse: pointing chooses a row, left / right button = next / previous value, the wheel scrolls, the
header's arrows can be clicked, right button beside the rows = back.

A **row** is a table; the helpers only build one.

| field | |
|---|---|
| `label` | the text at the left |
| `value = fn()` | → the text at the right; without it the row is only a label (a button) |
| `step = fn(dir)` | Left / Right (−1 / 1); return `false` if nothing changed (no sound) |
| `activate = fn()` | Button 1; return `false` to refuse (the game's "no" sound). Without it Button 1 steps, unless `no_button` |
| `alt = fn()` | Button 3 |
| `help` | (in all of a page's texts "Button 1" to "Button 7" become the names of the player's own keys or pad buttons) string or fn → string: the pause menu's help window (two lines), one small line on the title. A table = the lines themselves |
| `enabled = fn()` | false: grey and dead |
| `swatch = fn()` | → 0xAARRGGBB: a sample of the colour before the value |
| `center` | the label in the middle |

| helper | fields besides `label help enabled` |
|---|---|
| `choice{}` | `values`, `labels`, `get`, `set`, `wrap` (goes round), `default` (gives the row its Button 3), `unknown` (text for a value not in the list) |
| `toggle{}` | `get`, `set` (booleans), `labels` = { "ON", "OFF" }, `default` |
| `number{}` | `get`, `set`, `min`, `max`, `step`, `unit` or `format` (string or fn), `default` |
| `button{}` | `activate`, `center`, `value` |

`set` is called at each step, so a change can be shown live. The **page** has these fields, all changeable at any time:

| field | |
|---|---|
| `rows` | the list |
| `hidden` | the page is left out |
| `visible` | rows shown at most (title 5, pause 6); more rows scroll |
| `width` | inner width of the window (title 460, pause 430) |
| `order` | its place among all pages, lower first; 50 = in the order they were made |
| `help` | on `"pause"`: the entry's help line in the pause menu |
| `select` | a row (from 0): the cursor goes there once, on opening or after the row that set it |
| `on_open(page)`, `on_close(page)` | it comes up / is left (rebuild `rows` in `on_open` for a list that follows the game) |
| `on_change(page, row)` | after a row changed something |
| `draw(dx, dy, row)` | more pictures over the page; `dx` = how far it is from its place while it slides |

`state()` → {host, page, row, top, header, title, pages}; `pages()` → titles.

### mod.config
`page{ title, menu = "options", keys = {…}, preset_row, reset_row, width, order }` makes the page from the `[config.*]` tables of `mod.toml`: a "Preset" row if there are `[presets]`,
a row for each setting that is not `hidden` (`label`, `description` or `help`), and "Default settings" (for this page's rows) at the end. Button 3 puts one row back. `row(key)` = one such row for a page of your own; `reset()`;
`get set schema presets preset apply_preset on_change` as in Recettear's loader.

### Toasts
`toast(text [, { ticks = 210, x = 320, y = 92, id, anchor, style }])`: a line in a small window, over any scene, that fades by itself. The newest stands at `y`, older ones of the same place below it; the same `id` replaces the one that is still
up. With `style`, or with a list of `{ text, style }` parts, it is drawn as painted labels without the window.

### Drawing
`on_draw(fn, where)`: `fn()` is called once per drawn game frame, after that part of the picture, with the 2D states set. `off_draw(fn)` removes it; one that raises is removed and logged.
Nothing is called while a loader thread runs (`mod.game.scene.loading()`); toasts wait.

| `where` | after |
|---|---|
| `"field"` (or `"hud"`) | the HUD in the field; also behind an event or a merchant's window there |
| `"world_map"` (or `"map"`), `"shop"`, `"exchange"`, `"church"`, `"pause"`, `"title"`, `"event"`, `"crawl"`, `"staff_roll"` | that screen |
| `"top"` | everything of any scene, fades too |

Inside it (or a page's `draw`), in 640 × 480 whatever the resolution:

| function | |
|---|---|
| `text(x, y, s, argb, scale, align, op)` | the game's letters, 20.7 high at scale 1; `align` `"l"` `"c"` `"r"`; white is `0xffffffff`, the game's "chosen" yellow `0xffffff37`. → the width. `op` `"x1"` (default), `"x2"`, `"add"` |
| `measure(s, scale)`, `wrap(s, width, scale, lines)` | |
| `sjis(utf8)` | strings are Shift-JIS bytes: ASCII is fine as it is, anything else goes through this. There are no accented Latin letters |
| `panel(x, y, w, h, argb)`, `frame(cx, cy, iw, ih, argb)` | the game's window, by its outer box / by middle and inner size as in the game's code |
| `plate(x, y, text, on)` | a plate of the pause menu, 224 × 40, green (`on`) or grey; while the pause menu's pictures are loaded, else a small window |
| `hand(x, y)` | the pointing hand |
| `list_menu{ rows, sel, open, x, y, width, title, visible }` | a list in a window; rows `"text"` or `{ label, value, new, dim }`; your mod keeps the state |
| `help_box(x, y, lines)`, `swatch(x, y, w, h, argb)`, `fill(x, y, w, h, argb)` | |
| `fills({x, y, w, h, argb, …}, dx, dy)` | many plain rectangles in one draw call (up to ~200) |
| `quad(slot, x, y, w, h, l, t, r, b, argb)`, `slot("bmp/pc_gage.tga")` | a piece (texels) of a picture the game has loaded; `slot` is nil while it is not |
| `label(text, style)`, `draw_label(l, cx, cy, argb, scale)` | a word as a painted picture. `STYLE.menu`, `.menu_sel`, `.toast`, or your own: `face px weight squeeze italic top bottom edge_rgb edge shadow fat` |
| `anchored(side, fn, …)` | what `fn` draws keeps to the `"L"` / `"R"` edge of a wide screen, as the HUD does; else it stays in the middle |
| `se(id)` | a sound: `"move" "ok" "back" "refuse" "buy" "open"` or a number |

Rules: draw only there, never from `on_tick`. Do not call the game's own drawing functions for a whole screen a second time in a frame. A frame can hold some 200 different letters.
With `fontmode2=1` in `chante.ini` the game uses a Windows font: `scale` has no effect on it.

### The title's corner
The loader writes its version and the number of mods at the bottom left while the main menu is up; `watermark=0` in `cml_loader.cfg` turns that off.

## mod.assets: recolouring ✅ (tests/lua/wardrobe.lua)
`slot path load free replace replaced extract list hash hd` as in Recettear's loader. What a recolouring mod uses:

| function | |
|---|---|
| `recolor(id, rules)` → regions `{{id, name}…}`, picture globs, or nil, error | a set of rules: which tones and places of which pictures make a region. Grammar: `core/recolor.h`. Never pixels |
| `recolor_set(id, {region = "#rrggbb"})` | the colours for pictures loaded from now on; a region left out stays original; none at all = the game gets its untouched file |
| `reload(glob)` → number | loads the pictures in memory again (after a running load, if one runs) |
| `recolor_prepare(id, path)` → bool | finds a picture's regions on a thread beside the game, so its load later costs only the colouring. For pictures the game loads while it stands still. False while the game loads |
| `stats()` | `{textures, transforms, transform_ms, plans, plan_bytes}`: "plans" are the regions kept between loads, at most 16 MB |

New in this loader's rules, for flat-coloured art (blocks with `cel` or `sheet`; the older `seed` blocks work as before):

| line | |
|---|---|
| `tone ID #rrggbb [tol]`, `base ID #rrggbb` | a tone a region is painted in; the tone that lands on the chosen colour |
| `cel R` | pixels that are no tone are edges: a mix of the two tones within R pixels that explain them best |
| `sheet CHR FRAME` | a character's packed 8×8 tile sheet, worked on frame by frame through `formdata.bin`; rects are in frame pixels |
| `blob BIG SMALL AREA Y` | small patches of BIG below Y of the figure's height (negative: above) are SMALL |
| `thin ID #rrggbb NEAR`, `line #rrggbb` | tones that only exist inside edges: a region's, or an outline that stays |
| `shade x0 y0 x1 y1`, `tint #rrggbb`, `whole ID`, `like GLOB` | under a translucent shadow; painted under coloured light; everything is ID; an earlier block's tones |

First load of a picture 10 to 150 ms, later ones 5 to 60 (`cml.log`, `[assets] recolor`). The game loads dialogue pictures on its loader thread.

## mod.game.opening ✅ (tests/lua/movie.lua, tests/movie.py; Windows: tests/mods/movie)
The opening movie (`core/movie.h`; cfg `opening = auto | stock | off`). Absent in lockstep.

| call | |
|---|---|
| `state()` | `{ playing, own (through the loader's device), mode, w, h, dur, pos, pic (the file's time of the picture on show, s), late_ms, frames (decoded), shown, skips, last }` |
| `play()` | from the title's first page: the idle counter to its last two seconds; true = it will play |
| `stop()` | ends it, like any button |
| `seek(s)` | for tests; true = done (picture times then count from the seek, Wine) |

## mod.store and mod.game.* of piece Q (core/lua/store.lua, world.lua) ✅ tests/lua/qol_play.lua, qol_save.lua
Setters take nil / false for "as the game does it"; a hook does nothing until a policy is set. Kinds and numbers: `../chantelise-foss/docs/engine/maps.md`.

| name | what |
|---|---|
| `mod.store` | per-save mod data, save.dat untouched: `get(key [, default])`, `set(key, v)` (nil / boolean / number / string / tables), `all()`, `clear()`, `active()`, `on_load(fn(reason, slot))` (`load`, `new`, `title`), `info()`. `cml_saves\slot_0..2.txt`, written at retail's `save_commit(slot)`, stamped with a hash of the slot: saved without the loader = ignored (`stale`). Leaving the title for a game is the load; a deleted slot takes its file along. |
| `mod.game.map` | `id()`, `kind([id])`, `area([kind])` → key, label; `name([kind])` (the game's own stage name, else the area's), `boss([kind])`, `practice()`, `survival()`, `floor()`, `prologue()`, `cleared()`, `time()`, `free()` (field, nothing over it, no script holds her), `record([kind])` {chest 0 / 2 = taken, cleared, through, best}, `chests()` {index, hidden, state closed / opening / open / hidden, x, y, z}, `hidden_chest()` → state, chest; `objects(kind)` {index, state, hp, x, y, z} |
| `mod.game.hud` | `project(x, y, z)` → x, y (640 × 480), in front; `up()` (the gauges show), `on_map(x, z)` → x, y, inside; in a drawing pass (inside `mod.ui.native.anchored('T', fn)`: placed by the 3D picture, drawn past the 4:3 column too): `turned(x, y, half, angle, l, t, r, b, argb)` (a piece of pc_gage.tga), `gauge(x, y, full, hp)` |
| `mod.game.enemies` | `list([all])` (all = also those the HUD's map leaves out), `get(i)`, `target()` {index, kind, hp, max, x, y, z, aim, size, hidden, gauge}, `in_reach(e)`, `landing()` → where she comes down |
| `mod.game.spells` | `row()`, `loaded()`, `most()`, `preview([stones])` {name, colour, step, mix}, `name(colour, step)`, `turn()` (first stone to the back; changes the game). Colours 0 wind, 1 earth, 2 fire, 3 water |
| `mod.game.money` | `get()`, `coins(f)`, `auto_pickup(items, coins)` (every tick; nothing through walls or while a script holds her) |
| `mod.game.items` | `get(id)` {id, price, amount, type, name, desc}, `count(id)`, `worn(id)` |
| `mod.game.shop` | `open()`, `tab()`, `selected()`, `bought(id)`, `sold(id)`, `price(id [, more])`, `flat_prices(buy, sell)` (the counts in the save stay true) |
| `mod.game.defeat` | `ticks()`, `hold()`, `leave()`, `restart()`, `ask(text)` / `answer()` / `cancel()` / `box()` (the game's Yes / No logic; the mod draws it) |
| `mod.game.rules` | `damage(f)`, `low_health(fn(nth) → false = silent)`, `low()`, `beats([n])` |
| `mod.game.save` | `slot()`, `info([i])` {empty, ticks, health, money}, `on_write(fn(slot))` before save.dat is written, `write()` (the pause menu's Save; false where it refuses), `reload()` (title only) |
| `mod.game.text` | `on_bubble(fn(text) → text)`; `button(action 1..7 [, pad])` → the bound key's or pad button's name (`Z`, `Space` / `A LB View L3 LT`); `pad()` true = the player used a pad last; `named(s)`: "Button 3: back" → "X: back"; `bound(name, pad)` → the game's own action on it, or nil; `claim(who, name \| nil)` → true, or false and who has it: ask before acting on a pad button, so that one press never works for two mods (first come, first served) |

## mod.game.places (core/lua/places.lua) ✅ tests/lua/guide.lua
Every place with a hidden chest (40: the plains, six of seven stages per ruin plus the hidden seventh, four forest stages), in the world map's order. Reads only.
A kind is the game's place number. Conditions and counters: `../chantelise-foss/docs/engine/maps.md` "All kinds".

| call | what |
|---|---|
| `areas()` | `{ {id, name, open, taken, total, stages = {kind…}}, … }`: plains terran ignan aquan zephyran palace forest |
| `list()`, `stage(kind)` | `{kind, name, area, index, secret, boss, open, listed (the world map shows it), through, beaten, chest, best (ticks or nil), here}`; nil for a kind without a chest |
| `total()` | chests taken, chests in all |
| `here()` | the kind she stands in (field, or the pause menu over it); nil elsewhere and in the Survival Dungeon |
| `chest([kind])` | `'none'`, `'hidden'`, `'appeared'`, `'taken'`, `'missed'` (it rose and the place was left: not again before the world map, the town or a restart) |
| `story()` | the main story's next goal from the slot's flags: `{id = 'plains' 'people' 'shop' 'teller' 'town' 'terran' 'ignan' 'aquan' 'zephyran' 'palace' 'done', area, kind, name}` (name: the furthest stage listed there) |
| `progress()` | the present place's condition, live; nil outside a place with a chest. `{kind, chest, type, …}`, values only while the chest has not risen |

| `progress().type` | fields |
|---|---|
| `count` | `what` (torches barrels arms rocks lap pits ends graves candles beams horns spots platforms spells circles crystals glue), `have`, `need`; arms: `lying`; lap: `holding`, `high`; ends: `on`; spells: `hit = {wind, ice, fire}` |
| `time` | `what` (water, high, fish), `have`, `need` in ticks; high: `up`; fish: `near` where the spot matters |
| `limit` | `have`, `need`: ticks used of those allowed |
| `left` | `what` (slimes, foes, shells), `have` still to beat |
| `phase` | `what` (lessons nobody right extra now big ghost door return notyet); notyet: `foes` |
| `spot` | `near` where the game has a box for it |
| `failed` | `why` (order barrel back wet fell slow beaten), `retry` (`'reenter'`, `'worldmap'`) |
| `dry` `high` `peace` | nothing spoilt yet |
