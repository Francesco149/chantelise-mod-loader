# Graphics

What the `backend=d3d9` path does to Chantelise's picture. Settings: `core/gfx.h`. Engine: `../chantelise-foss/docs/engine/rendering.md`, `ui.md`.

## Rule
Everything here is **render-only**: the game keeps a 4:3 view (`0x52bda0`/`a4` = 4/3 × the picture's height), its own projection for its questions, one draw a
tick. The D3D9 side changes copies of vertices and matrices, or replays recorded calls. Drawing changes the game (camera, boss joints, `rand()`): no retail draw
function is ever called twice.

## Vertex shaders
Skinned models use eight vs.1.1 shaders. `core/d3d8to9/cml_vs_direct.cpp` turns their D3D8 tokens into D3D9's (what differs: `core/d3d8to9/PATCHES.md`);
**`d3dx9_43.dll` is not needed**. Upstream's way through D3DX never worked for these shaders: it wrote `c9[a0]`, which the assembler refuses, so bosses, chests and
spirits were not drawn. Microsoft's runtime is stricter than wine and DXVK (`m4x3` wants the mask `.xyz`): test shader changes on Windows.

## Widescreen (`aspect=`)
- **3D**: the calls of `PerspectiveFovRH` get the real aspect (same vertical angle, more at the sides). The skinned models have a projection of their own, made on the loader thread, where
  call-site callbacks do not run: there the aspect is patched into the code (`model_aspect()`). Without it bosses are a third too wide at 16:9.
- Nothing pops in at the sides at 21:9: the game never drops anything for being beside the picture, only behind the eye or too deep.
- **2D**: `core/wide.c` with the table `profiles/en-1.16/hud.txt`. Two kinds of rule: **by code** (the return address of `quad_add()`, or the call a widget is
  drawn in: exact, used for the HUD and the screens) and **by picture** (texture path; full-screen art). Try a table without a build: `cml_hud.txt` in the game folder + `mod.screen.reload_hud()`.
- **Where is it on the screen?** All of the game's questions go through `on_screen()` (`0x478c80`): who can be aimed at, where a bubble points, where a mark is drawn. It is answered from the 4:3
  projection retail would have made (`pre_project()`), bit for bit. As the picture only grows at the sides, the same number is right for marks (rings, "!", gauges, numbers, sun, flare) in the wide picture.

| picture | in widescreen | why |
|---|---|---|
| title | whole, the sky mirrored beside it | the logo is painted into it and would be cut; the sky comes from the crawl's picture (the same painting without the logo), read from the player's files |
| world map | whole, over itself blurred and darker | names and places reach all four edges |
| shop, church, events, chapter titles, crawl, staff roll | zoomed to the full width, 60 of 480 rows cut at the top and at the bottom (16:9) | nothing that matters is there; portraits stand free in front |
| fades, bars, pause blur, after-image, cross-fade | full width | |
| anything not listed | 4:3 with black sides | |

`fullbg=pillar | cover | stretch` overrides the choice.

## High refresh (`fps=`)
`core/interp.c`: each tick's D3D9 calls are recorded; between two ticks the newer one is replayed with matrices and vertices blended from the one before (one tick of delay).
- **Camera**: every draw made with the frame's view gets the blended camera, matched or not (water, new effects). Rotation and eye are blended, not the matrix' translation: far from the origin that swings.
- **Skinned models**: the palette (c9 up) is in view space. It is taken back to the world by its frame's view, blended there, and carried on by the blended view, so models do not swim over the ground.
- **Sprites**: place blended, picture never. A figure whose next picture has another number of tiles is found by its sheet and place.
- **2D**: only the marks on things in the world are blended.
- **Shown once, as drawn**: frames through the frame texture (after-image of a hit, pause blur, cross-fade) and frames laid over the last one without a clear (pause steps 3 to 12). For their length the picture runs at 60. The magic circle's small target does not count.
- A cut (view turned by more than 0.35 in any term, or the eye moved 12 units) snaps.

## Below 60 Hz (`even=`, on by default)
On a display that takes fewer than 60 pictures a second (`core/pace.c` finds it) the game still ticks 60 times. Shown as they are, the newest ticks step 1, 2, 1, 2 at 40 Hz. With `even=1`
each picture is the one of its own moment: refresh minus a constant delay, blended between the two ticks around it by the same rules as above.
- **A tick that is not shown is not drawn.** The game's own draw runs every tick (joints, camera, `rand()`), but its draw calls are only recorded; the GPU gets one replay a refresh: 40 pictures instead of 60.
- **Delay**: just over the longest wait a newest tick has for its refresh, 15 to 21 ms on the Deck; without it the wait changes from picture to picture (9 and 17 ms at 40 Hz). So 3 to 8 ms more on average, never much over the longest one before.
- **As drawn**: after-image of a hit, opening and open pause menu, cross-fades, loads. There the newest tick is shown (one and two by turns), byte for byte retail's picture. Fades are 2D over the scene: the scene moves evenly, the shade is the nearest tick's.
- 2D (menus, windows, numbers) steps with the ticks, as at high refresh. A cut or teleport snaps to the later tick: it is never between two places.
- 60 Hz and above, `cml det` and lockstep do not come here.

Unevenness = how far a step is from the mean of its neighbours, on average, in parts of the mean step (`tests/even.py`: retail under lockstep, pictures 854x480, town):

| | game time a picture | turning camera | running past houses | a standing woman (sprite) while the camera moves |
|---|---|---|---|---|
| 30 Hz before / after | 2.00 / 2.00 ticks | 0.02 / 0.02 | 0.01 / 0.01 | 0.04 / 0.04 |
| 40 Hz | 1 to 2 / 1.50 | 0.66 / 0.01 | 0.54 / 0.01 | 0.67 / 0.04 |
| 45 Hz | 1 to 2 / 1.33 | 0.49 / 0.01 | 0.41 / 0.01 | 0.50 / 0.04 |
| 50 Hz | 1 to 2 / 1.20 | 0.33 / 0.01 | 0.29 / 0.02 | 0.36 / 0.05 |

At 40 Hz the background of a turn moves 25, 50, 25, 50 pixels before, 37, 37, 37 after. 30 Hz is two whole ticks either way.

## Changing settings live (`mod.gfx.apply`)
While the output is a window (`windowed`, `borderless`) nothing is reset: another swap chain, our targets, retail's three target textures (its own maker `0x464ec0`) and the aspect in the models' projection
constant are replaced between two frames (`soft_apply()`, `mod.screen.applied()` counts). The blurred picture behind an open pause menu is carried over. Into, out of and within `exclusive` it goes through retail's lost-device path, which
loads the whole scene again and leaves black behind an open pause menu. `soft_apply=0` forces that path.

## Sizes and scale
Sprites and effects are point-sampled pixel art drawn at any size: at 1080p with `scale=1` their pixels are uneven and crawl when they move, and leaves flicker. **`scale=2` is the best default**
(even pixels, smooth edges, 0.3 ms more or less on a desktop card); 1 is for the Deck's battery or a weak chip. 3 and 4 add little.
`display=exclusive` in a mode the display does not have falls back to `borderless`.
**Display scaling** (125 %, 150 %: most laptops): the game doesn't know it, and Windows would hand it a 1280x720 screen and stretch the result. The loader declares it DPI aware (`dpiaware=0` = retail), so
`borderless` is the screen's real pixels; a window keeps its pixels and looks smaller than stock.

## Cost
Windows 11, real GPU, `fps=144`: 144 presents and 60.0 ticks a second, the shown moment moves 6.94 ms a present (deviation 0.00).

| place | draws | a replay |
|---|---|---|
| town | 334 | 0.36 ms |
| the plains (most of the places tried) | 1553 | 0.49 ms |
| Volcanicrab | 207 | 0.12 ms |
| Aeolian Wyvern | 524 | 0.26 ms |

A live settings change: 2 to 21 ms without a Reset (once 120 ms on a loaded machine); through a Reset 300 ms (rest area of the forest, Windows) to 900 ms (town, wine).

**Proton.** `backend=d3d8` runs on wined3d, which waits for its command thread at every skinned subset: the main thread takes a whole core in town (`STEAMDECK-baseline.md`); DXVK needs 26 %.
`backend=d3d9` (default) goes to the system's d3d9, which is DXVK there. Read for anything that would make DXVK wait in a frame: no lock of a default-pool buffer, no read-back but for a screenshot, state reads
(`GetTransform`, `GetTexture`, `GetLevelDesc`) answered by the CPU side; the recorder copies vertices and constants from the game's memory, never from the device. On the Deck: `STEAMDECK.md` (town 4.1 W, main thread 25 %).

## Known limits
- After thirteen or so different places entered by warps alone the game's own texture table is full and it stops at a message box (also with `backend=d3d8`); a scene change empties it. Only the test mod `tour` gets there.
- During the after-image of a hit the picture runs at 60; below 60 Hz it steps in whole ticks.
- `fps=` above 60 on a display held below 60 (an OLED Deck at 90 with a limit of 45): the high-refresh path presents and nothing caps it. Not tried; leave `fps=60` there.
