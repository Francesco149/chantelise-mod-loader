// core/movie_d3d8.c — see movie_d3d8.h.
#define COBJMACROS
#define CINTERFACE
#include <windows.h>
#include <d3d8.h>
#include "movie_d3d8.h"
#include "d3d8_wrap.h"
#include "engine.h"
#include "loader_internal.h"

static IDirect3DTexture8 *g_tex;
static int   g_w, g_h, g_tw, g_th;
static DWORD g_saved;                 // a state block of everything

#define WRAPPED ((IDirect3DDevice8 *)EN_PTR(EN_DEVICE))
static IDirect3DDevice8 *real(void) { return (IDirect3DDevice8 *)d3dw_real_device(); }

int  movie8_lost(void) { return !WRAPPED || IDirect3DDevice8_TestCooperativeLevel(WRAPPED) != D3D_OK; }
void movie8_present(void) { IDirect3DDevice8_Present(WRAPPED, NULL, NULL, NULL, NULL); }

void *movie8_lock(int w, int h, int *pitch) {
    IDirect3DDevice8 *d = real();
    if (!d) return NULL;
    if (!g_tex) {
        for (g_tw = 1; g_tw < w; g_tw *= 2) { }
        for (g_th = 1; g_th < h; g_th *= 2) { }
        if (FAILED(IDirect3DDevice8_CreateTexture(d, (UINT)g_tw, (UINT)g_th, 1, 0, D3DFMT_X8R8G8B8, D3DPOOL_MANAGED, &g_tex))) { g_tex = NULL; return NULL; }
        g_w = w; g_h = h;
    }
    D3DLOCKED_RECT lr;
    RECT r = { 0, 0, w, h };
    if (FAILED(IDirect3DTexture8_LockRect(g_tex, 0, &lr, &r, 0))) return NULL;
    *pitch = lr.Pitch;
    return lr.pBits;
}
void movie8_unlock(void) { if (g_tex) IDirect3DTexture8_UnlockRect(g_tex, 0); }

void movie8_target(int *w, int *h) {
    IDirect3DSurface8 *bb = NULL;
    D3DSURFACE_DESC sd;
    if (real() && SUCCEEDED(IDirect3DDevice8_GetBackBuffer(real(), 0, D3DBACKBUFFER_TYPE_MONO, &bb))) {
        if (SUCCEEDED(IDirect3DSurface8_GetDesc(bb, &sd))) { *w = (int)sd.Width; *h = (int)sd.Height; }
        IDirect3DSurface8_Release(bb);
    }
}

void movie8_draw(int picture, RECT to) {
    IDirect3DDevice8 *d = real();
    if (!d) return;
    if (!g_saved && FAILED(IDirect3DDevice8_CreateStateBlock(d, D3DSBT_ALL, &g_saved))) g_saved = 0;
    if (g_saved) IDirect3DDevice8_CaptureStateBlock(d, g_saved);
    if (SUCCEEDED(IDirect3DDevice8_BeginScene(d))) {
        IDirect3DDevice8_Clear(d, 0, NULL, D3DCLEAR_TARGET, 0xff000000, 1.0f, 0);
        if (picture && g_tex) {
            static const DWORD RS[][2] = { { D3DRS_ZENABLE, 0 }, { D3DRS_ZWRITEENABLE, 0 }, { D3DRS_ALPHABLENDENABLE, 0 }, { D3DRS_ALPHATESTENABLE, 0 },
                { D3DRS_CULLMODE, D3DCULL_NONE }, { D3DRS_LIGHTING, 0 }, { D3DRS_FOGENABLE, 0 }, { D3DRS_STENCILENABLE, 0 },
                { D3DRS_FILLMODE, D3DFILL_SOLID }, { D3DRS_COLORWRITEENABLE, 15 } };
            static const DWORD TS[][2] = { { D3DTSS_COLOROP, D3DTOP_SELECTARG1 }, { D3DTSS_COLORARG1, D3DTA_TEXTURE }, { D3DTSS_ALPHAOP, D3DTOP_DISABLE },
                { D3DTSS_MINFILTER, D3DTEXF_LINEAR }, { D3DTSS_MAGFILTER, D3DTEXF_LINEAR }, { D3DTSS_MIPFILTER, D3DTEXF_NONE },
                { D3DTSS_ADDRESSU, D3DTADDRESS_CLAMP }, { D3DTSS_ADDRESSV, D3DTADDRESS_CLAMP }, { D3DTSS_TEXCOORDINDEX, 0 },
                { D3DTSS_TEXTURETRANSFORMFLAGS, D3DTTFF_DISABLE } };
            for (unsigned i = 0; i < sizeof RS / sizeof *RS; i++) IDirect3DDevice8_SetRenderState(d, RS[i][0], RS[i][1]);
            for (unsigned i = 0; i < sizeof TS / sizeof *TS; i++) IDirect3DDevice8_SetTextureStageState(d, 0, TS[i][0], TS[i][1]);
            IDirect3DDevice8_SetTextureStageState(d, 1, D3DTSS_COLOROP, D3DTOP_DISABLE);
            IDirect3DDevice8_SetTexture(d, 0, (IDirect3DBaseTexture8 *)g_tex);
            IDirect3DDevice8_SetPixelShader(d, 0);
            IDirect3DDevice8_SetVertexShader(d, D3DFVF_XYZRHW | D3DFVF_TEX1);
            // half a texel in at the right and bottom: the texture is larger than the picture, nothing past it may bleed in
            const float x0 = (float)to.left - 0.5f, y0 = (float)to.top - 0.5f, x1 = (float)to.right - 0.5f, y1 = (float)to.bottom - 0.5f;
            const float u1 = ((float)g_w - 0.5f) / (float)g_tw, v1 = ((float)g_h - 0.5f) / (float)g_th;
            const float v[4][6] = { { x0, y0, 0, 1, 0, 0 }, { x1, y0, 0, 1, u1, 0 }, { x0, y1, 0, 1, 0, v1 }, { x1, y1, 0, 1, u1, v1 } };
            IDirect3DDevice8_DrawPrimitiveUP(d, D3DPT_TRIANGLESTRIP, 2, v, sizeof v[0]);
        }
        IDirect3DDevice8_EndScene(d);
    }
    if (g_saved) IDirect3DDevice8_ApplyStateBlock(d, g_saved);
}

void movie8_drop(void) {
    if (g_tex) { IDirect3DTexture8_Release(g_tex); g_tex = NULL; }
    if (g_saved && real()) IDirect3DDevice8_DeleteStateBlock(real(), g_saved);
    g_saved = 0;
}
