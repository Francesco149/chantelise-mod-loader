# Mod format and API

The `mod.toml` fields, the Lua `mod.*` table and the native ABI are the Recettear loader's (`../recettear-mod-loader/docs/MOD-FORMAT.md`, API 1.26) where not listed here.
This file lists what exists for Chantelise; a row lands with its test. ✅ = works and tested here.

## mod.game.scene ✅
`id()`, `name()` (title field staff_roll shop world_map pause crawl church), `loading()` (a loader thread runs: no file or texture calls).

## Pads and mod.input ✅ (`tests/pads.sh`)
The loader hands retail every DirectInput pad in the Xbox layout (`core/pads.c`; `padfix = 0` in `cml_loader.cfg` = as retail reads it). Retail takes Rx and Rz past ±900 for
the camera buttons, whatever is bound; on a DualShock those are a trigger resting at −1000 and the stick's vertical: the endless spin. Which pair of axes is the triggers is
seen from their rest (both at the lower end at once), before that guessed (XInput → Rx / Ry is the stick; Z with Rz → Z / Rz). Button numbers are the device's own. Pads
plugged in or out while the game runs are followed (not in lockstep).

| call | what |
|---|---|
| `mod.input.gamepad()` | as Recettear's; without an XInput pad the DirectInput pad used last, same fields, `api` = `"xinput"` / `"dinput"` |
| `mod.input.pads()` | `{[slot] = "name (vid:pid), axes …, right stick on …"}` |
| `mod.input.right_stick(on)` | false: retail does not see the right stick (a mod reads it); keys and bindings stay |
| `mod.input.map(vk, bits \| 0)` | a key or mouse button (1 L, 2 R, 4 M) counts as these `PAD` bits, in the poll itself |
| `mod.input.focused()` | the game's window is in front |
