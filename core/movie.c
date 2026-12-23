// core/movie.c — the opening movie through the loader's device.  See movie.h.
#define COBJMACROS
#define CINTERFACE
#include <windows.h>
#include <d3d9.h>
#include <dshow.h>
#include <qedit.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "movie.h"
#include "engine.h"
#include "callsite.h"
#include "config.h"
#include "d3d8_wrap.h"
#include "d3d9_shim.h"
#include "game_bindings.h"
#include "gfx.h"
#include "loader_internal.h"
#include "lockstep.h"
#include "movie_d3d8.h"
#include "overlay.h"
#include "lua.h"
#include "lauxlib.h"

// ── retail (../chantelise-foss src/movie.c, hostbits.c, scene.c, framedraw.c, titlemenu.c) ──
#define BEGIN_FN     0x40b3b0u    // movie_begin(name) -> 1 it plays
#define BEGIN_SITE   0x47d2aeu    // … its only call: the title after 3960 idle ticks; 0 = no movie, the title goes on
#define POLL_FN      0x40b5f0u    // movie_poll() -> AL 1 a movie plays
#define POLL_TICK    0x4592efu    // … in scene_update: button 1's edge ends the movie
#define POLL_DRAW    0x45a182u    // … first thing in frame_draw: 1 = nothing is drawn, no device check
#define RELEASE      ((void(__cdecl *)(void))0x40b550u)
#define G_GRAPH      (*(IGraphBuilder **)0x57cf20u)
#define G_CONTROL    (*(IMediaControl **)0x57cf24u)
#define G_WINDOW     (*(IVideoWindow **)0x57cf28u)
#define G_EVENT      (*(IMediaEvent **)0x57cf2cu)
#define G_AUDIO      (*(IBasicAudio **)0x57cf30u)
#define G_IS_MOVIE   (*(int32_t *)0x57cf34u)
#define TITLE_IDLE   (*(int32_t *)0x9e9f1fcu)
#define TITLE_PAGE   (*(int32_t *)0x9e9f208u)
#define DEV_READY    (*(int32_t *)0x52a168u)     // 0: frame_draw resets the device
#define PAD1_EDGE    (*(uint16_t *)(EN_HELD + 4))
#define BUTTON1      0x10

#define G(name, a, b, c, ...) static const GUID name = { a, b, c, { __VA_ARGS__ } }
G(C_FilterGraph,   0xe436ebb3, 0x524f, 0x11ce, 0x9f, 0x53, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(C_SampleGrabber, 0xc1f400a0, 0x3f08, 0x11d3, 0x9f, 0x0b, 0x00, 0x60, 0x08, 0x03, 0x9e, 0x37);
G(C_NullRenderer,  0xc1f400a4, 0x3f08, 0x11d3, 0x9f, 0x0b, 0x00, 0x60, 0x08, 0x03, 0x9e, 0x37);
G(I_SampleGrabber, 0x6b652fff, 0x11fe, 0x4fce, 0x92, 0xad, 0x02, 0x66, 0xb5, 0xd7, 0xc7, 0x8f);
G(I_GrabberCB,     0x0579154a, 0x2b53, 0x4994, 0xb0, 0xd0, 0xe7, 0x73, 0x14, 0x8e, 0xff, 0x85);
G(I_GraphBuilder,  0x56a868a9, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_MediaControl,  0x56a868b1, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_MediaEvent,    0x56a868b6, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_BasicAudio,    0x56a868b3, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_VideoWindow,   0x56a868b4, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_BaseFilter,    0x56a86895, 0x0ad4, 0x11ce, 0xb0, 0x3a, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(I_MediaSeeking,  0x36b73880, 0xc2c8, 0x11cf, 0x8b, 0x46, 0x00, 0x80, 0x5f, 0x6c, 0xef, 0x60);
G(T_Video,         0x73646976, 0x0000, 0x0010, 0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71);
G(T_RGB32,         0xe436eb7e, 0x524f, 0x11ce, 0x9f, 0x53, 0x00, 0x20, 0xaf, 0x0b, 0xa7, 0x70);
G(F_VideoInfo,     0x05589f80, 0xc356, 0x11ce, 0xbf, 0x01, 0x00, 0xaa, 0x00, 0x55, 0x59, 0x5a);

#define MS 10000ll                 // DirectShow's 100 ns
#define NPIC 4
typedef struct { int64_t t; unsigned n; uint8_t *px; } Pic;      // n: 1.. in order of arrival, 0 = empty
static CRITICAL_SECTION g_cs;      // g_pic: the graph's streaming thread writes, the game's thread reads
static Pic      g_pic[NPIC];
static unsigned g_arrived;
static int      g_w, g_h, g_flip;  // the pictures: X8R8G8B8; g_flip = rows from the bottom up

static int      g_on;              // our movie is up
static int      g_any;             // some movie was up at the last poll
static unsigned g_shown_n, g_shown;
static int64_t  g_pos, g_pic_t, g_dur;
static int      g_skip, g_skips;
static DWORD    g_end_t;           // GetTickCount when the clock passed the file's length (0: not yet)
static char     g_last[96] = "none yet";
static IDirect3DSurface9 *g_surf;
static unsigned g_up_n;           // the picture the surface / texture holds (0: none)

// ── the pictures ──
static HRESULT STDMETHODCALLTYPE cb_qi(ISampleGrabberCB *t, REFIID iid, void **out) {
    if (IsEqualGUID(iid, &IID_IUnknown) || IsEqualGUID(iid, &I_GrabberCB)) { *out = t; return S_OK; }
    *out = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE cb_ref(ISampleGrabberCB *t) { (void)t; return 1; }      // static
static HRESULT STDMETHODCALLTYPE cb_sample(ISampleGrabberCB *t, double at, IMediaSample *s) { (void)t; (void)at; (void)s; return S_OK; }
// streaming thread, before the null renderer waits for the picture's time: at most one picture early
static HRESULT STDMETHODCALLTYPE cb_buffer(ISampleGrabberCB *t, double at, BYTE *px, LONG len) {
    (void)t;
    EnterCriticalSection(&g_cs);
    if (g_w && len >= g_w * g_h * 4) {
        Pic *p = &g_pic[g_arrived % NPIC];
        if (p->px) { memcpy(p->px, px, (size_t)g_w * (size_t)g_h * 4); p->t = (int64_t)(at * 1e7); p->n = ++g_arrived; }
    }
    LeaveCriticalSection(&g_cs);
    return S_OK;
}
static ISampleGrabberCBVtbl g_cb_vt = { cb_qi, cb_ref, cb_ref, cb_sample, cb_buffer };
static ISampleGrabberCB g_cb = { &g_cb_vt };

// ── the file: what a real decode of it must give ──
// An .asf / .wmv header: File Properties (play time, preroll) and the video stream's size.  0 = not read.
static void asf_facts(const char *path, int64_t *dur, int *w, int *h) {
    static const uint8_t FILE_PROPS[16] = { 0xa1, 0xdc, 0xab, 0x8c, 0x47, 0xa9, 0xcf, 0x11, 0x8e, 0xe4, 0x00, 0xc0, 0x0c, 0x20, 0x53, 0x65 };
    static const uint8_t STREAM[16] = { 0x91, 0x07, 0xdc, 0xb7, 0xb7, 0xa9, 0xcf, 0x11, 0x8e, 0xe6, 0x00, 0xc0, 0x0c, 0x20, 0x53, 0x65 };
    static const uint8_t VIDEO[4] = { 0xc0, 0xef, 0x19, 0xbc };
    static uint8_t b[16384];
    *dur = 0; *w = *h = 0;
    FILE *f = fopen(path, "rb");
    if (!f) return;
    size_t n = fread(b, 1, sizeof b, f);
    fclose(f);
    for (size_t o = 30; o + 104 <= n;) {              // the header object's children: GUID, u64 size
        uint32_t size;
        memcpy(&size, b + o + 16, 4);
        if (size < 24) return;
        if (!memcmp(b + o, FILE_PROPS, 16)) {
            int64_t play, pre;
            memcpy(&play, b + o + 64, 8); memcpy(&pre, b + o + 80, 8);
            *dur = play - pre * MS;
        } else if (!memcmp(b + o, STREAM, 16) && !memcmp(b + o + 24, VIDEO, 4)) {
            int32_t v[2];
            memcpy(v, b + o + 78, 8);
            *w = v[0]; *h = v[1];
        }
        o += size;
    }
}

// ── the graph ──
static IPin *pin_of(IBaseFilter *f, PIN_DIRECTION want) {
    IEnumPins *e = NULL;
    IPin *p = NULL;
    if (FAILED(IBaseFilter_EnumPins(f, &e))) return NULL;
    while (IEnumPins_Next(e, 1, &p, NULL) == S_OK) {
        PIN_DIRECTION d;
        if (SUCCEEDED(IPin_QueryDirection(p, &d)) && d == want) break;
        IPin_Release(p);
        p = NULL;
    }
    IEnumPins_Release(e);
    return p;
}

// RenderFile ended the video at a window of its own: a null renderer takes its place (it still waits for each picture's time)
static HRESULT swap_renderer(IBaseFilter *grab) {
    IPin *out = pin_of(grab, PINDIR_OUTPUT), *in = NULL, *nin = NULL;
    IBaseFilter *null = NULL;
    PIN_INFO pi = { 0 };
    HRESULT hr = out ? IPin_ConnectedTo(out, &in) : E_FAIL;
    if (SUCCEEDED(hr)) hr = CoCreateInstance(&C_NullRenderer, NULL, CLSCTX_INPROC_SERVER, &I_BaseFilter, (void **)&null);
    if (SUCCEEDED(hr)) hr = IPin_QueryPinInfo(in, &pi);
    if (SUCCEEDED(hr)) hr = IGraphBuilder_Disconnect(G_GRAPH, out);
    if (SUCCEEDED(hr)) hr = IGraphBuilder_Disconnect(G_GRAPH, in);
    if (SUCCEEDED(hr)) hr = IGraphBuilder_RemoveFilter(G_GRAPH, pi.pFilter);
    if (SUCCEEDED(hr)) hr = IGraphBuilder_AddFilter(G_GRAPH, null, L"cml null");
    if (SUCCEEDED(hr)) hr = (nin = pin_of(null, PINDIR_INPUT)) ? IGraphBuilder_ConnectDirect(G_GRAPH, out, nin, NULL) : E_FAIL;
    if (pi.pFilter) IBaseFilter_Release(pi.pFilter);
    if (nin) IPin_Release(nin);
    if (null) IBaseFilter_Release(null);
    if (in) IPin_Release(in);
    if (out) IPin_Release(out);
    return hr;
}

static void free_pics(void) {
    EnterCriticalSection(&g_cs);
    for (int i = 0; i < NPIC; i++) { if (g_pic[i].px) VirtualFree(g_pic[i].px, 0, MEM_RELEASE); memset(&g_pic[i], 0, sizeof g_pic[i]); }
    g_w = g_h = 0;
    LeaveCriticalSection(&g_cs);
}
static void free_device_things(void) {
    if (g_surf) { IDirect3DSurface9_Release(g_surf); g_surf = NULL; }
    movie8_drop();
    g_up_n = 0;
}

static void log_filters(void) {
    char b[400] = "";
    IEnumFilters *e = NULL;
    IBaseFilter *f;
    if (FAILED(IGraphBuilder_EnumFilters(G_GRAPH, &e))) return;
    while (IEnumFilters_Next(e, 1, &f, NULL) == S_OK) {
        FILTER_INFO fi = { 0 };
        if (SUCCEEDED(IBaseFilter_QueryFilterInfo(f, &fi))) {
            size_t n = strlen(b);
            snprintf(b + n, sizeof b - n, "%s%.60ls", n ? " | " : "", fi.achName);
            if (fi.pGraph) IFilterGraph_Release(fi.pGraph);
        }
        IBaseFilter_Release(f);
    }
    IEnumFilters_Release(e);
    ml_log("[opening] graph: %s", b);
}

enum { PLAYS, FAILED_, PLACEHOLDER };
static int start(const char *name) {
    char path[MAX_PATH];
    WCHAR wide[MAX_PATH];
    snprintf(path, sizeof path, "%s%s", g_gamedir, name);
    int64_t want_dur;
    int want_w, want_h;
    asf_facts(path, &want_dur, &want_w, &want_h);

    const char *step = "graph";
    IBaseFilter *gf = NULL;
    ISampleGrabber *sg = NULL;
    IMediaSeeking *seek = NULL;
    AM_MEDIA_TYPE mt;
    int res = FAILED_;
    RELEASE();
    G_IS_MOVIE = 1;
    HRESULT hr = CoCreateInstance(&C_FilterGraph, NULL, CLSCTX_INPROC_SERVER, &I_GraphBuilder, (void **)&G_GRAPH);
    if (FAILED(hr)) goto out;
    if (FAILED(hr = IGraphBuilder_QueryInterface(G_GRAPH, &I_MediaControl, (void **)&G_CONTROL)) ||
        FAILED(hr = IGraphBuilder_QueryInterface(G_GRAPH, &I_VideoWindow, (void **)&G_WINDOW)) ||
        FAILED(hr = IGraphBuilder_QueryInterface(G_GRAPH, &I_MediaEvent, (void **)&G_EVENT)) ||
        FAILED(hr = IGraphBuilder_QueryInterface(G_GRAPH, &I_BasicAudio, (void **)&G_AUDIO))) goto out;
    step = "grabber";
    if (FAILED(hr = CoCreateInstance(&C_SampleGrabber, NULL, CLSCTX_INPROC_SERVER, &I_BaseFilter, (void **)&gf)) ||
        FAILED(hr = IBaseFilter_QueryInterface(gf, &I_SampleGrabber, (void **)&sg))) goto out;
    memset(&mt, 0, sizeof mt);
    mt.majortype = T_Video; mt.subtype = T_RGB32;
    if (FAILED(hr = ISampleGrabber_SetMediaType(sg, &mt)) || FAILED(hr = IGraphBuilder_AddFilter(G_GRAPH, gf, L"cml pictures"))) goto out;
    step = "file";
    MultiByteToWideChar(CP_ACP, 0, path, -1, wide, MAX_PATH);
    if (FAILED(hr = IGraphBuilder_RenderFile(G_GRAPH, wide, NULL))) goto out;   // filters already in the graph are tried first
    IVideoWindow_put_AutoShow(G_WINDOW, 0);
    log_filters();
    step = "pictures";
    memset(&mt, 0, sizeof mt);
    if (FAILED(hr = ISampleGrabber_GetConnectedMediaType(sg, &mt))) goto out;    // the video went past the grabber
    int w = 0, h = 0;
    if (IsEqualGUID(&mt.formattype, &F_VideoInfo) && mt.pbFormat && mt.cbFormat >= sizeof(VIDEOINFOHEADER)) {
        const BITMAPINFOHEADER *bi = &((const VIDEOINFOHEADER *)mt.pbFormat)->bmiHeader;
        if (bi->biBitCount == 32) { w = bi->biWidth; h = bi->biHeight; }
    }
    if (mt.pbFormat) CoTaskMemFree(mt.pbFormat);
    if (mt.pUnk) IUnknown_Release(mt.pUnk);
    hr = E_FAIL;
    if (w <= 0 || w > 4096 || h == 0 || h > 4096 || h < -4096) goto out;
    g_dur = 0;
    if (SUCCEEDED(IGraphBuilder_QueryInterface(G_GRAPH, &I_MediaSeeking, (void **)&seek))) IMediaSeeking_GetDuration(seek, &g_dur);
    const int ah = h < 0 ? -h : h;
    ml_log("[opening] %s: %dx%d, %.1f s; the file says %dx%d, %.1f s", name, w, ah, (double)g_dur / 1e7, want_w, want_h, (double)want_dur / 1e7);
    const int other_size = want_w > 0 && (w != want_w || ah != want_h);
    if (want_dur > 0 && (g_dur > 0 ? g_dur < want_dur / 2 : other_size)) { res = PLACEHOLDER; goto out; }
    step = "null renderer";
    hr = swap_renderer(gf);
    if (FAILED(hr)) goto out;
    EnterCriticalSection(&g_cs);
    g_w = w; g_h = ah; g_flip = h > 0; g_arrived = 0;
    int mem = 1;
    for (int i = 0; i < NPIC; i++) {
        g_pic[i].n = 0;
        g_pic[i].px = (uint8_t *)VirtualAlloc(NULL, (size_t)w * (size_t)ah * 4, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (!g_pic[i].px) mem = 0;
    }
    LeaveCriticalSection(&g_cs);
    step = "run";
    hr = E_OUTOFMEMORY;
    if (!mem) goto out;
    ISampleGrabber_SetOneShot(sg, FALSE);
    ISampleGrabber_SetBufferSamples(sg, FALSE);
    if (FAILED(hr = ISampleGrabber_SetCallback(sg, &g_cb, 1)) || FAILED(hr = IMediaControl_Run(G_CONTROL))) goto out;
    res = PLAYS;
out:
    if (seek) IMediaSeeking_Release(seek);
    if (sg) ISampleGrabber_Release(sg);
    if (gf) IBaseFilter_Release(gf);
    if (res != PLAYS) {
        RELEASE();
        free_pics();
        if (res == FAILED_) { ml_log("[opening] own way failed at \"%s\" (0x%08lx): the game's window", step, (unsigned long)hr);
                              snprintf(g_last, sizeof g_last, "failed at %s 0x%08lx", step, (unsigned long)hr); }
        else { ml_log("[opening] a placeholder, not the movie: skipped"); snprintf(g_last, sizeof g_last, "placeholder"); }
    }
    return res;
}

static void over(void) {
    ml_log("[opening] over at %.1f of %.1f s (%s): %u pictures decoded, %u shown", (double)g_pos / 1e7, (double)g_dur / 1e7,
           g_skip ? "skipped" : "its end or button 1", g_arrived, g_shown);
    snprintf(g_last, sizeof g_last, "%s at %.1f s", g_skip ? "skipped" : "ended", (double)g_pos / 1e7);
    g_on = 0; g_skip = 0; g_pos = g_pic_t = 0; g_shown = g_shown_n = 0;
    free_device_things();
    free_pics();
}

// ── drawing ──
// the newest picture whose time has come (half a tick of grace: it is on the panel a frame later) -> 1: a new one, left locked
static Pic *due(void) {
    IMediaSeeking *seek = NULL;
    int64_t pos = -1;
    if (G_GRAPH && SUCCEEDED(IGraphBuilder_QueryInterface(G_GRAPH, &I_MediaSeeking, (void **)&seek))) {
        if (FAILED(IMediaSeeking_GetCurrentPosition(seek, &pos))) pos = -1;
        IMediaSeeking_Release(seek);
    }
    if (pos >= 0) g_pos = pos;
    Pic *best = NULL;
    for (int i = 0; i < NPIC; i++) {
        Pic *p = &g_pic[i];
        if (p->n && (pos < 0 || p->t <= pos + 8 * MS) && (!best || p->n > best->n)) best = p;
    }
    return best;
}
static void copy_rows(uint8_t *to, int pitch, const uint8_t *px) {
    for (int y = 0; y < g_h; y++) memcpy(to + y * pitch, px + (size_t)(g_flip ? g_h - 1 - y : y) * (size_t)g_w * 4, (size_t)g_w * 4);
}
// the movie's shape inside tw x th
static RECT fit(int tw, int th) {
    int w = tw, h = (int)((int64_t)tw * g_h / g_w);
    if (h > th) { h = th; w = (int)((int64_t)th * g_w / g_h); }
    RECT r = { (tw - w) / 2, (th - h) / 2, (tw - w) / 2 + w, (th - h) / 2 + h };
    return r;
}

static void draw(void) {
    IDirect3DDevice9 *d9 = (IDirect3DDevice9 *)shim9_real_device();
    IDirect3DSurface9 *to = (IDirect3DSurface9 *)shim9_game_target();
    if (d9 && !g_surf && FAILED(IDirect3DDevice9_CreateOffscreenPlainSurface(d9, (UINT)g_w, (UINT)g_h, D3DFMT_X8R8G8B8, D3DPOOL_DEFAULT, &g_surf, NULL)))
        g_surf = NULL;
    EnterCriticalSection(&g_cs);
    const Pic *p = due();
    const int fresh = p && p->n != g_shown_n;
    D3DLOCKED_RECT lr;
    if (p && p->n != g_up_n) {
        int pitch;
        void *bits = NULL;
        if (!d9) bits = movie8_lock(g_w, g_h, &pitch);
        else if (g_surf && SUCCEEDED(IDirect3DSurface9_LockRect(g_surf, &lr, NULL, 0))) { bits = lr.pBits; pitch = lr.Pitch; }
        if (bits) {
            copy_rows((uint8_t *)bits, pitch, p->px);
            g_up_n = p->n;
            if (d9) IDirect3DSurface9_UnlockRect(g_surf); else movie8_unlock();
        }
    }
    if (fresh) { g_shown_n = p->n; g_shown++; g_pic_t = p->t; }
    const int have = g_up_n != 0;
    LeaveCriticalSection(&g_cs);
    if (d9 && to) {
        IDirect3DDevice9_ColorFill(d9, to, NULL, D3DCOLOR_XRGB(0, 0, 0));
        RECT r = fit(g_gfx.game_w, g_gfx.game_h);
        if (have && g_surf) IDirect3DDevice9_StretchRect(d9, g_surf, NULL, to, &r, D3DTEXF_LINEAR);
    } else if (!d9) {
        int tw = 0, th = 0;
        movie8_target(&tw, &th);
        movie8_draw(have, tw && th ? fit(tw, th) : (RECT){ 0, 0, 0, 0 });
    }
    movie8_present();
}

// ── keys ──
static int skip_key(int vk) {
    if (vk < VK_BACK) return 0;                                                  // mouse
    if (vk >= VK_SHIFT && vk <= VK_MENU) return 0;
    if (vk == VK_CAPITAL || vk == VK_SNAPSHOT || (vk >= VK_LWIN && vk <= VK_SLEEP)) return 0;
    if (vk == VK_TAB) return 0;                                                  // Alt+Tab
    if (vk >= VK_F1 && vk <= VK_F24) return 0;                                   // the overlay, Steam's shot
    if (vk >= VK_NUMLOCK && vk <= VK_LAUNCH_APP2) return 0;                      // locks, sides of shift / ctrl / alt, media
    return vk < 0xe5;                                                            // 0xe5.. IME, packets
}
// The window's own messages: they come only with the focus, and Escape must not reach the game (it asks to quit, at the title).
// Stays in place once set; passes everything on while no movie is up.
static WNDPROC g_wndproc;
static LRESULT CALLBACK on_message(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
    if ((msg == WM_KEYDOWN || msg == WM_CHAR) && g_any && !overlay_visible() && skip_key((int)wp)) {
        if (msg == WM_KEYDOWN && !(lp & (1 << 30))) g_skip = 1;                  // bit 30: it was down before (a repeat)
        return 0;
    }
    return CallWindowProcA(g_wndproc, w, msg, wp, lp);
}
static void watch_keys(void) {
    HWND w = (HWND)(uintptr_t)EN_U32(EN_HWND);
    if (!g_wndproc && w) g_wndproc = (WNDPROC)(uintptr_t)SetWindowLongPtrA(w, GWLP_WNDPROC, (LONG_PTR)on_message);
}

// ── the three calls ──
static int begin_pre(uint32_t *regs, void *user) {
    (void)user;
    const char *name = *(const char **)(uintptr_t)(regs[CML_R_ESP]);
    const char *mode = config_get_str("opening", "auto");
    watch_keys();
    g_skip = 0;
    if (!_stricmp(mode, "stock")) return 0;
    if (!_stricmp(mode, "off")) { snprintf(g_last, sizeof g_last, "off"); regs[CML_R_EAX] = 0; return 1; }
    const int r = start(name);
    if (r == FAILED_) return 0;
    g_on = r == PLAYS;
    g_shown_n = g_shown = 0; g_pos = g_pic_t = 0; g_skip = 0;
    regs[CML_R_EAX] = (uint32_t)g_on;
    return 1;
}

static void tick_post(uint32_t *regs, void *user) {
    (void)user;
    const int up = (regs[CML_R_EAX] & 0xff) != 0;
    if (up) {
        if (g_any && (PAD1_EDGE & 0xfff0) != 0) g_skip = 1;
        if (!g_on || g_dur <= 0 || g_pos < g_dur) g_end_t = 0;
        else if (!g_end_t) g_end_t = GetTickCount() | 1;
        else if (GetTickCount() - g_end_t > 5000) { ml_log("[opening] no end-of-movie event 5 s after its end: ended"); g_skip = 1; }
        if (g_skip) { PAD1_EDGE |= BUTTON1; g_skips++; }                         // retail ends it: release, idle 0, music again
    }
    else if (!g_on) g_skip = 0;                                                  // (ours: over() reads it)
    g_any = up;
}
static void draw_post(uint32_t *regs, void *user) {
    (void)user;
    if (!g_on) return;
    if ((regs[CML_R_EAX] & 0xff) == 0) { over(); return; }
    if (DEV_READY != 0 && !movie8_lost()) { draw(); return; }
    free_device_things();                                                        // default-pool: Reset would fail
    DEV_READY = 0;
    regs[CML_R_EAX] = 0;                                                         // this frame is frame_draw's: its reset, no drawing
}

// ── Lua ──
static int l_state(lua_State *L) {
    lua_newtable(L);
#define B(k, v) (lua_pushboolean(L, v), lua_setfield(L, -2, k))
#define N(k, v) (lua_pushnumber(L, (lua_Number)(v)), lua_setfield(L, -2, k))
    B("playing", G_GRAPH != NULL && G_IS_MOVIE != 0); B("own", g_on);
    N("w", g_w); N("h", g_h); N("frames", g_arrived); N("shown", g_shown); N("skips", g_skips);
    N("pos", (double)g_pos / 1e7); N("pic", (double)g_pic_t / 1e7); N("dur", (double)g_dur / 1e7);
    N("late_ms", (double)(g_pos - g_pic_t) / 1e4);
    lua_pushstring(L, g_last); lua_setfield(L, -2, "last");
    lua_pushstring(L, config_get_str("opening", "auto")); lua_setfield(L, -2, "mode");
#undef B
#undef N
    return 1;
}
static int l_play(lua_State *L) {
    const int ok = EN_I32(EN_SCENE) == 0 && TITLE_PAGE == 0 && G_GRAPH == NULL;
    if (ok && TITLE_IDLE < 3850) TITLE_IDLE = 3850;                                 // the music and the picture fade from 3860 .. 3930
    lua_pushboolean(L, ok);
    return 1;
}
static int l_stop(lua_State *L) { g_skip = G_GRAPH != NULL && G_IS_MOVIE != 0; lua_pushboolean(L, g_skip); return 1; }
static int l_seek(lua_State *L) {
    LONGLONG at = (LONGLONG)(luaL_checknumber(L, 1) * 1e7);
    IMediaSeeking *seek = NULL;
    HRESULT hr = E_FAIL;
    if (g_on && SUCCEEDED(hr = IGraphBuilder_QueryInterface(G_GRAPH, &I_MediaSeeking, (void **)&seek))) {
        hr = IMediaSeeking_SetPositions(seek, &at, AM_SEEKING_AbsolutePositioning, NULL, AM_SEEKING_NoPositioning);
        IMediaSeeking_Release(seek);
    }
    lua_pushboolean(L, SUCCEEDED(hr));
    return 1;
}
static void inst(lua_State *L) {
    lua_newtable(L);
    lua_pushcfunction(L, l_seek);  lua_setfield(L, -2, "seek");
    lua_pushcfunction(L, l_state); lua_setfield(L, -2, "state");
    lua_pushcfunction(L, l_play);  lua_setfield(L, -2, "play");
    lua_pushcfunction(L, l_stop);  lua_setfield(L, -2, "stop");
}

void movie_bringup(void) {
    if (ls_active()) return;
    InitializeCriticalSection(&g_cs);
    if (!cs_site_calls(BEGIN_SITE, BEGIN_FN) || !cs_site_calls(POLL_TICK, POLL_FN) || !cs_site_calls(POLL_DRAW, POLL_FN)) {
        ml_log("[opening] call sites not as expected: untouched");
        return;
    }
    const int ok = cs_add_c(BEGIN_SITE, begin_pre, NULL, NULL, -100) && cs_add_c(POLL_TICK, NULL, tick_post, NULL, -100) &&
                   cs_add_c(POLL_DRAW, NULL, draw_post, NULL, -100);
    static const gb_def D = { "opening", "the opening movie", inst, 1 };
    gb_register(&D);
    ml_log("[opening] %s (%s)", ok ? "hooked" : "hooks FAILED", config_get_str("opening", "auto"));
}
