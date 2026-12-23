# Mod format and API

The `mod.toml` fields, the Lua `mod.*` table and the native ABI are the Recettear loader's (`../recettear-mod-loader/docs/MOD-FORMAT.md`, API 1.26) where not listed here.
This file lists what exists for Chantelise; a row lands with its test. ✅ = works and tested here.

## mod.game.scene ✅
`id()`, `name()` (title field staff_roll shop world_map pause crawl church), `loading()` (a loader thread runs: no file or texture calls).
