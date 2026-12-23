// core/pads.c — see pads.h.
#define DIRECTINPUT_VERSION 0x0800
#define INITGUID
#define COBJMACROS
#include <windows.h>
#include <dinput.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "pads.h"
#include "config.h"
#include "engine.h"
#include "loader_internal.h"
#include "lockstep.h"

#define NPAD 4
#define REST (-950)
enum { L_XBOX, L_SONY };                // right stick on Rx / Ry, or on Z / Rz
enum { A_Z = 1, A_RX = 2, A_RY = 4, A_RZ = 8 };

typedef struct Proxy {
    const void *const *vt;              // must be first: retail calls through it
    IDirectInputDevice8A *real;         // NULL = nothing plugged in here
    GUID inst;
    WORD vid, pid;
    int  xinput, axes, layout, sure;    // sure: seen at rest, not guessed
    DIJOYSTATE2 st;                     // as the device gives it
    int  ok;
    char name[80], text[160];
} Proxy;

static Proxy g_px[NPAD];
static int   g_wrapped, g_fix = 1, g_rstick = 1, g_last = -1;
static volatile LONG g_change;          // GetTickCount of the last device change | 1

// ── what a device is ──
static BOOL CALLBACK axis_cb(const DIDEVICEOBJECTINSTANCEA *o, void *u) {
    Proxy *p = (Proxy *)u;
    if (IsEqualGUID(&o->guidType, &GUID_ZAxis))  p->axes |= A_Z;
    if (IsEqualGUID(&o->guidType, &GUID_RxAxis)) p->axes |= A_RX;
    if (IsEqualGUID(&o->guidType, &GUID_RyAxis)) p->axes |= A_RY;
    if (IsEqualGUID(&o->guidType, &GUID_RzAxis)) p->axes |= A_RZ;
    return DIENUM_CONTINUE;
}
static void describe(Proxy *p) {
    snprintf(p->text, sizeof p->text, "%s (%04x:%04x%s), axes%s%s%s%s, right stick on %s%s", p->name, p->vid, p->pid,
             p->xinput ? ", XInput" : "", p->axes & A_Z ? " Z" : "", p->axes & A_RX ? " Rx" : "", p->axes & A_RY ? " Ry" : "",
             p->axes & A_RZ ? " Rz" : "", p->layout == L_SONY ? "Z / Rz" : "Rx / Ry", p->sure ? "" : " (guess)");
}
static void identify(Proxy *p) {
    DIDEVICEINSTANCEA di; di.dwSize = sizeof di;
    p->vid = p->pid = 0; p->name[0] = 0; p->axes = p->xinput = p->sure = p->ok = 0;
    if (SUCCEEDED(IDirectInputDevice8_GetDeviceInfo(p->real, &di))) {
        p->inst = di.guidInstance;
        p->vid = LOWORD(di.guidProduct.Data1); p->pid = HIWORD(di.guidProduct.Data1);
        snprintf(p->name, sizeof p->name, "%s", di.tszProductName);
    }
    DIPROPGUIDANDPATH gp; memset(&gp, 0, sizeof gp);
    gp.diph.dwSize = sizeof gp; gp.diph.dwHeaderSize = sizeof gp.diph; gp.diph.dwHow = DIPH_DEVICE;
    if (SUCCEEDED(IDirectInputDevice8_GetProperty(p->real, DIPROP_GUIDANDPATH, &gp.diph)))
        for (WCHAR *w = gp.wszPath; w[0] && w[1] && w[2]; w++)       // "…&IG_00#…" = the DirectInput face of an XInput pad
            if ((w[0] | 32) == 'i' && (w[1] | 32) == 'g' && w[2] == '_') p->xinput = 1;
    IDirectInputDevice8_EnumObjects(p->real, axis_cb, p, DIDFT_AXIS);
    // the guess until an axis pair is seen at rest: Z with Rz is the DirectInput habit
    p->layout = !p->xinput && (p->axes & (A_Z | A_RZ)) == (A_Z | A_RZ) ? L_SONY : L_XBOX;
    if (p->xinput) p->sure = 1;
    describe(p);
}
// Two axes at their lower end at once are triggers let go: a stick's corner does not reach -950 on both.
static void learn(Proxy *p) {
    if (p->sure) return;
    const DIJOYSTATE2 *s = &p->st;
    int four = (p->axes & 15) == 15, was = p->layout;
    if (!four) { p->sure = 1; }
    else if (s->lRx <= REST && s->lRy <= REST) { p->layout = L_SONY; p->sure = 1; }
    else if (s->lZ <= REST && s->lRz <= REST)  { p->layout = L_XBOX; p->sure = 1; }
    if (!p->sure) return;
    describe(p);
    ml_log("[pads] pad %d: %s%s", (int)(p - g_px), p->text, was != p->layout ? " — corrected" : "");
}
static void right_stick(const Proxy *p, LONG *x, LONG *y) {
    *x = p->layout == L_SONY ? p->st.lZ : p->st.lRx;
    *y = p->layout == L_SONY ? p->st.lRz : p->st.lRy;
}
static void triggers(const Proxy *p, double *l, double *r) {        // 0..1
    int two = p->layout == L_SONY ? (p->axes & (A_RX | A_RY)) == (A_RX | A_RY) : (p->axes & (A_Z | A_RZ)) == (A_Z | A_RZ);
    if (two) {
        *l = ((p->layout == L_SONY ? p->st.lRx : p->st.lZ) + 1000) / 2000.0;
        *r = ((p->layout == L_SONY ? p->st.lRy : p->st.lRz) + 1000) / 2000.0;
        if (!p->sure) *l = *r = 0;                                   // nothing reported yet: 0 is not half pressed
    } else {
        LONG z = p->layout == L_XBOX ? p->st.lZ : 0;                 // both on one axis: left +, right -
        *l = z > 0 ? z / 1000.0 : 0; *r = z < 0 ? -z / 1000.0 : 0;
    }
}

// ── the proxy: what retail calls on a pad (0x465850 poll, 0x465190 drop) ──
static HRESULT STDMETHODCALLTYPE px_none(void *t) { (void)t; return E_NOTIMPL; }
static ULONG   STDMETHODCALLTYPE px_release(Proxy *p) { if (p->real) IDirectInputDevice8_Release(p->real); p->real = NULL; return 0; }
static HRESULT STDMETHODCALLTYPE px_acquire(Proxy *p) {
    if (!p->real) return DIERR_UNPLUGGED;
    HRESULT h = IDirectInputDevice8_Acquire(p->real);
    return h == DIERR_INPUTLOST ? DIERR_NOTACQUIRED : h;             // retail repeats INPUTLOST without end
}
static HRESULT STDMETHODCALLTYPE px_unacquire(Proxy *p) { return p->real ? IDirectInputDevice8_Unacquire(p->real) : DI_OK; }
static HRESULT STDMETHODCALLTYPE px_poll(Proxy *p) { return p->real ? IDirectInputDevice8_Poll(p->real) : DI_OK; }
static HRESULT STDMETHODCALLTYPE px_state(Proxy *p, DWORD n, void *out) {
    p->ok = 0;
    if (!p->real || n != sizeof p->st) return DIERR_UNPLUGGED;
    HRESULT h = IDirectInputDevice8_GetDeviceState(p->real, n, &p->st);
    if (FAILED(h)) return h;
    p->ok = 1;
    learn(p);
    DIJOYSTATE2 *o = (DIJOYSTATE2 *)out;
    *o = p->st;
    if (!g_fix) return h;
    double l, r;
    right_stick(p, &o->lRx, &o->lRy);
    triggers(p, &l, &r);
    o->lZ = (LONG)((l - r) * 1000.0); o->lRz = 0;
    if (!g_rstick) o->lRx = o->lRy = 0;
    return h;
}
static const void *VT[32];
static void vt_make(void) {
    // unused entries: retail never calls them (they would unbalance the stack), the slots only must not be NULL
    for (int i = 0; i < 32; i++) VT[i] = (const void *)px_none;
    VT[2] = (const void *)px_release;   VT[7] = (const void *)px_acquire; VT[8] = (const void *)px_unacquire;
    VT[9] = (const void *)px_state;     VT[25] = (const void *)px_poll;
}

// ── plugged in while the game runs ──
typedef struct { GUID g[16]; int n; } Found;
static BOOL CALLBACK found_cb(const DIDEVICEINSTANCEA *di, void *u) {
    Found *f = (Found *)u;
    if (f->n < 16) f->g[f->n++] = di->guidInstance;
    return DIENUM_CONTINUE;
}
static IDirectInputDevice8A *open_pad(IDirectInput8A *din, const GUID *g) {
    IDirectInputDevice8A *d = NULL;
    if (FAILED(IDirectInput8_CreateDevice(din, g, &d, NULL))) return NULL;
    DIPROPRANGE r = { { sizeof r, sizeof r.diph, 0, DIPH_DEVICE }, -1000, 1000 };
    DIPROPDWORD z = { { sizeof z, sizeof z.diph, 0, DIPH_DEVICE }, 100 };
    // retail's own data format object (c_dfDIJoystick2), cooperative level and dead zone: 0x464fd0
    if (FAILED(IDirectInputDevice8_SetDataFormat(d, (LPCDIDATAFORMAT)(uintptr_t)EN_JOYFORMAT)) ||
        FAILED(IDirectInputDevice8_SetCooperativeLevel(d, (HWND)EN_PTR(EN_HWND), DISCL_FOREGROUND | DISCL_NONEXCLUSIVE)) ||
        FAILED(IDirectInputDevice8_SetProperty(d, DIPROP_RANGE, &r.diph))) { IDirectInputDevice8_Release(d); return NULL; }
    IDirectInputDevice8_SetProperty(d, DIPROP_DEADZONE, &z.diph);
    IDirectInputDevice8_Acquire(d);
    return d;
}
static void rescan(void) {
    IDirectInput8A *din = (IDirectInput8A *)EN_PTR(EN_DINPUT);
    Found f; f.n = 0;
    if (!din || FAILED(IDirectInput8_EnumDevices(din, DI8DEVCLASS_GAMECTRL, found_cb, &f, DIEDFL_ATTACHEDONLY))) return;
    for (int i = 0; i < NPAD; i++) {                                 // gone
        Proxy *p = &g_px[i]; int here = 0;
        for (int k = 0; k < f.n; k++) here |= IsEqualGUID(&f.g[k], &p->inst);
        if (p->real && !here) { ml_log("[pads] pad %d gone: %s", i, p->name); px_release(p); p->ok = 0; }
    }
    for (int k = 0; k < f.n; k++) {                                  // new: its old slot if that is free, else the first free one
        int have = 0, to = -1;
        for (int i = 0; i < NPAD; i++) if (g_px[i].real && IsEqualGUID(&f.g[k], &g_px[i].inst)) have = 1;
        if (have) continue;
        for (int i = NPAD - 1; i >= 0; i--) if (!g_px[i].real) to = i;
        for (int i = 0; i < NPAD; i++) if (!g_px[i].real && IsEqualGUID(&f.g[k], &g_px[i].inst)) to = i;
        if (to < 0) break;
        if (!(g_px[to].real = open_pad(din, &f.g[k]))) continue;
        identify(&g_px[to]);
        g_px[to].inst = f.g[k];
        ml_log("[pads] pad %d plugged in: %s", to, g_px[to].text);
    }
}
void pads_device_change(void) { InterlockedExchange(&g_change, (LONG)(GetTickCount() | 1)); }

void pads_before_poll(void) {
    if (!EN_PTR(EN_DINPUT)) return;
    if (!g_wrapped) {
        g_wrapped = 1;
        g_fix = config_get_bool("padfix", 1);
        vt_make();
        int n = EN_I32(EN_NPADS), hot = !ls_active();
        for (int i = 0; i < NPAD; i++) {
            Proxy *p = &g_px[i];
            p->vt = VT;
            p->real = i < n ? (IDirectInputDevice8A *)EN_PTR(EN_PADS + 4 * i) : NULL;
            if (p->real) { identify(p); ml_log("[pads] pad %d: %s%s", i, p->text, g_fix ? "" : " (padfix = 0)"); }
            if (p->real || hot) EN_PTR(EN_PADS + 4 * i) = p;
        }
        if (hot) EN_I32(EN_NPADS) = NPAD;                            // empty slots answer "unplugged"
    }
    LONG c = g_change;
    if (c && !ls_active() && GetTickCount() - (DWORD)c > 400) {      // a pad arrives as several changes
        InterlockedCompareExchange(&g_change, 0, c);
        rescan();
    }
}

void pads_right_stick(int on) { g_rstick = on != 0; }
int  pads_right_stick_on(void) { return g_rstick; }
const char *pads_describe(int i) { return i >= 0 && i < NPAD && g_px[i].real ? g_px[i].text : NULL; }

// ── for mods, in XInput's terms ──
static double dead(double x, double y, double *oy) {                 // radial 0.24, as XInput's
    double m = sqrt(x * x + y * y), d = 0.24;
    if (m <= d) { *oy = 0; return 0; }
    double k = ((m > 1 ? 1 : m) - d) / ((1 - d) * m);
    *oy = y * k; return x * k;
}
static uint16_t xbuttons(const Proxy *p) {
    // DualShock order: square cross circle triangle L1 R1 L2 R2 share options L3 R3; else the Xbox order
    static const uint16_t SONY[12] = { 0x4000, 0x1000, 0x2000, 0x8000, 0x100, 0x200, 0, 0, 0x20, 0x10, 0x40, 0x80 },
                          XBOX[10] = { 0x1000, 0x2000, 0x4000, 0x8000, 0x100, 0x200, 0x20, 0x10, 0x40, 0x80 };
    int sony = p->layout == L_SONY;
    uint16_t b = 0;
    for (int i = 0; i < (sony ? 12 : 10); i++) if (p->st.rgbButtons[i] & 0x80) b |= sony ? SONY[i] : XBOX[i];
    DWORD h = p->st.rgdwPOV[0];
    if (LOWORD(h) != 0xffff) {
        if (h >= 31500 || h <= 4500) b |= 1;
        if (h >= 4500 && h <= 13500) b |= 8;
        if (h >= 13500 && h <= 22500) b |= 2;
        if (h >= 22500 && h <= 31500) b |= 4;
    }
    return b;
}
int pads_get(pad_state *o) {
    int pick = -1;
    for (int i = 0; i < NPAD; i++) {
        const Proxy *p = &g_px[i];
        if (!p->real || !p->ok) continue;
        pad_state t; LONG x, y;
        t.slot = i;
        t.lx = dead(p->st.lX / 1000.0, -p->st.lY / 1000.0, &t.ly);
        right_stick(p, &x, &y);
        t.rx = dead(x / 1000.0, -y / 1000.0, &t.ry);
        triggers(p, &t.lt, &t.rt);
        if (t.lt < 0.12) t.lt = 0;
        if (t.rt < 0.12) t.rt = 0;
        t.buttons = xbuttons(p);
        int used = t.buttons || t.lx || t.ly || t.rx || t.ry || t.lt || t.rt;
        if (pick < 0 || i == g_last || (used && pick != g_last)) { *o = t; pick = i; if (used) g_last = i; }
    }
    return pick >= 0;
}
