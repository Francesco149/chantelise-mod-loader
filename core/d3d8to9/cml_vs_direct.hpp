// CML addition (not upstream; see PATCHES.md): vs_1_0 / vs_1_1 bytecode, D3D8 → D3D9, without d3dx9_43.dll.
#pragma once
#include <d3d9.h>
#include <vector>

struct CmlVsConst { DWORD reg; DWORD v[4]; };   // a constant of the vertex declaration (D3DVSD_CONST)

// The shader in the form D3D9 validates: dcl_* from the declaration, the declaration's constants as def, every
// temp / colour / texcoord register the shader names first set to c0 (D3D8 let it read them unwritten), then the
// instructions as they are.  false = a construct only the text path rewrites (see the .cpp).
bool cml_vs_direct(const DWORD *fn, const D3DVERTEXELEMENT9 *el, const DWORD *inputs, UINT n,
                   const std::vector<CmlVsConst> &consts, std::vector<DWORD> &out);
extern "C" int cml_vs_stats(int *text);         // shaders made by the direct path; *text = by the D3DX text path
extern int g_cml_vs_direct, g_cml_vs_text, g_cml_vs_force_text;
