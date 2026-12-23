# HANDOFF — state and plan

## State (2026-12-23)
All pieces are built and work together: loader, launcher, five mods ([M] = `../chantelise-mods`: display, guide, modern-camera, qol, wardrobe). Run on wine, Windows 11 and the Steam Deck. **0.1.0 is published** (2026-12-24). Left: the human queue, the open list.

| piece | state | read |
|---|---|---|
| graphics, high refresh, widescreen | done | `GRAPHICS.md` |
| pages, toasts, drawing | done | MOD-FORMAT "mod.ui.native" |
| camera, input | done | [M] `docs/mods/modern-camera.md` |
| wardrobe, quality of life, treasure guide | done | [M] `docs/mods/*.md` |
| Steam Deck; even motion below 60 Hz (piece E: `core/interp.c`, `core/pace.c`) | done | `STEAMDECK.md`, `GRAPHICS.md` "Below 60 Hz" |
| opening movie | done: visible on every system, any button skips it, `opening = auto / stock / off` | `core/movie.h` |
| launcher, release, Windows | done | `launcher/README.md`, `TESTING.md` |
| all of it together | done 2026-12-23: `tests/suite.py`, `tests/look.py`, `cml replay` | `TESTING.md`, `DESIGN.md` "Mods beside each other" |

Where it is installed (the final 0.1.0): Deck, by its launcher (`mkdir /mnt/ephemeral/chantelise-mod-loader/deck.lock` before use, state in `deck-state.txt` beside it); cutestation `C:\cml-play`, shortcut "Chantelise (modded)".
Both carry the published mods (2026-12-24, from the public addresses). A same-version change reaches the Deck only with `mods/` and `cml_installed.json` removed before `--setup` (`--uninstall` without `--purge` keeps them).
Release: [M] `registry.json` is made by `tools/registry/registry.py`, the loader's zip by `tools/release.py`. A published mod that changes needs a higher `version`: the launcher never replaces a file of the same one.

## Open
1. `tests/lua/interp.lua`'s and `even.lua`'s pace checks need 60 ticks/s: on maximus under load llvmpipe is too slow and they are skipped (`tools/win_run.py`, `TESTING.md`).
2. Opening movie on the Deck (natural end and Steam's menu over it: seen on the final build): sound against picture, by ear ~0.1 s apart under Proton; `state().late_ms` is a steady 183 there, 9.5 on Windows, every picture shown. Cause not looked for.
3. Retry on the Aquan, Zephyran and last bosses; the travelling merchant with Shop Details; Practice Mode's nine-row pause list.
4. A second monitor on Windows; the launcher at 150 % on Windows itself.
5. After ~13 places entered by warps alone the game's texture table is full (stock; only test tools get there).

## Human queue (ranked: what holds the release first)
1. **Camera**: good on the Deck, W A S D feels right (owner, 2026-12-23). Left: one locked boss, a DualShock without Steam Input (no spin; plug it in while playing), mouse speed on Windows.
2. **Windows by eye and ear**: "Chantelise (modded)" (borderless, 144 Hz, sound on); true full screen with Alt+Tab.
3. **Deck**: wakes from sleep, 40 Hz is smooth (owner, 2026-12-23). Left: a track's first loop (0.1 s is cut); LB held at the start; unplugged `deck power --secs 300` in town.
4. **Quality of life**: are five beeps right for the alarm (nobody has heard it)? Die to a boss: Yes, then No. A few fights with Stone Order and Automatic Pick-Up on.
5. **Texts and taste**: the guide's hints (nudge, answer), the nine outfits.

## Releases
0.1.0 published 2026-12-24 on the owner's word: https://github.com/Francesco149/chantelise-mod-loader/releases/tag/v0.1.0, mods by tag `<id>-0.1.0`, site https://francesco149.github.io/chantelise-mod-loader/.
The next one:
1. Versions up: the loader's in `core/loader_internal.h` and `launcher/Cargo.toml`; a changed mod's in its `mod.toml`, with notes in [M] `tools/registry/notes.json`. A player's copy is replaced only by a higher version.
2. `tools/release.py`; every test of `TESTING.md` on that commit; push master.
3. [M] tag `<id>-<version>` on the commit with the mod's files, push the tag; `tools/registry/registry.py`, `--check`.
4. `gh release create vX` with the zip with the version in its name, `ChanteliseModLauncher`, `LICENSES.txt` (no second zip: `steamdeck/install.py` takes the first one); `tools/release.py --registry`; commit, push [M].
5. As a player: download every file of the registry and compare, the site, an update on Windows and on the Deck.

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
