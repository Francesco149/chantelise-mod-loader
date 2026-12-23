// core/lockstep.h — deterministic retail on the real exe: rhost's determinism, inside the game process.
//
// `lockstep=1` (cml_loader.cfg) makes the run a pure function of (save, movie, seed), like openrecet's
// rhost (docs/findings/in-process-retail-host.md §2), so two runs — e.g. with and without a mod — can
// be compared state for state (`cml det`):
//   clock    the clock's one call site (0x47be2f, called once per loop tick 0x47be92) returns a
//            virtual ms clock that advances 17 ms per tick call ⇒ every tick call = exactly one sim
//            step + one render (no busy-spin, no real-time dependence).  frame F = the F-th tick call.
//   boundary at the start of tick call F+1 (in the clock hook): RNG seed (F = 0), vclock += 17, the
//            deferred loader workers run to completion, hash / dump of tick F's state.
//   defer    the exe's CreateThread (loader workers 0x45293d / 0x452aab) starts suspended and runs at
//            the next boundary: every load = exactly one frame; deterministic thread ids.
//   vtime    the exe's timeGetTime / QPC / QPF / GetLocalTime / GetSystemTime / GetTimeZoneInformation
//            imports read the frame clock (1000000 + 17·F ms).
//   input    the poll (0x47b73c) is replaced by the movie's mask for tick F (sticky; player 2 = 0);
//            `{"esc": F}` posts ESC during tick F; `{"rngseed": [F, V]}` sets the RNG.  The movie format
//            is openrecet's flat trace (tests/scenarios/*/trace.jsonl), so its scenarios replay here.
//   cpu      the static D3DX's CPUID questions are answered as rhost answers them (MMX-only GenuineIntel): x87 matrix routines,
//            the same bits on every machine and as in the recordings.  cpu=host: as on the player's machine.
//   gate     0x73dfca0 (the WM_ACTIVATE pause flag) is held at 1.
//
// Keys (cml_loader.cfg): lockstep=1  pace=turbo|realtime  seed=19937 (none = keep retail's)
//   movie=PATH (replay)  record=PATH (real devices → a flat trace; use pace=realtime)
//   hash_every=N (log `hash f<F> sem=<16 hex>` every N ticks)  dump_at=F,F,..  end_at=F
//   draw=0 (nothing is drawn, all else as ever: fast; mod.lockstep.draw(true) = from now on it is)
//   trace=1 [watch=VA,VA..] (trace.txt, a line a tick in rhost's format: tools/lockdiff.py finds the first difference)
//   volatile=PATH (dword addresses left out of the semantic hash)
// At end_at: `RESULT frame=F sem=… rng=…` in cml.log (the run keeps going, paused input).
#ifndef CML_LOCKSTEP_H
#define CML_LOCKSTEP_H

#include <stdint.h>
struct lua_State;

void     ls_early(void);                   // main thread, before the device: the processor's answers
int      ls_bringup(void);                 // main thread, bring-up (before the first tick)
int      ls_active(void);
uint32_t ls_frame(void);                   // tick calls so far (lockstep frame)
int      ls_replay_mask(uint16_t *mask);   // input pre: 1 = replaying (mask = the movie's for this tick)
void     ls_record_mask(uint16_t mask);    // input post: the real poll's mask (recording)
void     ls_note_esc(void);                // WndProc saw an ESC keydown (recording)
void     ls_install_lua(struct lua_State *L, int mod_idx);   // mod.lockstep {active, frame, hash, dump, draw}

#endif
