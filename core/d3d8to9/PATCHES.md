# d3d8to9 — vendored

Upstream: https://github.com/crosire/d3d8to9 at `3017d01f15d6f6918886fa2bcaea869cf8987341` (2026-11-21), BSD-2
(`LICENSE.md`). `source/*` copied flat. Built with `D3D8TO9NOLOG` (no `d3d8.log`).

Local patches (keep this list exact; re-apply on a sync):

| file | change |
|---|---|
| `d3d8to9.cpp` | `ValidatePixelShader` / `ValidateVertexShader` / `DebugSetMute` / `Direct3DCreate8` removed; new `extern "C" IDirect3D8 *d3d8to9_create(IDirect3D9 *)` — takes the loader's D3D9 shim, loads `d3dx9_43.dll` lazily with no MessageBox / browser launch ; `extern "C" int d3d8to9_have_d3dx(void)` (logged by the loader) |
| `d3d8to9.hpp`, `d3d8to9_texture.cpp`, `d3d8to9_surface.cpp`, `d3d8to9_vertex_buffer.cpp`, `d3d8to9_index_buffer.cpp` | `cml_res_lock(ProxyInterface, is_surface)` at the top of `Direct3DTexture8::LockRect`, `Direct3DSurface8::LockRect`, `Direct3DVertexBuffer8::Lock`, `Direct3DIndexBuffer8::Lock` unless `D3DLOCK_READONLY` (S10: the frame recorder learns a held resource is being rewritten) |
| `d3d8to9_device.cpp`, `cml_vs_direct.cpp/.hpp` (new) | `CreateVertexShader`: vs_1_0 / vs_1_1 are translated token by token, **without `d3dx9_43.dll`**: `dcl_*` from the vertex declaration, the declaration's constants as `def`, each named temp / colour / texcoord register first set to c0 (as the text path does), write mask `.xyz` / `.xy` on `m4x3 m3x3` / `m3x2` (Microsoft's runtime refuses the full mask; wine does not check). The text path stays for what needs its rewrites (oFog / oPts, `m*x*` onto its own source, a partial oPos) |
| `d3d8to9.cpp` | `d3d8to9_options(no_d3dx, text)`: test switches of `cml_loader.cfg` (`d3dx=0` never loads the DLL, `vs=text` takes the text path) |

**What needs `d3dx9_43.dll` now: nothing in this game.** Left users: the text path above, `CreatePixelShader` (the exe makes none), `CopyRects` into
system memory (the exe never calls it; the loader's own screenshots read back through D3D9). Checked: the 8 shaders of Chantelise pass Microsoft's validator and
`CreateVertexShader` on Windows (2026-12-23), and are token for token what Microsoft's `d3dx9_43.dll` assembles from the text path's source. Upstream's text path never worked for them: `d3d8to9_device.cpp` gained `[a0]` → `[a0.x]` (error X2007 without it, so no boss was drawn, DLL or not).
