// core/nosound.c — a PC without any sound output (none plugged in, the audio service stopped): retail's sound_make() gives up, keeps "no DirectMusic"
// (EN_SOUND_READY 0, which the play functions ask), and dies all the same: the volume functions call its three audio paths without a look.
// Where a path is missing a silent stand-in is put there.
#include <windows.h>
#include "engine.h"
#include "callsite.h"
#include "loader_internal.h"

static ULONG   __stdcall one(void *t) { (void)t; return 1; }
static HRESULT __stdcall no_interface(void *t, const void *iid, void **out) { (void)t; (void)iid; *out = NULL; return E_NOINTERFACE; }
static HRESULT __stdcall no_object(void *t, DWORD a, DWORD b, DWORD c, const void *d, DWORD e, const void *f, void **out) {
    (void)t; (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; if (out) *out = NULL; return E_FAIL;
}
static HRESULT __stdcall activate(void *t, BOOL on) { (void)t; (void)on; return S_OK; }
static HRESULT __stdcall set_volume(void *t, long v, DWORD ms) { (void)t; (void)v; (void)ms; return S_OK; }
static void *const g_vt[] = { (void *)no_interface, (void *)one, (void *)one, (void *)no_object, (void *)activate, (void *)set_volume };   // IDirectMusicAudioPath8
static const void *g_path = g_vt;

static void stand_in(void) {
    static const uint32_t at[3] = EN_AUDIO_PATHS;
    for (int i = 0; i < 3; i++) if (!EN_U32(at[i])) EN_U32(at[i]) = (uint32_t)(uintptr_t)&g_path;
}
static void made(uint32_t *regs, void *u) {
    (void)regs; (void)u;
    stand_in();
    if (!EN_I32(EN_SOUND_READY)) ml_log("[sound] the game found no sound output: it plays silent");
}
void nosound_bringup(void) {
    if (EN_I32(EN_SOUND_READY)) return;
    stand_in();                                    // sound_make() leaves them alone when it gives up early
    uintptr_t s = cs_unique_site(EN_SOUND_MAKE);
    if (s) cs_add_c(s, NULL, made, NULL, 0);
}
