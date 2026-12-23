# Testing

Everything runs the real exe under wine (`tools/cml`, silent, own prefix). Slow part: llvmpipe; 640×480 or 854×480 are the sizes to test at.

| what | command |
|---|---|
| a scenario in widescreen | `tools/cml up R --movie shop --end-at 2160 --cfg width=854 height=480 aspect=fill` |
| pictures + 2D inventory of a scenario | `--mods wide_inv`, `tests/mods/wide_inv/frames.txt` = frames, or `every 50`; `tools/sheet.py OUT.png IMG…` = contact sheet |
| any place of the game | `--movie pause-pages --cut 290 --mods tour`, `tests/mods/tour/tour.txt` = `MAP WAIT NAME` a line (warps with the game's own function) |
| graphics tests | `tools/cml test R tests/lua/{gfx,wide,apply}.lua` in the field (`--movie pause-pages --cut 330 --end-at 100000`) |
| high refresh, live | `tools/cml up R --save SHA --cfg fps=144 vsync=off …`, then `tests/lua/interp.lua` |
| high refresh, pictures | `--cfg interp_census=1 --mods interp_shots` (α 0, 0.5, 1 against the real frames; α 1 must equal the real one) or `interp_scan` + `tools/interp_scan.py` |
| Windows, real GPU, muted | `tools/win_run.py TAG --mods perf --modcfg perf.maps=0,1,28 --cfg width=1280 height=720 aspect=fill fps=144 vsync=off` (presents, ticks, ms a replay, pictures) |
| render-only proof | `tools/cml det SCENARIO --end-at F --also-dump F,F --cfg-a … --cfg-b …`; `CML_DET=name` = a run dir of your own |
| as on a PC without `d3dx9_43.dll` | `--cfg d3dx=0`; `vs=text` + `--dll d3dx9_43.dll` (Microsoft's) = d3d8to9's own shader translation |

`det` compares the whole data section at the dumps, minus `tests/lockstep/volatile.txt` (pointers; learned by `--calibrate`) and, when the sides' cfg differ, `env-size.txt` (fields that
hold the picture's size or aspect). For the interpolation, which is off under lockstep, `--mods interp_every --cfg interp_census=1` replays each tick three times. Do not edit a test
mod's `*.txt` while a `det` runs: each side copies it.

Proven identical 2026-12-23: 4:3 against 16:9 over `pause-pages shop title-pages leg-15-town-ch5 map-teller` and the Volcanicrab fight (`--base tour`); replays over `shop` and the same fight.
Short scenarios: `title-pages`, `pause-pages`, `shop`, `map-teller`, `leg-15-town-ch5`, `title-newgame-rd` (1000 to 2200 frames).
