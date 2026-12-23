// core/lockstep.c — deterministic retail on the real exe.  See lockstep.h.
#include "lockstep.h"
#include "engine.h"
#include "callsite.h"
#include "config.h"
#include "input.h"
#include "d3d9_shim.h"
#include "mem.h"
#include "loader_internal.h"

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"


static int      g_on, g_turbo, g_has_seed, g_ended;
static uint32_t g_seed = 19937, g_frame, g_vclock, g_hash_every, g_end_at;
static uint32_t g_dump_at[16]; static int g_ndump;
static LARGE_INTEGER g_qf, g_t0;
static char     g_rundir_dump[MAX_PATH];

int      ls_active(void) { return g_on; }
uint32_t ls_frame(void)  { return g_frame; }

// ── IAT patch (the exe's own imports only; our DLL and system DLLs keep the real functions) ──
static void *iat_patch(const char *name, void *fn) {
    uint8_t *base = (uint8_t *)GetModuleHandleA(NULL);
    IMAGE_NT_HEADERS32 *nt = (IMAGE_NT_HEADERS32 *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_DATA_DIRECTORY dd = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dd.VirtualAddress) return NULL;
    for (IMAGE_IMPORT_DESCRIPTOR *d = (IMAGE_IMPORT_DESCRIPTOR *)(base + dd.VirtualAddress); d->Name; d++) {
        if (!d->OriginalFirstThunk) continue;
        IMAGE_THUNK_DATA32 *names = (IMAGE_THUNK_DATA32 *)(base + d->OriginalFirstThunk);
        IMAGE_THUNK_DATA32 *iat   = (IMAGE_THUNK_DATA32 *)(base + d->FirstThunk);
        for (; names->u1.AddressOfData; names++, iat++) {
            if (names->u1.Ordinal & IMAGE_ORDINAL_FLAG32) continue;
            IMAGE_IMPORT_BY_NAME *ibn = (IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData);
            if (strcmp((const char *)ibn->Name, name)) continue;
            void *orig = (void *)(uintptr_t)iat->u1.Function;
            DWORD old;
            VirtualProtect(&iat->u1.Function, 4, PAGE_READWRITE, &old);
            iat->u1.Function = (DWORD)(uintptr_t)fn;
            VirtualProtect(&iat->u1.Function, 4, old, &old);
            return orig;
        }
    }
    return NULL;
}

// ── virtual time ─────────────────────────────────────────────────────────────
static DWORD v_ms(void) { return 1000000u + g_frame * 17u; }
static DWORD WINAPI my_timeGetTime(void) { return v_ms(); }
static DWORD WINAPI my_GetTickCount(void) { return v_ms(); }
static BOOL  WINAPI my_QPC(LARGE_INTEGER *p) { p->QuadPart = (LONGLONG)v_ms() * 1000; return TRUE; }
static BOOL  WINAPI my_QPF(LARGE_INTEGER *p) { p->QuadPart = 1000000; return TRUE; }
static void  WINAPI my_GetLocalTime(SYSTEMTIME *t) {
    memset(t, 0, sizeof *t); t->wYear = 2010; t->wMonth = 1; t->wDay = 1; t->wHour = 12;
    t->wSecond = (WORD)((v_ms() / 1000) % 60); t->wMinute = (WORD)((v_ms() / 60000) % 60);
}
static void  WINAPI my_GetSystemTime(SYSTEMTIME *t) { my_GetLocalTime(t); }
static DWORD WINAPI my_GetTimeZoneInformation(TIME_ZONE_INFORMATION *z) { memset(z, 0, sizeof *z); return TIME_ZONE_ID_UNKNOWN; }

// ── deferred loader workers ──────────────────────────────────────────────────
static struct { HANDLE h; uint32_t fn, frame; } g_def[32]; static int g_ndef;
static long g_threads;
typedef HANDLE (WINAPI *create_thread_t)(LPSECURITY_ATTRIBUTES, SIZE_T, LPTHREAD_START_ROUTINE, LPVOID, DWORD, LPDWORD);
static create_thread_t real_CreateThread;
static HANDLE WINAPI my_CreateThread(LPSECURITY_ATTRIBUTES sa, SIZE_T st, LPTHREAD_START_ROUTINE fn, LPVOID arg, DWORD fl, LPDWORD tid) {
    long n = InterlockedIncrement(&g_threads);
    if (g_ndef >= 32) { ml_log("[lockstep] >32 pending workers — running f%u's undeferred", g_frame); return real_CreateThread(sa, st, fn, arg, fl, tid); }
    DWORD real_tid;
    HANDLE h = real_CreateThread(sa, st, fn, arg, fl | CREATE_SUSPENDED, &real_tid);
    if (!h) return h;
    if (tid) *tid = 0x1000 + (DWORD)n;     // deterministic id seen by the game
    HANDLE dup;
    DuplicateHandle(GetCurrentProcess(), h, GetCurrentProcess(), &dup, 0, FALSE, DUPLICATE_SAME_ACCESS);
    g_def[g_ndef].h = dup; g_def[g_ndef].fn = (uint32_t)(uintptr_t)fn; g_def[g_ndef].frame = g_frame; g_ndef++;
    return h;
}
static void run_deferred(void) {
    for (int i = 0; i < g_ndef; i++) {
        ResumeThread(g_def[i].h);
        DWORD r = WaitForSingleObject(g_def[i].h, 120000);
        if (r != WAIT_OBJECT_0) ml_log("[lockstep] worker %08x (f%u) did not finish (wait=%lu)", g_def[i].fn, g_def[i].frame, r);
        CloseHandle(g_def[i].h);
    }
    g_ndef = 0;
}

// ── state hash / dumps ───────────────────────────────────────────────────────
static uint32_t *g_vol; static int g_nvol;
static int cmp_u32(const void *a, const void *b) { uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b; return x < y ? -1 : x > y; }
static void load_volatile(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { ml_log("[lockstep] volatile %s: not found", path); return; }
    int cap = 1024; g_vol = (uint32_t *)malloc(cap * 4);
    char line[128];
    while (fgets(line, sizeof line, f)) {
        if (line[0] == '#' || line[0] == '\n') continue;
        if (g_nvol == cap) { cap *= 2; g_vol = (uint32_t *)realloc(g_vol, cap * 4); }
        g_vol[g_nvol++] = (uint32_t)strtoul(line, NULL, 16) & ~3u;
    }
    fclose(f);
    qsort(g_vol, g_nvol, 4, cmp_u32);
    ml_log("[lockstep] volatile: %d address(es) masked", g_nvol);
}
uint64_t ls_state_hash(void) {
    uint64_t h = 1469598103934665603ull;
    int vi = 0;
    for (uint32_t a = EN_DATA_LO; a < (EN_DATA_HI & ~3u); a += 4) {
        uint32_t v = *(const uint32_t *)(uintptr_t)a;
        while (vi < g_nvol && g_vol[vi] < a) vi++;
        if (vi < g_nvol && g_vol[vi] == a) v = 0x9e3779b9u;
        h ^= v; h *= 1099511628211ull;
    }
    return h;
}
// pages (1 bit / 4 KB of the 4 GB space) of every mapping that is not the exe image: a dword diff whose two
// values both point into such pages is a pointer (heap / COM / DLL), not game state (cml det classifies)
static uint8_t g_ext[1u << 17];
static void build_ext_map(void) {
    memset(g_ext, 0, sizeof g_ext);
    uint32_t a = 0x10000, img_lo = EN_IMAGE_LO, img_hi = EN_IMAGE_HI;
    for (;;) {
        MEMORY_BASIC_INFORMATION mi;
        if (!VirtualQuery((void *)(uintptr_t)a, &mi, sizeof mi)) break;
        uint32_t lo = (uint32_t)(uintptr_t)mi.BaseAddress, sz = (uint32_t)mi.RegionSize, hi = lo + sz;
        if (mi.State != MEM_FREE && !(lo >= img_lo && lo < img_hi))
            for (uint32_t p = lo >> 12; p < (hi ? hi >> 12 : 0x100000u); p++) g_ext[p >> 3] |= (uint8_t)(1u << (p & 7));
        if (!hi || hi <= a) break;
        a = hi;
    }
}
// "CMLD" u32 version(2) u32 frame u32 lo u32 hi, u32 npages, then {u32 va, 4096 bytes} per non-zero page,
// then the 128 KB ext-page bitmap
static int dump_state(const char *path) {
    FILE *f = fopen(path, "wb");
    if (!f) { ml_log("[lockstep] cannot write %s", path); return 0; }
    uint32_t hdr[6] = { 0x444c4d43u, 2, g_frame, EN_DATA_LO, EN_DATA_HI, 0 };
    fwrite(hdr, sizeof hdr, 1, f);
    static uint8_t zero[4096];
    unsigned pages = 0;
    for (uint32_t a = EN_DATA_LO; a < EN_DATA_HI; a += 4096) {
        uint32_t n = EN_DATA_HI - a < 4096 ? EN_DATA_HI - a : 4096;
        uint8_t pg[4096] = { 0 };
        memcpy(pg, (const void *)(uintptr_t)a, n);
        if (!memcmp(pg, zero, 4096)) continue;
        fwrite(&a, 4, 1, f); fwrite(pg, 4096, 1, f); pages++;
    }
    build_ext_map();
    fwrite(g_ext, sizeof g_ext, 1, f);
    fseek(f, 20, SEEK_SET); fwrite(&pages, 4, 1, f);
    fclose(f);
    ml_log("[lockstep] dump f%u -> %s (%u pages)", g_frame, path, pages);
    return 1;
}

// ── movie (openrecet flat trace) ─────────────────────────────────────────────
typedef struct { uint32_t frame, kind, value; } mev;   // kind 0 buttons, 1 esc, 2 rngseed
static mev *g_mv; static int g_nmv, g_imv;
static uint16_t g_sticky;
static int g_replay;
static FILE *g_rec; static uint16_t g_rec_last = 0xffff;

static const char *num_after(const char *s, const char *key) {
    const char *p = strstr(s, key);
    if (!p) return NULL;
    p += strlen(key);
    while (*p == ' ' || *p == ':' || *p == '"' || *p == '[') p++;
    return p;
}
static int load_movie(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { ml_log("[lockstep] movie %s: not found", path); return 0; }
    int cap = 4096; g_mv = (mev *)malloc(cap * sizeof *g_mv);
    char line[512];
    int bad = 0;
    while (fgets(line, sizeof line, f)) {
        if (line[0] != '{') continue;
        mev e = { 0, 0, 0 };
        const char *p;
        if ((p = num_after(line, "\"frame\"")) && strstr(line, "\"buttons\"")) {
            e.frame = strtoul(p, NULL, 10); e.kind = 0;
            const char *b = num_after(line, "\"buttons\"");
            e.value = strtoul(b, NULL, 0);
        } else if ((p = num_after(line, "\"esc\""))) {
            e.frame = strtoul(p, NULL, 10); e.kind = 1;
        } else if ((p = num_after(line, "\"rngseed\""))) {
            char *q; e.frame = strtoul(p, &q, 10);
            while (*q == ',' || *q == ' ') q++;
            e.value = strtoul(q, NULL, 0); e.kind = 2;
        } else {
            if (!strstr(line, "\"savefile\"")) { if (bad++ < 3) ml_log("[lockstep] movie: ignored line %.80s", line); }
            continue;
        }
        if (g_nmv == cap) { cap *= 2; g_mv = (mev *)realloc(g_mv, cap * sizeof *g_mv); }
        g_mv[g_nmv++] = e;
    }
    fclose(f);
    ml_log("[lockstep] movie %s: %d event(s), last frame %u", path, g_nmv, g_nmv ? g_mv[g_nmv - 1].frame : 0);
    return 1;
}

int ls_replay_mask(uint16_t *mask) {
    if (!g_on) return 0;
    EN_U32(EN_ACTIVE) = 1;     // never park in WaitMessage
    if (!g_replay) return 0;
    while (g_imv < g_nmv && g_mv[g_imv].frame <= g_frame) {
        mev *e = &g_mv[g_imv++];
        if (e->kind == 0) g_sticky = (uint16_t)e->value;
        else if (e->kind == 1 && e->frame == g_frame) {
            HWND h = (HWND)input_hwnd();
            if (h) { PostMessageA(h, WM_KEYDOWN, VK_ESCAPE, 0x00010001); PostMessageA(h, WM_KEYUP, VK_ESCAPE, 0xC0010001); }
        } else if (e->kind == 2 && e->frame == g_frame && e->frame) EN_U32(EN_RNG) = e->value;
    }
    *mask = g_sticky;
    return 1;
}
void ls_record_mask(uint16_t mask) {
    if (!g_rec || mask == g_rec_last) return;
    fprintf(g_rec, "{\"frame\": %u, \"buttons\": \"0x%04x\"}\n", g_frame, mask);
    fflush(g_rec);
    g_rec_last = mask;
}
void ls_note_esc(void) {
    if (g_rec && !g_replay) { fprintf(g_rec, "{\"esc\": %u}\n", g_frame); fflush(g_rec); }
}

// ── trace=1: `frame N scene rng mask cw` + the dwords of watch=VA,VA.. a line, as rhost's --log-every 1 --watch (tools/lockdiff.py) ──
static FILE *g_trace; static uint32_t g_watch[64]; static int g_nwatch;
static unsigned fpu_cw(void) { uint16_t cw; __asm__ volatile("fnstcw %0" : "=m"(cw)); return cw; }

// ── the boundary (clock call site, pre: replaces the clock) ─────────────────
static int is_dump(uint32_t f) { for (int i = 0; i < g_ndump; i++) if (g_dump_at[i] == f) return 1; return 0; }
static void boundary(void) {
    if (g_frame == 0 && g_has_seed) EN_U32(EN_RNG) = g_seed;
    g_vclock += 17;
    if (g_ndef) run_deferred();
    if (g_trace) {
        fprintf(g_trace, "frame %u scene=%d rng=%08x mask=%04x cw=%04x", g_frame, EN_I32(EN_SCENE), EN_U32(EN_RNG), g_sticky, fpu_cw());
        for (int i = 0; i < g_nwatch; i++) fprintf(g_trace, " %x=%d", g_watch[i], EN_I32(g_watch[i]));
        fputc('\n', g_trace);
        if (g_frame % 60 == 0 || g_frame == g_end_at) fflush(g_trace);
    }
    if (g_hash_every && g_frame && g_frame % g_hash_every == 0)
        ml_log("hash f%u sem=%016llx rng=%08x scene=%d", g_frame, (unsigned long long)ls_state_hash(),
               EN_U32(EN_RNG), EN_I32(EN_SCENE));
    if (is_dump(g_frame)) {
        char p[MAX_PATH]; _snprintf(p, MAX_PATH, "%sstate_f%06u.cmld", g_rundir_dump, g_frame); p[MAX_PATH - 1] = 0;
        dump_state(p);
    }
    if (g_end_at && g_frame == g_end_at && !g_ended) {
        g_ended = 1;
        ml_log("RESULT frame=%u sem=%016llx rng=%08x scene=%d threads=%ld", g_frame, (unsigned long long)ls_state_hash(),
               EN_U32(EN_RNG), EN_I32(EN_SCENE), g_threads);
        if (g_rec) { fclose(g_rec); g_rec = NULL; }
    }
    if (!g_turbo) {
        LARGE_INTEGER t; QueryPerformanceCounter(&t);
        double due = g_frame * (1000.0 / 60.0), now = (double)(t.QuadPart - g_t0.QuadPart) * 1000.0 / (double)g_qf.QuadPart;
        if (due > now + 1) Sleep((DWORD)(due - now));
    }
    g_frame++;
}
static int clock_pre(uint32_t *regs, void *u) {
    (void)u;
    boundary();
    regs[CML_R_EAX] = g_vclock;
    return 1;
}

// ── the processor retail's D3DX asks about (cpu=host leaves it) ──
// Its SSE / 3DNow! matrix routines use rcpps / rsqrtps, whose low bits belong to the maker of the processor, and round otherwise than its
// x87 ones: one bit in the camera's eye some 1000 ticks in, another fight after 3000.  chantelise-foss's replays were recorded on an
// MMX-only GenuineIntel part (its tools/rhost/rh_pin.c); the same answers here.
static const uint32_t CPU_SITES[] = { 0x494643, 0x494706, 0x494714, 0x494757, 0x49478e, 0x4a49d9, 0x4a49e4, 0x4a4a00, 0x4a4a1b, 0x4a4a2d, 0x4b48c3 };
#define N_CPU_SITES (sizeof CPU_SITES / sizeof CPU_SITES[0])
static LONG CALLBACK cpuid_veh(EXCEPTION_POINTERS *e) {
    if (e->ExceptionRecord->ExceptionCode != EXCEPTION_BREAKPOINT) return EXCEPTION_CONTINUE_SEARCH;
    uint32_t at = (uint32_t)(uintptr_t)e->ExceptionRecord->ExceptionAddress;
    size_t i = 0;
    while (i < N_CPU_SITES && CPU_SITES[i] != at) i++;
    if (i == N_CPU_SITES) return EXCEPTION_CONTINUE_SEARCH;
    CONTEXT *c = e->ContextRecord;
    DWORD leaf = c->Eax;
    c->Eax = leaf == 0 ? 1 : leaf == 1 ? 0x633 : 0;
    c->Ebx = leaf == 0 ? 0x756e6547 : 0;                       // "Genu" "ineI" "ntel"
    c->Edx = leaf == 0 ? 0x49656e69 : leaf == 1 ? 0x0081fbff : 0;
    c->Ecx = leaf == 0 ? 0x6c65746e : 0;
    c->Eip = at + 2;
    return EXCEPTION_CONTINUE_EXECUTION;
}
static BOOL WINAPI my_feature(DWORD f) { return f == PF_MMX_INSTRUCTIONS_AVAILABLE; }
static int pin_cpu(void), g_cpu;
void ls_early(void) {   // before the device: the first matrix comes long before the first tick
    if (config_get_bool("lockstep", 0) && strcmp(config_get_str("cpu", "pinned"), "host")) g_cpu = pin_cpu();
}
static int pin_cpu(void) {
    for (size_t i = 0; i < N_CPU_SITES; i++)
        if (EN_U16(CPU_SITES[i]) != 0xa20f) { ml_log("[lockstep] no cpuid at %08x: the processor is the host's", CPU_SITES[i]); return 0; }
    if (!AddVectoredExceptionHandler(1, cpuid_veh)) return 0;
    for (size_t i = 0; i < N_CPU_SITES; i++) {
        DWORD old;
        VirtualProtect((void *)(uintptr_t)CPU_SITES[i], 2, PAGE_EXECUTE_READWRITE, &old);
        EN_U16(CPU_SITES[i]) = 0x90cc;                          // int3; nop
        VirtualProtect((void *)(uintptr_t)CPU_SITES[i], 2, old, &old);
    }
    iat_patch("IsProcessorFeaturePresent", (void *)my_feature);
    if (EN_I32(EN_DX_MATH) != 0xffff) {                         // WinMain has made a matrix already: let D3DX choose again
        int was = EN_I32(EN_DX_MATH);
        EN_I32(EN_DX_MATH) = 0xffff;
        ((int (__stdcall *)(int))(uintptr_t)EN_DX_MATH_INIT)(1);
        ml_log("[lockstep] D3DX's matrix routines: %d -> %d (0 x87, 1 3DNow!, 2 SSE2, 3 SSE)", was, EN_I32(EN_DX_MATH));
    }
    return 1;
}

int ls_bringup(void) {
    if (!config_get_bool("lockstep", 0)) return 0;
    uintptr_t site = EN_CLOCK_SITE;
    if (!cs_site_calls(site, EN_CLOCK)) { ml_log("[lockstep] clock call site not as expected — lockstep OFF"); return 0; }
    const char *pace = config_get_str("pace", "realtime");
    g_turbo = !strcmp(pace, "turbo");
    const char *seed = config_get_str("seed", "19937");
    g_has_seed = strcmp(seed, "none") != 0;
    g_seed = (uint32_t)strtoul(seed, NULL, 0);
    g_hash_every = (uint32_t)config_get_int("hash_every", 0);
    g_end_at = (uint32_t)config_get_int("end_at", 0);
    const char *d = config_get_str("dump_at", "");
    for (const char *p = d; *p && g_ndump < 16; ) {
        g_dump_at[g_ndump++] = (uint32_t)strtoul(p, (char **)&p, 10);
        while (*p == ',' || *p == ' ') p++;
    }
    _snprintf(g_rundir_dump, MAX_PATH, "%s", g_gamedir);
    if (config_get_bool("trace", 0)) {
        char p[MAX_PATH]; _snprintf(p, MAX_PATH, "%strace.txt", g_gamedir);
        g_trace = fopen(p, "w");
        for (const char *w = config_get_str("watch", ""); *w && g_nwatch < 64; ) {
            uint32_t va = (uint32_t)strtoul(w, (char **)&w, 16);
            if (va >= EN_DATA_LO && va < EN_DATA_HI - 3) g_watch[g_nwatch++] = va;
            else if (*w && *w != ',' && *w != ' ') break;
            while (*w == ',' || *w == ' ') w++;
        }
    }
    const char *vol = config_get_str("volatile", "");
    if (*vol) { char p[MAX_PATH]; _snprintf(p, MAX_PATH, "%s%s", (vol[1] == ':' ? "" : g_gamedir), vol); load_volatile(p); }
    const char *mv = config_get_str("movie", ""), *rec = config_get_str("record", "");
    if (*mv) { char p[MAX_PATH]; _snprintf(p, MAX_PATH, "%s%s", (mv[1] == ':' ? "" : g_gamedir), mv); g_replay = load_movie(p); }
    if (*rec && !g_replay) {
        char p[MAX_PATH]; _snprintf(p, MAX_PATH, "%s%s", (rec[1] == ':' ? "" : g_gamedir), rec);
        g_rec = fopen(p, "w");
        if (g_rec) {
            fprintf(g_rec, "# cml flat trace (recorded): frame-absolute from boot; replays under lockstep (rhost-compatible)\n");
            if (g_has_seed) fprintf(g_rec, "{\"rngseed\": [0, %u]}\n", g_seed);
        }
    }
    QueryPerformanceFrequency(&g_qf); QueryPerformanceCounter(&g_t0);
    real_CreateThread = (create_thread_t)iat_patch("CreateThread", (void *)my_CreateThread);
    int nt = 0;
    nt += iat_patch("timeGetTime", (void *)my_timeGetTime) != NULL;
    nt += iat_patch("GetTickCount", (void *)my_GetTickCount) != NULL;
    nt += iat_patch("QueryPerformanceCounter", (void *)my_QPC) != NULL;
    nt += iat_patch("QueryPerformanceFrequency", (void *)my_QPF) != NULL;
    nt += iat_patch("GetLocalTime", (void *)my_GetLocalTime) != NULL;
    nt += iat_patch("GetSystemTime", (void *)my_GetSystemTime) != NULL;
    nt += iat_patch("GetTimeZoneInformation", (void *)my_GetTimeZoneInformation) != NULL;
    if (!real_CreateThread) { ml_log("[lockstep] CreateThread import not found — lockstep OFF"); return 0; }
    if (!cs_add_c(site, clock_pre, NULL, NULL, -200)) return 0;
    g_on = 1;
    ml_log("[lockstep] ON: clock site 0x%08x, pace=%s, seed=%s, vtime imports=%d, cpu=%s, movie=%s, record=%s, hash_every=%u, end_at=%u",
           (unsigned)site, g_turbo ? "turbo" : "realtime", g_has_seed ? seed : "none", nt, g_cpu ? "pinned" : "host", g_replay ? mv : "-",
           g_rec ? rec : "-", g_hash_every, g_end_at);
    return 1;
}

// ── Lua: mod.lockstep ────────────────────────────────────────────────────────
static int l_active(lua_State *L) { lua_pushboolean(L, g_on); return 1; }
static int l_frame(lua_State *L)  { lua_pushnumber(L, g_frame); return 1; }
static int l_hash(lua_State *L)   { char b[24]; _snprintf(b, sizeof b, "%016llx", (unsigned long long)ls_state_hash()); lua_pushstring(L, b); return 1; }
static int l_dump(lua_State *L)   { lua_pushboolean(L, dump_state(luaL_checkstring(L, 1))); return 1; }
static int l_draw(lua_State *L)   { shim9_draw(lua_toboolean(L, 1)); return 0; }
void ls_install_lua(lua_State *L, int idx) {
    lua_newtable(L);
    lua_pushcfunction(L, l_active); lua_setfield(L, -2, "active");
    lua_pushcfunction(L, l_frame);  lua_setfield(L, -2, "frame");
    lua_pushcfunction(L, l_hash);   lua_setfield(L, -2, "hash");
    lua_pushcfunction(L, l_dump);   lua_setfield(L, -2, "dump");
    lua_pushcfunction(L, l_draw);   lua_setfield(L, -2, "draw");
    lua_setfield(L, idx, "lockstep");
}
