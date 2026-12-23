# Chantelise on the Steam Deck

## For players

**Install.** Desktop Mode: download `ChanteliseModLauncher`, double-click it, *Install Chantelise Mods*, return to Gaming Mode. **Chantelise Mods** is then in your
library (Non-Steam): it plays with or without mods, switches mods, holds the settings, updates, and uninstalls (the game as Steam installed it; saves stay).
If the game has never run on this Deck, start it once from Steam first. Started from its own tile, the game asks "Play / Config Utility" each time: Steam's question, tick
"Don't ask again" there; from *Chantelise Mods* it does not come up. Hold L1 while the game starts for one run without mods.

**What is better**

| | without | with the loader |
|---|---|---|
| speed at 40 / 50 Hz or a 30 fps limit | slow motion (40 Hz = two thirds) | full speed, even movement |
| picture | squashed, black sides | the whole 1280x800, more to see at the sides |
| battery: chip power in town | 8.6 W | 4.1 W |
| music | silent every second pass, tracks resume in the middle | loops, starts from the start |
| changing places | up to 5 s | 0.2 to 2 s |
| right stick | turns only, one speed, at full tilt | free camera |

**Settings worth changing**
- Longest battery: Quick Access, TDP limit **3 W** (town, forest and mines keep full speed; 4 W saves next to nothing over no limit). 40 Hz alone saves 0.2 to 0.4 W: the game still thinks 60 times a second.
- 60 Hz is the smoothest. At 40, 45 and 50 Hz movement is even too (*Even motion below 60 Hz* in the loader's settings, on), with fewer pictures.
- Render Scale 2x (Options, Display Settings): calmer edges, more power. Not measured here.

**Buttons** (Steam's own layout, "Gamepad with Camera Controls"; nothing to set)

| Deck | does |
|---|---|
| left stick, D-pad, left pad | walk |
| A / B / X / Y | attack, confirm / jump, cancel / magic / lock on, held: camera behind her |
| L1 / R1 | turn the camera |
| right stick, right pad | camera (Modern Camera); pressed in and moved up / down: distance |
| Menu | pause |
| View | Treasure Guide's hint |
| L3 | free (Quality of Life can put "first stone to the back" there) |
| L2, R2, back grips | free |

## For developers

Before: [STEAMDECK-baseline.md](STEAMDECK-baseline.md). Workflow, traps, power knobs, Proton facts for any game: `../recettear-mod-loader/docs/STEAMDECK.md` part 1.
Measured 2026-12-23: Deck LCD, SteamOS 3.9.5, Game Mode, Proton 11.0-3, on AC (APU power only), the same save and places as the baseline, all five mods on, installed by the launcher.

### Before and after
| place | setting | ticks/s | shown | main % | APU W | baseline: ticks/s, main %, APU W |
|---|---|---|---|---|---|---|
| title | 60 Hz | 60.0 | 60 | 3 | 3.9 | 60, 2, 3.5 |
| | 60 Hz, 4 W | 60.0 | 60 | 3 | 3.6 | 60, 2, 3.65 |
| | 40 Hz | 59.8 | 39 | 13 | 3.5 | **40**, <1, 3.4 |
| town | 60 Hz | 60.0 | 60 | 25 | **4.1** | 60, 90 to 100, **8.6** |
| | 60 Hz, 4 W | 60.1 | 60 | 25 | 3.9 | 60, -, 4.5 |
| | 60 Hz, 3 W | 60.0 | 59 | 26 | 3.1 | 60, -, 3.25 |
| | 50 Hz | 60.0 | 50 | 25 | 4.1 | **50**, -, - |
| | 40 Hz | 60.0 | 40 | 21 | 3.8 | **40**, 100, 7.8 |
| | 40 Hz, 4 W | 59.9 | 40 | 22 | 3.8 | - |
| | 30 fps limit | 60.0 | 30 | 26 | 4.0 | **30**, -, - |
| map 40 | 60 Hz | 60.0 | 60 | 28 | **4.3** | 60, 84 to 100, **7.15** |
| | 60 Hz, 4 W / 3 W | 60.0 | 60 | 25 / 41 | 4.2 / 3.3 | 60, -, 4.4 / 3.3 |
| | 40 Hz | 60.0 | 40 | 24 | 4.0 | -, -, 8.2 |
| map 9 | 60 Hz | 60.0 | 60 | 27 | **4.2** | 60, 98, - |
| | 60 Hz, 4 W / 3 W | 60.0 | 60 | 27 / 43 | 4.1 / 3.3 | - |
| | 40 Hz | 59.7 | 40 | 28 | 4.0 | - |

Longest tick gap standing still: 17 to 21 ms, once 38 ms (map 9, 40 Hz). Repeats of the same setting differ by up to 0.4 W. DXVK's d3d8 without the loader was 4.0 W in town, 3.7 W on map 40, 3.9 W on map 9:
the loader and five mods cost 0.1 to 0.6 W. TDP 15 W unless said.

`main` = CPU % of the game's main thread. "Shown" = frames that reach the panel.

### Even motion (2026-12-23, `even=0` / `even=1` by turns, three times each, 40 s; TDP 15 W, 40 Hz)
| place | APU W off / on | main % | GPU busy % |
|---|---|---|---|
| town | 3.88 / 3.85 (3.86 to 3.90 / 3.72 to 3.98) | 22.4 / 24.7 | 9.8 / 7.7 |
| map 40 | 3.90 / 3.90 (3.75 to 4.03 / 3.82 to 4.00) | 23.5 / 26.0 | 10.6 / 7.1 |

No difference in power: recording and a replay (0.55 ms) cost the main thread 2 to 3 %, the 20 pictures a second not drawn give it back on the GPU. So it is on by default.
Game time between shown pictures, from the loader, 150 pictures each:

| | off | on |
|---|---|---|
| 30 Hz | 2.00 | 2.00 |
| 40 Hz | 1.00 to 2.00, uneven 0.67 | 1.50, 0.000 (also turning and running) |
| 45 Hz | 1.00 to 2.00, 0.50 | 1.33, 0.000 |
| 50 Hz | 1.00 to 2.00, 0.34 | 1.20, 0.001 |

60 ticks a second in all of them. `tests/lua/even.lua` passes there (cap found, off and on, device reset). The ten ticks of the probe every two minutes are still a hitch.

### Causes and fixes
| problem | cause | fix |
|---|---|---|
| a core pinned, 8.6 W | wined3d's d3d8 waits for its command stream at every skinned subset | `backend=d3d9`: Proton's d3d9 is DXVK |
| slow motion under 60 Hz | gamescope holds each Present until the panel's next refresh; one tick a Present, no catch-up | `core/pace.c`: only the last tick before each refresh is shown |
| a hitch every 8 s at 40 Hz (ours, inherited) | the probe for a faster display presents ten ticks in a row, each held 25 ms | it runs only when the Presents behave differently, once after a new cap, else every 2 min. It finds slower displays too |
| map 9 loads in 0.2 s or in 3.4 s | DXVK holds the device lock while a Present waits for the refresh; the loader thread spins on it (perf: 95 % of its time) and starves, depending on where the tick falls | while a loader runs, a Present that waited is followed by three times as long without one |
| music | wine's dmime: segments of length 1, a repeat that lands on a playing buffer is lost, buffers resume | `core/bgmloop.c` (as in Recettear) |
| Steam's launch chooser from our launcher | `steam://rungameid/ID` asks | `steam://launch/ID/default` does not, and leaves the player's choice for the tile alone. Right after a killed game Steam can ignore it: start again |

### Loads (first visit in a process; the loader flag, `deck ticks`)
| | baseline | loader before the fix | after |
|---|---|---|---|
| map 9 | 4.8 to 5.5 s | 0.2 to 3.5 s, by chance | 0.2 s |
| map 1 | 4.1 s | 0.6 to 2.2 s | 0.3 s |
| map 28 | 4.9 s | 2.2 to 3.8 s | 2.1 s |

The page cache makes no difference. The baseline's times were wined3d's. Map 28's 2 s were not looked into.

### Music (recorded from a null sink, nothing from the speakers)
`turi.wav` (20.02 s) four times in a row, junctions at 19.92 s, then 20.02 s each: the first loop loses the track's last 0.1 s, the longest near-silence at a junction is 10 ms.
stage1, water02, stage1 again: each starts at 0. `[bgmloop]` in `cml.log` counts the restarts.

### Small numbers
- Modern Camera's wall ray in the largest place (map 1): 4 us, four a frame.
- Wardrobe, first load with a preset on: Elise's sheet 146 ms, Chante's 15 + 13 ms, once at the start of the game; the pause picture 91 ms beside the game.
- A fight on map 9 with the camera turning: 60.0 ticks/s at 60 Hz (longest gap 18 ms), 60.0 at 40 Hz and 4 W (21 ms).

### Saving
Proven 2026-12-24 with the published 0.1.0 and with *Play stock*: the pause menu's *Save* writes `save.dat` beside the exe and the slot loads after a restart. A new game refuses it ("Cannot save here.") until the first town visit, so a session that ends in the first lessons leaves no file (`deck warp 0` from there gets to town). Quality of Life backs up the version *before* each save: no `cml_saves` after the very first.

### Controls as Steam delivers them
The Deck's controls get Steam's template `controller_neptune_gamepad_fps.vdf` (`~/.local/share/Steam/logs/console_log.txt`, "Loaded Config"), an outside Xbox pad
`controller_xbox360_gamepad_joystick.vdf`. Both reach the game as Steam's virtual pad (28de:11ff): XInput, and DirectInput with Z = both triggers, Rx / Ry = right stick. The right trackpad acts as the right stick,
the left one as the D-pad, back grips are unbound. Every button, both sticks and both triggers (analogue) were pressed on a virtual pad and read back in the game: no clash between the mods' defaults.
A clash can be made by choosing the same stick click for the guide's hint and the stone order; R3 is also the camera's distance.

Proposal, not built: L2 = lock on, R2 = magic as a second place for Y and X, so that the thumb can stay on the right stick; an option in Modern Camera, off by default. Until then a player can put
Y / X on the back grips in Steam's own layout editor.

### Measure again
```
mkdir /mnt/ephemeral/chantelise-mod-loader/deck.lock          # the Deck is shared; look at `deck shot` first
tools/release.py                                              # under cap-run.sh
tools/deck/serve_mods.py                                      # the mods repo's HEAD as a registry on the LAN; run detached
scp build/dist/ChanteliseModLauncher deck@steamdeck:Downloads/
tools/deck/deck sh '~/Downloads/ChanteliseModLauncher --setup --registry http://IP:8778/registry.json'   # --uninstall [--purge]
echo devserver=47700 >> cml_loader.cfg                        # on the Deck: `deck lua`, pacing numbers
tools/deck/deck launch; tools/deck/deck pad A wait:1500 A     # title, town
tools/deck/measure.py out.jsonl town,40,9 --at 15:60 4:60 15:40
tools/deck/music.py record 108 a.wav; tools/deck/music.py name a.wav
tools/deck/deck lua 'return mod.gfx.pace_trace(150)'          # P = shown, the block in ms
```
- `--setup --registry` is remembered in `~/.config/chantelise-mod-loader/launcher.json` (`sources`): put the default back, or the launcher asks the test server for updates.
- The first load of a map in a process is the honest one; `deck warp 0` from another map hangs its own wait.
- `gamescopectl screenshot` (`deck shot`) holds the game's picture only, not Steam's menus over it. The panel itself: `ssh root@steamdeck 'ffmpeg -f kmsgrab -i - -vf hwmap=derive_device=vaapi,hwdownload,format=bgr0 -frames:v 1 -y /tmp/x.png'`.
- With no input for some minutes Steam's screensaver shows old screenshots (they look like a game being played; no game process, `GAMESCOPE_FOCUSED_APP` 769).
- `deck pad` = an external Xbox pad to Steam: `deck pad stop` when done. The real controls use the other template. After minutes without input its first press was lost twice: look at a `deck shot` before
  a chain of presses. On Steam's chooser, two presses of A store "Don't ask again" (`DefaultLaunchOption` in `localconfig.vdf`): that is the owner's setting.
- The shortcut shows after Steam restarts (`steam -shutdown` in Game Mode: the session starts it again, and may install a waiting client update).

### Open
- On the OLED Deck's 90 Hz `fps=auto` should do it: not tried, no such Deck here.
- Map 28's 2 s load. Sleep and wake, the real sticks and grips, battery draw unplugged, a docked screen: human queue in HANDOFF.
