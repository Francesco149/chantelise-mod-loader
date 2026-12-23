// core/pace.h — handheld pacing (Steam Deck): the game keeps its speed on a display slower than 60 Hz, and the
// loop stops busy-waiting.  Backend d3d9 only (the game draws into the shim's own target).
//
// Why: retail presents once per tick and its loop has no catch-up (leftover = delta % tick), so a Present that
// blocks for a whole refresh slows the game itself.  gamescope (SteamOS Game Mode) throttles a game's presents to
// the panel refresh AND to Steam's frame limiter, whatever the game's vsync: measured on a Deck LCD, vanilla
// Recettear ticks 39.5/s at 40 Hz, 49.9/s at 50 Hz, 31/s under a 30 fps limit (docs/STEAMDECK.md).
//
// Low-refresh cap: when the display takes fewer than 60 frames a second, only the last tick before each vblank is
// presented and the others' Presents are swallowed (the frame was drawn into the shim's game target; nothing in game
// memory changes; with even motion it was not even drawn, and the picture shown is one between two ticks: interp.h).  That Present blocks less than a tick, which retail's leftover absorbs: the sim stays at 60.
// Other changes of the display are found by a probe (a burst of Presents on every tick) when the Presents behave differently.
// While a loader thread runs, a Present that waited is followed by a pause (pace.c "loader threads against the vsync wait"):
// maps load up to ten times faster.
// Retail's loop also busy-spins the last ~3.3 ms of every tick (openrecet winmain-and-bootstrap.md §adaptive
// sleep); powersave sleeps that out at the clock site instead (Sleep is ~0.1 ms precise under Wine).
//
// cml_loader.cfg:
//   pace = auto | off | N      auto (default) = measure the display from the Presents' return times (a blocking
//                              Present returns on a vblank: the shortest return interval = one refresh) and cap to
//                              it below 58 Hz; uncap when the Presents stop blocking; N (20..59) = always cap to N;
//                              off = retail
//   powersave = auto | on | off   auto (default) = on under Wine / Proton (precise Sleep), off on Windows
//
// Lua (mod.gfx):
//   pace() -> { mode, cap, fixed, ticks, presents, block_ms, display_hz, period, caps, uncaps, skipped, powersave, slept_ms }
//   pace_set{ pace = "auto"|"off"|N, powersave = bool }
#ifndef CML_PACE_H
#define CML_PACE_H

#ifdef __cplusplus
extern "C" {
#endif

void pace_bringup(void);              // gfx bring-up (backend d3d9): read the cfg
void pace_device(int up);             // the shim device exists (1) / is gone (0): hooks the clock site once
int  pace_skip_present(void);         // the game's Present (after interp): 1 = don't show this tick's frame
double pace_moment(void);             // the refresh the picture let through is for (QPC ms); 0 = shown at once, no refresh in mind
void pace_present_done(double ms);    // a real Present of the game's frame took ms (the block)
int  pace_capped(void);               // the cap in effect (0 = none)

struct lua_State;
void pace_push_lua(struct lua_State *L);   // adds pace / pace_set to the table on top

#ifdef __cplusplus
}
#endif

#endif
