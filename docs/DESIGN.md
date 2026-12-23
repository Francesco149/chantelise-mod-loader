# Design

North star (inherited): **a bad mod can't crash the game, two mods can't clobber each other, a cosmetic mod can't change the game.**
Architecture, hooks, executor, asset layer, graphics shim, interpolation: as in `../recettear-mod-loader/docs/DESIGN.md` (read it once); this file
holds the invariants and what is different for Chantelise.

## Invariants
1. No engine calls off the main thread. 2. Boot and teardown are not hooked. 3. Scene state is exposed so mods gate themselves. 4. Every memory
access is guarded. 5. The log survives a crash. 6. One instance, clean unload. 7. Every mod callback runs inside `pcall` / SEH; a faulting one is disabled.
8. **Saves stay vanilla**: no mod writes a value retail can't produce; mod state lives in `cml_mods.cfg`, `cml_saves\`, `mod_data\`.
9. **No game assets shipped**: anything derived from the game's files is made on the user's machine.
10. **Render-only mods are proven so** (`render_only = true` in `mod.toml`; `tools/cml det`).
11. **Fixed VAs, verified code**: every named function's body hash is checked at bring-up; a mismatch disables that symbol only.

## What is different from Recettear
| | Chantelise |
|---|---|
| loop | WinMain → pacer `0x4661a0` → `app_step 0x466030` (poll, `scene_update`, audio) → `frame_draw 0x45a180` (Present inside). One tick a frame at `fps=0`, missed periods are never caught up |
| hooks of the loader | call-site redirects of the poll, `scene_update` (on_tick), `frame_draw` (on_frame / on_render), the pacing clock read `0x465fb0`, its two Sleeps |
| skinned models | vertex shaders vs.1.1 (8 texts in the exe) with their own projection constant (c2..c5), set when a model loads (`0x40442b`): the aspect hook covers it; interpolation has to blend the palette constants |
| draw calls | the ground is one `DrawSubset` per material and part: ~300 in town, 2300 in the largest place |
| camera | steps once per drawn frame in `camera_tick()`; heading `0x9e6dd7c` eases to `0x9c48ee8` |
| full screen | retail asks for R5G6B5 and crashes on today's Windows: the d3d9 backend never does |
| device reset | `frame_draw` → `TestCooperativeLevel` → `screen_release` → `Reset(0x9e6dc48)` → the scene's loaders again (models too) |
| threads | loader threads use the device and retail's lock-free CRT: no retail file or texture call while `mod.game.scene.loading()` |

## Repos
`chantelise-mod-loader` (loader, launcher, docs) and `chantelise-mods` (mods, registry). DLL `d3d8.dll`, log `cml.log`, cfg `cml_loader.cfg`, `cml_mods.cfg`,
native ABI `CmlModInit(const CmlApi *)`, launcher `ChanteliseModLauncher`.
