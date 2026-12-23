/**
 * Copyright (C) 2015 Patrick Mours. All rights reserved.
 * License: https://github.com/crosire/d3d8to9#license
 */

#include "d3dx9.hpp"
#include "d3d8to9.hpp"

PFN_D3DXAssembleShader D3DXAssembleShader = nullptr;
PFN_D3DXDisassembleShader D3DXDisassembleShader = nullptr;
PFN_D3DXLoadSurfaceFromSurface D3DXLoadSurfaceFromSurface = nullptr;

#ifndef D3D8TO9NOLOG
 // Very simple logging for the purpose of debugging only.
std::ofstream LOG;
#endif

// CML PATCH (see PATCHES.md): the Validate*/DebugSetMute exports and the Direct3DCreate8 export are gone (the
// loader owns d3d8.dll's exports).  The entry takes a ready IDirect3D9 (the loader's shim) and loads D3DX lazily
// and silently: the vertex shaders take the token path (cml_vs_direct.cpp); D3DX9 only backs the text path
// and CopyRects into sysmem.
// `no_d3dx`: behave as on a PC without the DLL; `text`: the vertex shaders through the text path where the DLL is there
static int NoD3DX;
extern int g_cml_vs_force_text;
extern "C" void d3d8to9_options(int no_d3dx, int text) { NoD3DX = no_d3dx; g_cml_vs_force_text = text; }
extern "C" void *d3d8to9_surface9(void *surface8) { return static_cast<Direct3DSurface8 *>(static_cast<IDirect3DSurface8 *>(surface8))->GetProxyInterface(); }
extern "C" int d3d8to9_have_d3dx(void) { return D3DXAssembleShader != nullptr && D3DXLoadSurfaceFromSurface != nullptr; }
extern "C" IDirect3D8 *d3d8to9_create(IDirect3D9 *d3d)
{
	if (d3d == nullptr)
		return nullptr;
	if (!NoD3DX && (!D3DXAssembleShader || !D3DXDisassembleShader || !D3DXLoadSurfaceFromSurface))
	{
		const HMODULE module = LoadLibrary(TEXT("d3dx9_43.dll"));
		if (module != nullptr)
		{
			D3DXAssembleShader = reinterpret_cast<PFN_D3DXAssembleShader>(GetProcAddress(module, "D3DXAssembleShader"));
			D3DXDisassembleShader = reinterpret_cast<PFN_D3DXDisassembleShader>(GetProcAddress(module, "D3DXDisassembleShader"));
			D3DXLoadSurfaceFromSurface = reinterpret_cast<PFN_D3DXLoadSurfaceFromSurface>(GetProcAddress(module, "D3DXLoadSurfaceFromSurface"));
		}
	}
	return new Direct3D8(d3d);
}
