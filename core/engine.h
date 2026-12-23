// core/engine.h — every address of the game's exe that the C core uses, in one place (Lua bindings: core/lua/*.lua,
// named state: mod.sym from tools/symgen.py).
//
// Chantelise ver. 1.16, Steam EN (link stamp 2011-08-07), ImageBase 0x400000, no relocations: every VA is fixed.  The
// Steam exe (SteamStub) and the unpacked one are the same code.  Names and facts come from ../chantelise-foss (the C
// port of the same exe: docs/engine/*.md, src/*.c), which is the canonical home for engine findings.
#ifndef CML_ENGINE_H
#define CML_ENGINE_H

#include <stdint.h>

#define EN_I32(va) (*(volatile int32_t *)(uintptr_t)(va))
#define EN_U32(va) (*(volatile uint32_t *)(uintptr_t)(va))
#define EN_U16(va) (*(volatile uint16_t *)(uintptr_t)(va))
#define EN_F32(va) (*(volatile float *)(uintptr_t)(va))
#define EN_PTR(va) (*(void *volatile *)(uintptr_t)(va))

// ── image (lockstep dumps / hashes) ──
#define EN_IMAGE_LO     0x400000u
#define EN_IMAGE_HI     0xbe8b000u    // end of .rsrc
#define EN_DATA_LO      0x4de000u     // .data (BSS included) ..
#define EN_DATA_HI      0x9ea28e0u    // .. end of .data1

// ── window, device ──
#define EN_HWND         0x9e6f65cu
#define EN_D3D          0x9e6f698u    // IDirect3D8 *
#define EN_DEVICE       0x9e6f69cu    // IDirect3DDevice8 * (our wrapper)
#define EN_PP           0x9e6dc48u    // D3DPRESENT_PARAMETERS, reused by Reset
#define EN_SCREEN_W     0x52bda0u     // back buffer size: 2D is scaled by w / 640, x and y alike (4:3 assumed)
#define EN_SCREEN_H     0x52bda4u
#define EN_RT_HELD      { 0x9e6e028u, 0x9e6e02cu, 0x9e6e030u, 0x9e6e010u, 0x9e6e014u, 0x9e6e018u }   // 3 render target textures, their surfaces
#define EN_RT_MAKE      0x464ec0u     // int __cdecl (void): makes them (the first at the back buffer's size)
#define EN_WINMODE      0x9b2724cu    // chante.ini winmode: 1 = window, else full screen (R5G6B5: fails on today's Windows)
#define EN_ACTIVE       0x9e6f680u    // 0 = minimised: WinMain waits for messages instead of calling the pacer

// ── the loop: WinMain → pacer 0x4661a0 → app_step 0x466030 (poll, scene_update, audio) → frame_draw ──
#define EN_FRAME_DRAW   0x45a180u     // the whole frame incl. Present; one call site (app_render)
#define EN_SCENE_UPDATE 0x459170u     // one logic tick; one call site (app_step)
#define EN_INPUT_POLL   0x465850u     // devices → held words; one call site (app_step)
#define EN_CLOCK        0x465f30u     // u32 ms (QueryPerformanceCounter, else timeGetTime); 3 call sites
#define EN_CLOCK_SITE   0x465fb0u     // … the one that paces: pace_clock_read(), one call per turn of the loop
#define EN_SLEEP_SITE_A 0x46625du     // the pacer's two `call [Sleep]` (5 ms; 1..4 ms)
#define EN_SLEEP_SITE_B 0x466285u
#define EN_PACE_PREV    0x9e6dffcu    // time of the last tick, ms
#define EN_PACE_LEFT    0x9e6e004u    // thirds of a ms carried into the next tick
#define EN_PACE_MODE    0x9b27620u    // chante.ini fps: 0 / 1 / 2 = 1 / 2 / 3 ticks per drawn frame
#define EN_PACE_NEXT    0x9b27624u    // latched into it at the pacer's start
#define EN_PACE_PERIOD  0x52bdf0u     // u32[3] = 50, 100, 150 thirds of a ms
#define EN_NPACE        3
#define EN_RNG          0x536f60u     // the C runtime's rand() state

// ── state ──
#define EN_SCENE        0x9b27284u    // 0 title, 1 field, 3 staff roll, 6 shop, 8 world map, 9 pause, 10 crawl, 11 church
#define EN_LOADING      0x9dc0fdcu    // a scene / map loader thread runs
#define EN_LOADING2     0x9dc0fe8u    // … an event / menu loader

// ── input: one 10-byte record a player (held, last, pressed, repeat, timer) ──
#define EN_HELD         0x9e6d7f8u    // u16 player 1; player 2 at +10
#define EN_HELD_STRIDE  10
#define EN_DINPUT       0x9e6f6a0u    // IDirectInput8A *
#define EN_PADS         0x9e6f6a8u    // IDirectInputDevice8A *[4]: ours (core/pads.c)
#define EN_NPADS        0x9e6f6b8u
#define EN_JOYFORMAT    0x4d5fb4u     // c_dfDIJoystick2
#define EN_BIND         0x9b27630u    // i16[4 rows][11]: up right down left, buttons 1..7 (chante.ini [option]); rows 0, 1 = player 1
#define EN_BIND_COLS    11
#define EN_BIND_KEYS    39            // values 1..39 = a key
#define EN_DIK          0x52bdc7u     // key number → DirectInput scan code (u8, indexed by the number itself)

// ── camera, matrices ──
#define EN_VIEW         0x9e6dc7cu    // float[16]
#define EN_PROJ         0x9e6dcbcu
#define EN_ROLL         0x539d44u     // the view's roll × 2 (nothing sets it)
#define EN_LOOKAT_RH    0x4815ebu     // static D3DX8, stdcall
#define EN_ROTATION_Z   0x4811fau
#define EN_MULTIPLY     0x4806e0u
#define EN_PERSPECTIVE  0x481733u     // D3DXMatrixPerspectiveFovRH(out, fovy, aspect, zn, zf); 12 call sites, all 4:3
#define EN_MODEL_PROJ   0x4043f0u     // model_projection(): its own 4:3 (an immediate) before the call at 0x40442b; runs on loader threads too
#define EN_MODEL_PROJ_CALL 0x40442bu
#define EN_ON_SCREEN    0x478c80u     // int __cdecl (x, y, z, out[3]): world → 640 × 480; out[2] int, < 0 = in front
#define EN_PROJECT      0x478d70u     // … its inner part, one call site: (out[3], in[3], view); reads EN_PROJ

// ── the 2D batch ──
#define EN_QUADS        0x539d88u     // vertices of 32 bytes: x y z rhw diffuse specular u v
#define EN_NQUADS       1424
#define EN_QUAD_COUNT   0x57c98cu     // vertices in it
#define EN_QUAD_ADD     0x405980u     // __cdecl (to[4], from[4], record, colour)
#define EN_QUAD_WHOLE   0x405bc0u     // … shifted by half a texel
#define EN_QUAD_TURNED  0x407160u     // __cdecl (at[4], uv[4], colour): drawn at once from the batch's start

// ── textures and files ──
#define EN_READ_ASSET   0x45e2e0u     // void __cdecl (int group, int *rec {tex, w, h, group}, const char *name, int w, int h)
#define EN_TEXTURE_LOAD 0x45e4b0u     // void __cdecl (int *rec, const char *name): a model's / the ground's texture
#define EN_TEX_FREE     0x45e260u     // __cdecl (tex): Release + unlink
#define EN_FORMDATA     0x9ab1efcu    // uint8_t *: bmp/chr/formdata.bin as read at boot (which 8x8 tile of a packed sprite sheet goes where)
#define EN_TEX_TABLE    0x9e0cf38u    // the live records; full = a message box
#define EN_NTEX_TABLE   160
#define EN_D3DX_TEXMEM  0x49459bu     // D3DXCreateTextureFromFileInMemoryEx, static D3DX8, stdcall, 15 args
#define EN_DX_MATH      0x533518u     // which matrix routines the static D3DX took: 0xffff not yet, 0 x87, 1 3DNow!, 2 SSE2, 3 SSE
#define EN_DX_MATH_INIT 0x494886u     // int __stdcall (1): chooses them once
#define EN_ARCHIVE_READ 0x430070u     // int __cdecl (name, buf): unpacked bytes, 0 = not in the archive

// ── sound ──
#define EN_SOUND_READY  0x9e9f1a8u    // DirectMusic is up, the segments are loaded
#define EN_SOUND_MAKE   0x47b2d0u     // int __cdecl (void): DirectMusic, the paths, all segments
#define EN_AUDIO_PATHS  { 0x9e9f1b4u, 0x9e9f1b8u, 0x9e9f1bcu }   // IDirectMusicAudioPath8 *: music, sounds, voices
#define EN_BGM_SEGS     0x9e9f018u    // IDirectMusicSegment8 *[27]
#define EN_BGM_NAMES    0x5316c8u     // const char *[27] ("bgm/title.wav" …)
#define EN_NBGM         27

#endif
