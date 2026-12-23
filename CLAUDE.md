# Chantelise Mod Loader — agent entry point

Native mod loader (`d3d8.dll` proxy + LuaJIT + native mods) for retail **Chantelise ver. 1.16** (Steam 70420). Forked 2026-12-23
from `../recettear-mod-loader` (same EGS engine family); siblings: `../sotes-mod-loader`. Mods: `../chantelise-mods`.

## Session start
1. `git log -n 8 --oneline`, `docs/HANDOFF.md` (state, next, human queue).
2. Engine facts: `../chantelise-foss` is the canonical home and has the WHOLE game ported and documented:
   `docs/engine/README.md` (map), `system.md rendering.md ui.md heroine.md combat.md maps.md events.md actors.md`, `docs/formats/`,
   `src/*.c` (every function, `/* FUN_00xxxxxx */`). Read there before the decompile; reverse nothing that is there. New facts go there.
3. How the loader works: `docs/DESIGN.md`; what differs from Recettear's: `core/UPSTREAM.md`. API: `docs/MOD-FORMAT.md`.

## Rules
- Invariants: `docs/DESIGN.md`. Saves stay vanilla; never ship or commit game data, derived assets or save files.
- Every engine address the C core uses is in `core/engine.h`; Lua uses `mod.sym` names or a commented VA.
- **Drawing changes the game here** (camera, joints bosses are hit on, `rand()`): never call a retail draw function twice in a frame.
- What a mod needs lands as reusable core API (`mod.game.*`, `mod.ui.*`: MOD-FORMAT row + test); the mod keeps policy and numbers.
- Everything a mod changes about play is off by default or clearly a convenience; stock feel stays one switch away.
- LOOK at a picture (`tools/cml shot`) before calling visual work done.
- Runs: `tools/cml up R …` (wine, own prefix, silent); stop only your own (`tools/cml down R`), at most 2 at once per agent.
- Several agents: a git worktree each (`/mnt/ephemeral/chantelise-mod-loader/wt/NAME`, branch NAME), rebased and fast-forwarded into `master`.
- Terse prose. Commit in logical units on master. Published since 2026-12-24 (0.1.0): push / release only on the owner's word.
- Steam Deck: `docs/STEAMDECK.md` + `tools/deck/deck` (`deck shot` first: the owner may be using it).

## Commands
- Build: `nix develop --command make -C core -j6` → `build/d3d8.dll`. Symbols: `python3 tools/symgen.py`.
- `tools/cml up R [--mods a,b] [--save SHA|@fresh] [--movie SCENARIO [--end-at F]] [--cfg k=v …] [--modcfg mod.k=v …]`; `lua R 'expr'`, `shot R OUT.png`,
  `replay R leg-16-palace [--mods …]` (whole recording = retail's end?), `tests/suite.py R` (all Lua tests, all mods), `tests/look.py R 1280x800 DIR` (every screen),
  `tap R "D . A .*60"`, `log R`, `test R tests/lua/x.lua`, `det SCENARIO --mods X` (render-only proof), `down R`. Scenarios = `../chantelise-foss/tests/scenarios`
  (a whole playthrough in legs), saves = `$CHF_EPHE/saves` by sha prefix.
