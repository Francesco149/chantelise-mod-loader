# Chantelise on the Steam Deck, unmodded: baseline

Measured 2026-12-23. Deck LCD (Jupiter), SteamOS 3.9.5, Game Mode, Steam app 70420, `chantelise.exe` 1.16.
Save for all field numbers: `save:f831ca37a6967151` (late game). Brightness 9174/65535 during power runs.
Screenshots and raw data: `/mnt/ephemeral/chantelise-mod-loader/deck-baseline/` (`data/` = JSON / CSV).

## Short answer

- **Speed follows the panel.** 60 Hz = full speed; 50 / 40 / 30 = slow motion.
- **One CPU core is pinned in town and many dungeons.** It is the game's main thread spinning inside Proton's wined3d
  d3d8. Ticks still reach 60 on 40 of 45 maps (all that were measured), so it costs battery and leaves no margin.
- **DXVK d3d8 removes it:** town main thread 100 % -> 26 %, APU 8.6 W -> 4.0 W. Same picture.
- **Music does not loop** (silent pass after every pass; tracks resume mid-way).
- **The opening movie is invisible** (sound only, title frozen).

## Boot

| | |
|---|---|
| Proton | **Proton 11.0** (`proton-11.0-3`, prefix `11.0-100`); no compat tool set for the game or as default |
| Dialogs | Steam's launch chooser on every launch (Play / Config Utility; then "Don't ask again" / "Ask me each time"). No EULA, intro or crash |
| Time to title | 8-9 s from Steam starting the process (first ever start 8 s, later 9 s), chooser wait not counted |
| Window | back buffer 1024x768, window 1032x813. The picture is stretched over the whole window, then gamescope fits it: **1015x800 on the panel** (DRM plane state), 132/133 px bars |
| Aspect | x 0.99, y 1.04: **squashed horizontally ~5 %** |
| Process | RSS 635-710 MB, one game exe |
| Config Utility (`custom.exe`) | runs under Proton, small mouse-style dialog (919x479); pad navigation not tested |

## Speed by refresh (ticks/s; 1 tick = 1 drawn frame, no catch-up)

| panel / limit | title | town | tick gap p50 (ms) |
|---|---|---|---|
| 60 Hz | 60.0 | 60.0 | 16.5 |
| 50 Hz | 49.9 | 49.9 | 19.8 |
| 40 Hz | 40.0 | 40.0 | 25.1 |
| 30 fps limit | 29.9 | 30.0 | 33.2 |

## Places (60 Hz, TDP default, wined3d; standing still unless said)

`main` = CPU % of the game's main thread (100 = one core).

| place | main | ticks/s | note |
|---|---|---|---|
| title | 1-2 | 60 | |
| town (map 0) | 90-100 | 60 | 9 actors |
| plains (map 1, the largest: ~2300 ground materials) | 20-35 | 60 | idle, walking, fighting tutorial slimes: max gap 18 ms |
| maps 3, 7, 9, 23, 24, 32, 40 | 90-100 | 60 | the heaviest measured |
| maps 18, 20 | 77-84 | 60 | |
| maps 5, 6, 8, 10, 11, 44 | 48-66 | 60 | |
| 23 other maps | < 40 | 60 | |

- Not measured: maps 25, 26 (warp failed), 35-37 (event rooms). No live boss fight, no magic confirmed cast.
- Maps were entered with `deck warp`, standing at the entrance; fights further in may be heavier.
- **The ground is not the problem:** the largest map is one of the light ones.
- Longest tick gaps standing / walking: 17-18 ms; rare 32-36 ms (map 23 once, map 40 at 3 W once). None over 50 ms.
- GPU: mostly 200-500 MHz, under 40 % busy (title sometimes ~1040 MHz at 65 %). Not GPU bound anywhere.
- **Loads:** the tick counter stops while the loader runs. Title -> town 1.15 s. Map changes 0.5-5.5 s
  (map 1: 4.1 s, map 9: 4.8-5.5 s, map 28: 4.9 s; most 1-3.5 s). wined3d and DXVK load about alike.

## Power (APU W, 45-60 s averages)

The Deck was plugged in part way through, so these are **on AC: APU power only**. Total battery draw was not measured.

| place | TDP 15 W, 60 Hz | 4 W | 3 W | 15 W, 40 Hz |
|---|---|---|---|---|
| title | 3.5 | 3.65 | 3.7 | 3.4 |
| town | **8.6** (CPU 3.1 GHz) | 4.5 | 3.25 (CPU 1.4 GHz) | **7.8** |
| map 40 | **7.15** | 4.4 | 3.3 | **8.2** |
| town, DXVK | **4.0** | - | 3.3 | 3.6 |
| map 40 / 9, DXVK | 3.7 / 3.9 | - | - | - |

- TDP 4 W and 3 W hold 60 ticks/s in town and map 40 even on wined3d: the spin takes whatever clock it is given.
- 40 Hz saves nothing on wined3d (and slows the game).

## Performance: where the time goes (wined3d)

- Only the game's main thread is hot. `wined3d_cs` 6-15 %, wineserver 2-3 %, DirectSound mixer ~4 %.
- `perf`: 79 % of the main thread's cycles in the kernel (`sched_yield` + `getrusage`, ie. `NtYieldExecution`).
- Stack samples (PE frames) of on-CPU time, map 9: **79 % in `wined3d_cs_mt_finish`** <- `wined3d_resource_map` <-
  `d3d8 DrawIndexedPrimitive` <- `ID3DXMesh::DrawSubset` <- the skinned actor draw (`0x405160` / `0x4054f0`, from
  `actor_model_draw` `0x431ad0`). Town: same chain; game code is under 20 %.
- Why: the skinned models' meshes are `D3DXMESH_SYSTEMMEM` (options `0x110`;
  `D3DXLoadSkinMeshFromXof` ignores its options). Read from memory in town: 39 meshes `0x110`, 20 `0x220` (managed).
  Wine's d3d8 uploads a system-memory buffer at draw time by mapping it, and each map waits for the whole command
  stream, spinning. So every such subset drawn = one full pipeline sync.
- The pacer's `Sleep` (`0x4661a0`) is most of the *sleeping* wall time and almost none of the CPU time.

### DXVK d3d8 test (reverted afterwards)
Proton's `files/lib/wine/dxvk/i386-windows/d3d8.dll` copied into the game folder + in the prefix's `user.reg`
`[Software\\Wine\\AppDefaults\\chantelise.exe\\DllOverrides] "d3d8"="native,builtin"` (no launch options touched).

| | wined3d main % / APU W | DXVK main % / APU W |
|---|---|---|
| town 60 Hz | ~100 / 8.6 | 26 / 4.0 |
| town 40 Hz | 100 / 7.8 | 9 / 3.6 |
| map 40 | 84-100 / 7.15 | 11 / 3.7 |
| map 9 | 98 / - | 13 / 3.9 |

Options for the loader: (a) run on DXVK d3d8 (measured; if the loader is itself `d3d8.dll`, it loads DXVK's copy
behind it); (b) stay on wined3d and clone the skinned meshes to `D3DXMESH_MANAGED` after load (not tried).

## Music (Proton 11.0, sink-monitor recordings cross-correlated with `bgm/*.wav`, corr 0.97-1.00)

| test | result |
|---|---|
| `turi.wav` (20 s), jukebox, 90 s | 20 s music, **20 s silence**, 20 s music, 20 s silence, music |
| switching tracks and back | a track **resumes where it stopped** (stage1 from 12.8 s, water02 from 66.8 s) |
| title after the jukebox | starts at 39.3 s, not at 0 |
| a track never played before | starts at 0 |

## Opening movie

After 66 s idle on the title the 228 s movie starts. Its **sound plays** (corr 1.00), the **panel keeps showing the
title** (gamescope screenshot and DRM scanout), ticks stop. To a player: a frozen title until it ends or A is pressed.
Same with DXVK. Transcoded video is present in the shader cache (`transcoded_video.foz`). The cause was not looked for.
New Game path not checked.

## Controls (worked out from `chante.ini`, the Config Utility's screen and `inputpoll.c`; no pad was driven)

Shipped bindings with Steam Input's Xbox-style pad:

| Deck | does |
|---|---|
| D-pad, left stick (past 50 %) | move |
| A | attack, confirm, talk, open |
| B | jump, cancel |
| X | magic |
| Y | lock on; held: camera behind her |
| LB / RB | turn camera left / right |
| Menu | pause |
| right stick left / right (past 90 %) | turn camera (hard-coded; assumes Wine puts it on `Rx`) |
| View, L3, R3, LT, RT, right stick up / down, back grips | nothing |

Awkward: camera turning is on/off at one fixed speed, the stick needs almost full tilt; triggers unused (LT / RT arrive
as the Z axis, switches 20 / 21, unbound: bindable); no skip / fast-forward beyond holding B or X. Which Steam Input
template the Deck picks for this game, and Wine's real button order, need a check with the real controls.

## Text that names keys

The fairy's tutorial on the plains, the only four lines found in the extracted data:

- "Press Button 1 to swing your sword (keyboard Z)!"
- "Aight, now Button 2 to jump (keyboard X)."
- "Now press Button 3 (keyboard C)!"
- "Hit Button 4 to lock the camera onto an enemy (keyboard V)."

On the Deck: Button 1..4 = A, B, X, Y. The Config Utility also names keys and "P1 Button N". Pictures were not searched.

## Traps met

- Steam's `config.vdf` / `loginusers.vdf` on the Deck hold keys and account data: never print a match raw, mask every value.
- The title's movie (66 s idle) ruins a long title measurement, and the key that stops it then selects the menu row.
  `deck poke 0x9e9f1fc s32 0` before each window of < 60 s.
- `deck warp` needs a finished fade or the game stops ticking (the command sets one). After about 10 warps in one
  process the 160-texture list filled: a mojibake box (`テクスチャーオーバー`, "texture over") and a hung loader.
  Restart every ~5 warps. An artifact of warping between unrelated maps as far as seen.
- The first warp right after a launch can come before the field is loaded.
- The game writes `[config]` into `chante.ini` on a normal quit: back it up.
- `pw-record` started with `nohup` inside ssh records nothing (44-byte file): keep its ssh open.
- Monitor captures are pre-volume but silent when muted: unmute at low volume, mute again after.
- Jukebox track = `deck poke 0x5319d4 s32 N` (index into the id list: 24 = turi, 2 = stage1, 12 = water02).
