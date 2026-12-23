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
- **3D**: the 12 calls of `PerspectiveFovRH` get the real aspect (same vertical angle, more at the sides).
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

## Changing settings live (`mod.gfx.apply`)
While the output is a window (`windowed`, `borderless`) nothing is reset: another swap chain, our targets, retail's three target textures (its own maker `0x464ec0`) and the aspect in the models' projection
constant are replaced between two frames (`soft_apply()`, `mod.screen.applied()` counts). The blurred picture behind an open pause menu is carried over. Into, out of and within `exclusive` it goes through retail's lost-device path, which
loads the whole scene again and leaves black behind an open pause menu. `soft_apply=0` forces that path.
