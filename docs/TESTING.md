# Testing

Everything runs the real exe under wine (`tools/cml`, silent, own prefix). Slow part: llvmpipe; 640×480 or 854×480 are the sizes to test at.

| what | command |
|---|---|
| **every Lua test, all mods on** | `tests/suite.py R [--only a,b] [--alone]`: one line a script |
| **every screen as a picture** | `tests/look.py R 1280x800 OUTDIR [--only title,town,field,pause,talk,shop,church,fall,map,disguise,fish,staff]` |
| **a whole recording: does it end as retail did?** | `tools/cml replay R leg-16-palace … [--mods …]` (nothing drawn, ~250 ticks a second; prints save.dat's hash too; a Lua error in the log fails it, as in `det`). leg-01, leg-02 and other recordings that walk the pause menu: without `guide`, whose row shifts the cursor |
| as on a PC without a sound output | `tools/cml up R --no-sound …` (stock dies at `0x47b77e`; `core/nosound.c`) |
| where two runs part | `--cfg trace=1 watch=VA,VA` → `trace.txt`; chantelise-foss `rhost.py run S --target wine --headless --extra "--log-every 1 --watch VA,VA"`; `tools/lockdiff.py A B` |
| a scenario in widescreen | `tools/cml up R --movie shop --end-at 2160 --cfg width=854 height=480 aspect=fill` |
| pictures + 2D inventory of a scenario | `--mods wide_inv`, `tests/mods/wide_inv/frames.txt` = frames, or `every 50`; `tools/sheet.py OUT.png IMG…` = contact sheet |
| any place of the game | `--movie pause-pages --cut 290 --mods tour`, `tests/mods/tour/tour.txt` = `MAP WAIT NAME` a line (warps with the game's own function) |
| graphics tests | `tools/cml test R tests/lua/{gfx,wide,apply}.lua` in the field (`--movie pause-pages --cut 330 --end-at 100000`) |
| high refresh, live | `tools/cml up R --save SHA --cfg fps=144 vsync=off …`, then `tests/lua/interp.lua` |
| high refresh, pictures | `--cfg interp_census=1 --mods interp_shots` (α 0, 0.5, 1 against the real frames; α 1 must equal the real one) or `interp_scan` + `tools/interp_scan.py` |
| even motion below 60 Hz, pictures and numbers | `tests/even.py [--hz 30,40,45,50] [--keep DIR] [--run R]`: retail under lockstep, the ticks such a display shows, `even=0` against `even=1` |
| even motion, live | `tests/suite.py R --only even` (`tests/lua/even.lua`: in the field, `pace=40`; cap found, off and on, device reset) |
| Windows, real GPU, muted | `tools/win_run.py TAG --mods perf --modcfg perf.maps=0,1,28 --cfg width=1280 height=720 aspect=fill fps=144 vsync=off` (presents, ticks, ms a replay, pictures) |
| high-refresh pacing on a real GPU | `tools/win_run.py TAG --mods … --cfg width=854 height=480 aspect=fill fps=144 vsync=off --test tests/lua/to_field.lua tests/lua/interp.lua` |
| the same with `cml test` files, beside a script, with chante.ini lines | `tools/win_run.py TAG --test tests/lua/win_modes.lua --screen …`, `--during tests/win_alttab.ps1`, `--ini winmode=0` |
| Windows, the release as a player gets it | `tools/win_launcher.py TAG [--name "Für Élise 妖精"] [--readonly] [--old DLL]`: set up, play, uninstall, folder compared; `tools/win_ui.py`: the launcher's window, clicked and photographed |
| Windows, the Steam exe | `tools/win_steam.py TAG`: in Steam's folder, which ends exactly as it was |
| the owner's play copy there | `tools/win_install.py --check` |
| render-only proof | `tools/cml det SCENARIO --end-at F --also-dump F,F --cfg-a … --cfg-b …`; `CML_DET=name` = a run dir of your own |
| as on a PC without `d3dx9_43.dll` | `--cfg d3dx=0`; `vs=text` + `--dll d3dx9_43.dll` (Microsoft's) = d3d8to9's own shader translation |

`det` compares the whole data section at the dumps, minus `tests/lockstep/volatile.txt` (pointers; learned by `--calibrate`) and, when the sides' cfg differ, `env-size.txt` (fields that
hold the picture's size or aspect). For the interpolation, which is off under lockstep, `--mods interp_every --cfg interp_census=1` replays each tick three times. Do not edit a test
mod's `*.txt` while a `det` runs: each side copies it.

Proven 2026-12-23 with `cml replay` (same `rand()` and scene at the last tick as in retail): without mods leg-16-palace (40575 ticks), leg-02-town-terran1 (26784); all five mods, an outfit on: shop, title-pages,
pause-pages, map-teller, leg-15-town-ch5, leg-09, leg-10, leg-16; without the guide's menu row: leg-01 (18369, its save.dat byte for byte the vanilla one), leg-18.

Same day, `cml det` with everything on and an outfit, whole data section: title-pages, pause-pages, shop, leg-16-palace (20000), leg-19-showdown (63200: the last bosses, the staff roll, back to the title)
identical; presets Stock over shop and leg-16-palace identical. Masks and their reasons: `tests/lockstep/env-draw.txt`.
Price of all five mods on the main thread (maximus, nothing drawn, leg-16): 1.5 to 2.4 ms a frame without, 2.1 to 3.1 with. Memory over leg-14-wyvern (150200 ticks, 42 minutes of play): 672 to 703 MB
with, 674 to 700 without, Lua 2 to 3 MB, not growing.

The 0.1.0 release build (`0e2799d`), 2026-12-23, as a whole: `suite` 343 / 343, `pads.sh`, `qol_pad.sh`, `movie.py` + `movie.lua`; `det` with all five mods and an outfit
over title-pages, pause-pages, shop, leg-16-palace (20000), leg-19-showdown (63200), Stock presets over shop: identical; `replay` leg-14-wyvern (150200) with all mods: as retail, no Lua error.
Windows: `win_launcher`, `win_steam`, `interp.lua` 10 / 10, `even.lua` 12 / 12, the movie. Deck: installed by the launcher; 60.0 ticks/s in town at 60 and 40 Hz (4.0 / 3.9 W), movie to its end.

Proven identical 2026-12-23: 4:3 against 16:9 over `pause-pages shop title-pages leg-15-town-ch5 map-teller` and the Volcanicrab fight (`--base tour`); replays over `shop` and the same fight.
Short scenarios: `title-pages`, `pause-pages`, `shop`, `map-teller`, `leg-15-town-ch5`, `title-newgame-rd` (1000 to 2200 frames).

## The PC of the Windows tests is the owner's
`tools/win_common.py`: what takes the screen (`borderless`, `exclusive`, `--screen`) starts only when nobody touched the PC for 10 minutes and ends as soon as somebody does (`win_common.py idle`).
A program that goes full screen, or a pad plugged in while Steam runs (its desktop layout moves the mouse), counts as input for Windows. Every game is muted from outside too, and the mute is
taken off after: Windows remembers it **per exe path**, so a muted test of the Steam exe would leave the player's game silent. A killed start counts for the boot guard: `bootguard=0` when starting many times.
Seen 2026-12-23 (Windows 11, RTX 5060, one 1080p 144 Hz monitor): `winmode=0` stock died in 14 of 14 starts, with the loader 0 of 14; exclusive 1920x1080, 1280x720, 1024x768 at 60 and 144 Hz changed
while playing, Alt+Tab out and back; the town's music repeats without a gap (`win_music.lua`); an Xbox pad plugged in, pulled out while held, plugged in again (`win_pad`).
