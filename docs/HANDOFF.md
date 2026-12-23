# HANDOFF — state and plan

## State (2026-12-23)
All pieces are built and work together: loader, launcher, five mods ([M] = `../chantelise-mods`: display, guide, modern-camera, qol, wardrobe). Run on wine, Windows 11 and the Steam Deck. Nothing is published.
**Left before a release:** the human queue, the open list, the owner's word.

| piece | state | read |
|---|---|---|
| graphics, high refresh, widescreen | done | `GRAPHICS.md` |
| pages, toasts, drawing | done | MOD-FORMAT "mod.ui.native" |
| camera, input | done | [M] `docs/mods/modern-camera.md` |
| wardrobe, quality of life, treasure guide | done | [M] `docs/mods/*.md` |
| Steam Deck; even motion below 60 Hz (piece E: `core/interp.c`, `core/pace.c`) | done; E running | `STEAMDECK.md` |
| opening movie | done: visible on every system, any button skips it, `opening = auto / stock / off` | `core/movie.h` |
| launcher, release, Windows | done | `launcher/README.md`, `TESTING.md` |
| all of it together | done 2026-12-23: `tests/suite.py`, `tests/look.py`, `cml replay` | `TESTING.md`, `DESIGN.md` "Mods beside each other" |

Where it is installed: Deck (test build; `mkdir /mnt/ephemeral/chantelise-mod-loader/deck.lock` before use, state in `deck-state.txt` beside it); cutestation `C:\cml-play`, shortcut "Chantelise (modded)".
Release: [M] `registry.json` is made by `tools/registry/registry.py`, the loader's zip by `tools/release.py`; the Deck's Update finds nothing until the mods repo is public.

## Open
1. No sound output at all: the game dies at its start (`0x47b77e`), also stock. A guard in the loader would help such players.
2. `tests/lua/interp.lua`'s pace checks need a real GPU (`tools/win_run.py`); on maximus llvmpipe is too slow and they are skipped.
3. Opening movie: its natural end on the Deck; Steam's menu opened over it; under Proton the picture leads the sound by ~0.1 s.
4. Retry on the Aquan, Zephyran and last bosses; the travelling merchant with Shop Details; Practice Mode's nine-row pause list.
5. A second monitor on Windows; the launcher at 150 % on Windows itself.
6. After ~13 places entered by warps alone the game's texture table is full (stock; only test tools get there).

## Human queue (ranked: what holds the release first)
1. **Camera by hand** on a real pad and mouse: stick and mouse speed, one locked boss, a DualShock without Steam Input (no spin; plug it in while playing). Is "Follow Her" wanted on by default? "Triggers" (L2 lock on, R2 magic) too?
2. **Windows by eye and ear**: "Chantelise (modded)" (borderless, 144 Hz, sound on); true full screen with Alt+Tab.
3. **Deck by hand**: sleep and wake in a map; feel of sticks and right pad; ten minutes at 40 Hz; a track's first loop (0.1 s is cut); LB held at the start; unplugged `deck power --secs 300` in town.
4. **Quality of life**: are five beeps right for the alarm (nobody has heard it)? Die to a boss: Yes, then No. A few fights with Stone Order and Automatic Pick-Up on.
5. **Texts and taste**: the guide's hints (nudge, answer), the nine outfits.

## How a piece is worked
- Own worktree: `git worktree add /mnt/ephemeral/chantelise-mod-loader/wt/NAME -b NAME master`; build there (first build compiles LuaJIT, 1 min). Run names start with
  your piece's letter; at most 2 runs at once, stop yours. Mods repo: `../chantelise-mods` on master, commit only your own paths (`git commit -- PATHS`); loader API first, then the mod that calls it, with its `[loader] api`.
- `mod.game.*` builders are registered in `core/chant_bindings.c`; every API has a row in `docs/MOD-FORMAT.md`, a test in `tests/lua/`, a line in `tests/suite.py`.
- The Recettear counterpart (`../recettear-mod-loader`, `../recettear-mods`) is the model and the API to keep where it makes sense.
- Done = committed, rebased on `master`, `make` + `tests/suite.py` pass, fast-forward merged (`git -C /opt/src/chantelise-mod-loader merge --ff-only NAME`), worktree removed.
- Other agents share the machine. No tool call or idle wait over ~4 min; long jobs detached (`/opt/src/work/tools/job run -- …`, `job wait ID`).

## Decisions
- Most wanted by players, in order ([M] `docs/research/community.md`): camera; pads that spin the camera; mouse; full screen crash; defeat = back to town; money grind; unexplained rules and chest riddles; lock-on and depth.
- Conveniences on, anything that touches balance off, preset "Stock" = nothing changed.
