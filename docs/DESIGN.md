# Design

North star (inherited): **a bad mod can't crash the game, two mods can't clobber each other, a cosmetic mod can't change the game.**
Hooks, executor, asset layer as in `../recettear-mod-loader/docs/DESIGN.md` (read it once); this file holds the invariants, what is different for Chantelise and how the parts fit.

## Invariants
1. No engine calls off the main thread. 2. Boot and teardown are not hooked. 3. Scene state is exposed so mods gate themselves. 4. Every memory
access is guarded. 5. The log survives a crash. 6. One instance, clean unload. 7. Every mod callback runs inside `pcall` / SEH; a faulting one is disabled.
8. **Saves stay vanilla**: no mod writes a value retail can't produce; mod state lives in `cml_mods.cfg`, `cml_saves\`, `mod_data\`.
9. **No game assets shipped**: anything derived from the game's files is made on the user's machine.
10. **Render-only mods are proven so** (`render_only = true` in `mod.toml`; `tools/cml det`, `tools/cml replay`).
11. **Fixed VAs, verified code**: every named function's body hash is checked at bring-up; a mismatch disables that symbol only.
12. **No retail draw function runs twice in a frame**: drawing moves the camera, poses the joints bosses are hit on and calls `rand()`.
13. **One loader at a time**: retail's C runtime and texture table have no locks. While a loader thread runs (`mod.game.scene.loading()`) no file, texture or glyph is made on the main thread, and a
    lost device stays lost until the thread is done.

## What is different from Recettear
| | Chantelise |
|---|---|
| loop | WinMain → pacer `0x4661a0` → `app_step 0x466030` (poll, `scene_update`, audio) → `frame_draw 0x45a180` (Present inside). One tick a frame at `fps=0`, missed periods are never caught up |
| hooks of the loader | call-site redirects of the poll, `scene_update` (on_tick), `frame_draw` (on_frame / on_render), the pacing clock read `0x465fb0`, its two Sleeps |
| skinned models | vertex shaders vs.1.1 (8 texts in the exe) with a projection of their own, made when a model loads, on a loader thread: the aspect is patched into the code; interpolation blends the palettes |
| draw calls | the ground is one `DrawSubset` per material and part: ~300 in town, 2300 in the largest place |
| camera | steps once per drawn frame in `camera_tick()`; heading `0x9e6dd7c` eases to `0x9c48ee8` |
| full screen | retail asks for R5G6B5 and crashes on today's Windows: the d3d9 backend never does |
| device reset | `frame_draw` → `TestCooperativeLevel` → `screen_release` → `Reset(0x9e6dc48)` → the scene's loaders again, all on the main thread |
| threads | loader threads use the device and retail's lock-free CRT (invariant 13) |

## Parts
| part | files | how it works | more |
|---|---|---|---|
| picture | `core/d3d9_shim.c wide.c widebg.c interp.c gfx.c d3d8to9/` | D3D8 → our D3D9: the game keeps a 4:3 view for its questions, copies of vertices and matrices are changed; refresh above 60 Hz replays recorded calls; below 60 Hz (`even=`) each tick's draws are recorded, kept from the device, and only the shown moment is drawn | `GRAPHICS.md` |
| pace, music, movie | `pace.c bgmloop.c nosound.c movie*.c` | the game's clock, seamless loops, silent instead of dead without a sound output, the opening film through our device | `STEAMDECK.md` |
| input | `input.c pads.c` | our DirectInput pads give retail one Xbox layout; keys and mouse from the window; a mod's bits are added in the poll. Motion around a mode or focus change is dropped | MOD-FORMAT "Pads and mod.input" |
| camera | `core/lua/game.lua` | two halves: the **heading** is the game's and changes walking; tilt, distance, walls, field of view exist only while a frame is drawn | MOD-FORMAT "mod.game.camera" |
| game knowledge | `core/lua/{world,places,store}.lua` | `mod.game.*`: reads and small switches; every policy and number is the mod's | MOD-FORMAT |
| recolouring | `recolor.c assets.c` | rules (tones and places), never pixels; regions found once and kept | MOD-FORMAT "mod.assets" |
| pages | `core/lua/{ui,config}.lua` | mod pages inside the game's Options and pause menu with its own frame, letters, hand and sounds; only menu state is written | MOD-FORMAT "mod.ui.native" |

## Mods beside each other
- **Pages**: one list, by `order`: Display Settings 10, Camera 20, Quality of Life 30, Assist 31, Treasure Guide 40, Wardrobe 60, others 50. LB / RB turn it from any row. The pause menu gets one row for all
  `"pause"` pages together, named after the page while there is only one (now: Guide).
- **Buttons**: `mod.game.text.claim`: first come, first served, the loser's row says who has it; `bound()` tells what the game itself uses.

| button | taken by |
|---|---|
| right stick; pressed in with up / down | camera; zoom |
| View, key H | guide: hint (or a stick's click) |
| left or right stick click, key R | qol: Stone Order (off by default; a right click only as a tap) |
| L2, R2 | camera: lock on, magic (off by default) |
| mouse, wheel, Alt, Page Up / Down | camera |
| W A S D, Space, E, Q | camera (off by default; takes them from the game's own keys) |
| LB, RB | the game's camera; in Options: turn the page |
| F10 | the loader's developer panel; Shift or LB held at the start = without mods |

- **HUD**, 640 × 480: map with "n left" and rim points (qol) x 0..160 y 0..150; chest mark (guide) x 158..190 y 12..34; hint panel (guide) x 8..380 y 158..390; spell name (qol) y 392; money (qol) right, y 76;
  marks on enemies anywhere. Nothing overlaps; the panel is up only when asked for.

## Lockstep
`lockstep=1`: a run is a function of save and input. Clock, loader threads, time and random seed are pinned, and **the processor**: the static D3DX picks its matrix routines by CPUID, and its SSE2 ones differ
from its x87 ones in the last bit (the camera's eye, tick 994 of leg-16; another `rand()` at tick 4298). It is told of the MMX-only part on which chantelise-foss's recordings were made (`cpu=host` = not).
So a whole recording ends under the loader as it did in retail, and with all mods on too: `tools/cml replay`, the strongest proof there is that nothing drifts.

## Repos
`chantelise-mod-loader` (loader, launcher, docs) and `chantelise-mods` (mods, registry). DLL `d3d8.dll`, log `cml.log`, cfg `cml_loader.cfg`, `cml_mods.cfg`,
native ABI `CmlModInit(const CmlApi *)`, launcher `ChanteliseModLauncher`. API 1.27: a mod names what it needs in `[loader] api`; an older loader refuses it by name.
