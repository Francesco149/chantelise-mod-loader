// core/input.h — the input layer: WndProc subclass (mouse, raw keys) + the pad-mask filter.
//
// Retail input = DirectInput 8 keyboard + ≤4 pads, polled by 0x465850 into the held word 0x9e6d7f8 (u16, player 2 at
// +10), cleared at each poll's start; scene_update derives the edges (+4 pressed, +6 auto-repeat) from it
// (chantelise-foss docs/engine/system.md "Input").  No mouse.  The loader:
//   - subclasses the WndProc (hwnd 0x9e6f65c) for mouse move/buttons/wheel, raw mouse deltas while
//     captured, and per-frame key state for keys the game ignores;  `keepactive=1` (cml_loader.cfg)
//     hides deactivation so the game never pauses its loop;
//   - runs a pad filter on the poll's call site (post): real = the poll's mask; then
//     mask = (real & ~consume) | inject.  consume/inject are ONE-SHOT: they apply to the next poll
//     and reset, so a mod re-asserts them every tick it wants them (deterministic under lockstep).
//
// Lua `mod.input`:
//   key(vk) -> down?            pressed(vk) -> went down since the last frame
//   mouse() -> {x, y, dx, dy, buttons (1 L, 2 R, 4 M), wheel}   (dx/dy/wheel = this frame's)
//   capture(on)                 hide + confine the cursor, deltas from raw input
//   pad() -> real mask (last poll, pre-filter)     mask() -> the filtered mask the game got
//   consume(bits)  inject(bits) (next poll only)   PAD = { R=1, L=2, U=4, D=8, A=0x10, … }
//   gamepad() -> nil | {lx, ly, rx, ry, lt, rt, buttons, pressed, slot}  (XInput, API 1.18)   XPAD = { A=0x1000, … }
//   map(vk, bits | 0)   a key or mouse button (1 L, 2 R, 4 M) works as these pad bits, in the poll itself (no tick lost)
//   right_stick(on)     false = retail's own digital camera turning from the right stick is off (bindings stay)
//   focused()           the game's window is in front
//   block(vk, on)  while that key is down, the bits retail's own bindings give it are cut at the same poll
#ifndef CML_INPUT_H
#define CML_INPUT_H

#include <stdint.h>
struct lua_State;

int  input_bringup(void);              // main thread, after the window exists: subclass + filter site
void input_frame_begin(void);          // the poll's post (once per game input tick): latch edges / deltas / wheel
void input_install_lua(struct lua_State *L);
void input_push_lua(struct lua_State *L);

uint16_t input_real_mask(void);
void     input_consume(uint16_t bits);
void     input_inject(uint16_t bits);
uintptr_t input_site(void);            // the poll's call site (lockstep replaces the poll there)
void *input_hwnd(void);

#endif
