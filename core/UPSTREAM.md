# Upstream provenance

Forked from `../recettear-mod-loader` at **`8af65a5`** (2026-12-23), itself a fork of `../sotes-mod-loader`. Game-agnostic fixes flow both ways by hand;
record each sync here.

Renames in every file: `RML_` → `CML_`, `Rml*` → `Cml*`, `rml_` → `cml_`, `rml.log` → `cml.log`, `rml_loader.cfg` / `rml_mods.cfg` → `cml_*`.

| file | change here |
|---|---|
| `engine.h` | new: every exe address the C core uses (were `#define`s and literals in each file) |
| `callsite.c/h` | + `cs_site_calls(site, target)`: a known site, when the callee has several callers (the clock) |
| `interp.c` | two pacer Sleeps instead of one, checked against the import |
| `lua_host.c` | + each `ffi` type string parsed once (a per-call `ffi.cast` used up the 65536 type ids). Not upstream yet: there only `lua/world.lua:168` casts at each call (rare), but a mod that does per frame hits the same wall |
| `assets.c` | texture table 160; `extract` reads the archive into 32 MB (no size call in this engine) |
| `lua/game.lua`, `world.lua`, `ui.lua`, `store.lua`, `chant_bindings.c` | rewritten for Chantelise |
| `gen/chant_syms.c` | `tools/symgen.py`: the 1,257 function names of the C port instead of a hand-kept list |
