# HANDOFF — state and plan

## State (2026-12-23)
- Forked, bound to Chantelise 1.16, builds; under wine the title, town and field run on `backend=d3d9` with `aspect=fill` (3D Hor+ right, 2D centred: no
  HUD table yet), lockstep replays chantelise-foss's scenarios.
- Lua side: `mod.game.scene`; `mod.ui.native` + `mod.config` pages done (`tests/lua/ui.lua`, `ui_display.lua`), mod `display` too; `store.lua`, `world.lua` are stubs.
- Deck: **D2 done** (2026-12-23), `docs/STEAMDECK.md`: loader + five mods installed there by the launcher (test build, nothing published; its Update finds nothing until the mods repo is public). Before use:
  `mkdir /mnt/ephemeral/chantelise-mod-loader/deck.lock`; the state it is in: `deck-state.txt` beside it.
- **G done** (2026-12-23): `docs/GRAPHICS.md` (what, numbers, limits), `docs/TESTING.md`. Left: fishing gauge and staff-roll band not looked at in play.

## Pieces (one agent each; owner of files)
| piece | what | files it owns |
|---|---|---|
| **G** graphics | **done** (2026-12-23), `docs/GRAPHICS.md`: HUD table and full-screen pictures in widescreen, high refresh with skinned palettes, vs.1.1 shaders without d3dx9_43.dll, live settings, `cml det` masks. Not seen in play: fishing gauge, the staff roll's last band, real exclusive mode | `core/*.c/h/cpp` (graphics, lockstep), `profiles/`, `tests/lockstep`, `tests/lua/{gfx,wide,interp}*` |
| **U** UI | **done** (2026-12-23). `mod.ui.native`: mod pages in the title's and the pause menu's Options, title line, toasts, `on_draw`, `mod.config` pages; mod `display` | `core/lua/ui.lua`, `core/lua/config.lua`, `core/label.c`, `tests/lua/ui*`, `tests/mods/ui_demo`; [M] `mods/display` |
| **C** camera | `mod.game.camera`, `mod.game.heroine`, input (mouse, right stick, raw); mod `modern-camera` | `core/lua/game.lua`, `core/input.c/h`, `tests/lua/camera*`; [M] `mods/modern-camera` |
| **W** wardrobe | **done** (2026-12-23). Recolour Elise and Chante by region; mod `wardrobe` | `core/recolor.c/h`, `core/imgfile.c`; [M] `mods/wardrobe`, `tools/wardrobe` |
| **Q** quality of life | **done** (2026-12-23), [M] `docs/mods/qol.md`. Not tried: the R key, a boss beaten in a real fight, retry on the Aquan / Zephyran / last bosses, the travelling merchant | `core/lua/world.lua`, `core/lua/store.lua`; [M] `mods/qol` |
| **D** Deck baseline | **done** (2026-12-23): `docs/STEAMDECK-baseline.md`. 40 Hz = slow motion; wined3d stalls per skinned subset (a core pinned, 8.6 W in town; DXVK 4.0 W); music silent every second pass; opening movie invisible | `docs/STEAMDECK-baseline.md` |
| **D2** the loader on the Deck | **done** (2026-12-23): full speed at 30 to 60 Hz, town 8.6 -> 4.1 W, music loops, loads no longer starve behind the vsync wait, uninstall. Open: even pictures at 40 / 50 Hz need interpolation below 61 Hz | `tools/deck`, `docs/STEAMDECK.md`, `steamdeck/`, `core/bgmloop.c`, `core/pace.c` |
| **M** movie | **done** (2026-12-23). The opening movie through our device on every system: 4:3, any button or key skips it, `opening = auto / stock / off`; proven on wine, Windows (borderless, exclusive) and the Deck (60 and 40 Hz, pad, placeholder). Under Proton the picture leads the sound by ~0.1 s (Wine's sound buffer), steady. Its natural end: wine and Windows. Open: that end on the Deck; Steam's menu opened during it | `core/movie.c/h`, `core/movie_d3d8.c/h`, `tests/lua/movie.lua`, `tests/movie.py`, `tests/mods/movie` |
| **L** launcher | **done** (2026-12-23), run on the Deck and on Windows | `launcher/`, `steamdeck/`, `loader.toml`, `tools/release.py` |
| **T** treasure guide | **done** (2026-12-23), [M] `docs/mods/guide.md`: all 40 chests' conditions raised live. Not tried: the pad's View button, story steps before the palace | `core/lua/places.lua`; [M] `mods/guide` |
| **I** integration | all mods together, see the list below | anything but D2's and M's files |
| **X** Windows | **done** (2026-12-23), see below | `tools/win_*.py`, `tests/win_*`, `tests/lua/win_*` |

## How a piece is worked
- Own worktree: `git worktree add /mnt/ephemeral/chantelise-mod-loader/wt/NAME -b NAME master`; build there (first build compiles LuaJIT, 1 min). Run names start with
  your piece's letter; at most 2 runs at once, stop yours. Mods repo: `../chantelise-mods` on master, commit only your own paths (`git commit -- PATHS`).
- `mod.game.*` builders are registered in `core/chant_bindings.c`; every API has a row in `docs/MOD-FORMAT.md` (section per piece), a test in `tests/lua/`.
- The Recettear counterpart (`../recettear-mod-loader`, `../recettear-mods`) is the model and the API to keep where it makes sense.
- Done = committed on your branch, rebased on `master`, `make` + your tests pass again, fast-forward merged into `master` (`git -C /opt/src/chantelise-mod-loader merge
  --ff-only NAME`; the main checkout stays on master, others may have moved it: rebase again), worktree removed.
- Time and machine: other agents share it. No tool call or idle wait over ~4 min; long jobs detached (`/opt/src/work/tools/job run -- …`, `job wait ID`).

## Piece C (camera, input): done 2026-12-23
`core/pads.c`, `mod.input` additions, `mod.game.camera`, `mod.game.heroine`, [M] `modern-camera`. Tests `tests/pads.sh`, `tests/lua/camera.lua`; `det` notes: [M] `docs/mods/modern-camera.md`.
Open: `modern-camera` belongs in `_default` of [M] `tools/registry/notes.json` once that file exists; the ray looks at every triangle (measure on the Deck in the largest place);
a real DualShock and a real mouse by hand.

## Integration run (all mods together, once G, Q, T, D are in)
- `cml det` with every mod registered; masks for the camera's words (heap pointers, `0x9e9ff14`, drawing scratch) with the reason per word.
- Camera: "Lock-on Picks: Nearest", "Turn to the Target: Fast" never tested; a run into a corner compared with stock; wall rays (4 a frame, 28 us per
  1,300 triangles on maximus) timed on the Deck in the largest map: done, 4 us each.
- Wardrobe: first-load times on the Deck: done, 0.17 s once at the start; the chapter 3 and sleeping pictures seen in the game.
- Graphics: title, event, shop, church and 21:9 shots again on the final build; the church's speech box against retail 4:3 (the priest stands over its right half);
  fishing gauge, staff roll's last band; real exclusive mode on Windows; a warp chain stops at a full texture table after ~13 places, also stock: say so in the docs.
- `docs/DESIGN.md` brought up to what G, C, W, Q built.
- Guide: its row in the pause menu says "Settings of your mods." as help (`ui.lua` hub).
- UI: the pause menu's option pages at 16:10 / 16:9; the wide frame's corner touches "Play Time"; a nine-row pause list (Practice Mode).
- [M] `registry.json` is made by `tools/registry/registry.py` at the release (notes are written), not kept before.
- Guide and pause pages: the page frame's lower right corner cuts "Play Time"; hairline seams in the window frame at some sizes (`ui.panel`); "Button 1 / 3" and
  "H / View" in our own texts should name the player's real button, as qol does for the lessons.
- chantelise-foss's replays drift under the loader after some thousand frames (guide's report): find the cause, it weakens every long `det`.
- A save made with all mods on loads in the vanilla exe.

## Piece T (2026-12-23): done
`mod.game.places` (`core/lua/places.lua`, MOD-FORMAT) + mod `guide` ([M] `docs/mods/guide.md`): chest mark and hint panel anchored with the map, Guide page in the
pause menu. Test `tests/lua/guide.lua`; `cml det leg-16-palace --mods guide` identical. All 40 conditions seen to raise their chest under wine (state set by the dev
server). Core touch: `ui` pages have `select`. Open: hairline seams at some `ui.panel` sizes in scaled modes; chantelise-foss replays drift under the loader after some
thousand frames; the mods registry has no `tools/registry/notes.json` yet (`_default` should name `guide`).

## Piece X (Windows, 2026-12-23): done
Release built end to end, set up, played and uninstalled on cutestation; the Steam exe in Steam's folder; full-screen modes; pad; music. How: `docs/TESTING.md`. Fixed on the way: a folder name outside the
PC's ANSI code page (no settings, no mods), borderless after a smaller exclusive mode, DPI scaling, the launcher's window at 150 %, a refused write explained, build paths with the user's name in the binaries.
Open: a second monitor (that PC has one); the launcher at 150 % seen under wine only; SmartScreen's prompt did not come on that PC; `scale=2` in a first Windows setup? (now 1: a weak chip with a 4K screen).
The owner's copy: `C:\cml-play`, desktop shortcut "Chantelise (modded)".

## Human queue
- Windows by eye and ear: the shortcut "Chantelise (modded)" (borderless, 144 Hz, sound on); real exclusive with Alt+Tab; a real pad.
- Deck by hand: sleep and wake in the middle of a map (picture, sound, speed after it); feel of the real sticks and the right pad with Modern Camera; ten minutes at 40 Hz: is one and two ticks by turns
  bothersome?; listen to a track's first loop (0.1 s is cut); L1 held at the start with the real button; unplugged: `deck power --secs 300` in town at no limit and at 3 W.
- L2 = lock on, R2 = magic as an option of Modern Camera, off by default (`docs/STEAMDECK.md`, controls): wanted?
- Camera by hand: a DualShock without Steam Input (no spin, stick turns, plug it in while playing); mouse speed on a real mouse; stick speed; one locked boss; is "Follow Her" wanted on by default?
- Quality of life by hand: five beeps the right length for the low-health alarm (nobody has heard it: tests are muted)? Die to a boss, Yes, then No. A few fights with
  Stone Order and Automatic Pick-Up on.

## Decisions (main session, 2026-12-23)
- Most wanted by players, in order: camera; pads that spin the camera; mouse; full screen crash; defeat = back to town; money grind; unexplained rules and chest
  riddles; lock-on and depth ([M] `docs/research/community.md`). Pieces C, G, Q cover them; a **treasure guide** (piece T: chest state per area, hints in steps:
  nudge, solution, live progress; where the story goes next) follows once U and Q's `mod.game.map` are in master.
- Defaults: conveniences on, anything that touches balance off, preset "Stock" = nothing changed.
- First Windows setup: `scale=2` on screens of up to 1200 lines, else 1 (`launcher/gui/src/platform.rs`); the Deck stays at 1.

## Piece Q (2026-12-23): done
`mod.store`, `mod.game.{map,hud,enemies,spells,money,items,shop,defeat,rules,save,text}`, [M] `mods/qol` (`docs/mods/qol.md`). Every row has a test
(`tests/lua/qol_*.lua`, `tests/qol_pad.sh`); its marks follow the HUD table and `hud=`. Open: retry on the Aquan, Zephyran and last bosses untried; Deck untried.
