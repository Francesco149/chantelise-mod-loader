// CML addition (not upstream; see PATCHES.md).  The token streams of vs_1_x are the same in D3D8 and D3D9 (no
// instruction lengths below 2.0, relative addressing is one bit); what D3D9's validator wants on top:
//   * dcl_usage for every input register;
//   * no register read before it is written.  The text path sets each named register to c0 first; so do we, within the
//     same 128 instruction slots, in the same order;
//   * m4x3 / m3x3 name exactly .xyz and m3x2 .xy as what they write (D3D8 assemblers leave the full mask; wine and
//     DXVK take it, Microsoft's d3d9.dll refuses the shader).
// Left to the text path (return false): writes to oFog / oPts (scalars: masks and swizzles differ), m*x* whose
// destination is its own first source, an oPos that is never fully written, anything that does not parse.
#include "cml_vs_direct.hpp"

int g_cml_vs_direct, g_cml_vs_text, g_cml_vs_force_text;
extern "C" int cml_vs_stats(int *text) { if (text) *text = g_cml_vs_text; return g_cml_vs_direct; }

static inline DWORD reg_type(DWORD t) { return (t >> 28) & 7; }
static inline DWORD reg_num(DWORD t) { return t & 0x7FF; }
static inline DWORD dst(DWORD type, DWORD num) { return 0x80000000u | (type << 28) | 0x000F0000u | num; }

static UINT slots(DWORD op)
{
	switch (op)
	{
	case D3DSIO_NOP: case D3DSIO_DEF: case D3DSIO_DCL: return 0;
	case D3DSIO_M4x4: case D3DSIO_M3x4: return 4;
	case D3DSIO_M4x3: case D3DSIO_M3x3: return 3;
	case D3DSIO_M3x2: return 2;
	case D3DSIO_EXP: case D3DSIO_LOG: return 10;
	case D3DSIO_FRC: return 3;
	default: return 1;
	}
}

bool cml_vs_direct(const DWORD *fn, const D3DVERTEXELEMENT9 *el, const DWORD *inputs, UINT n,
                   const std::vector<CmlVsConst> &consts, std::vector<DWORD> &out)
{
	std::vector<DWORD> defs, code;
	DWORD temps = 0, colours = 0, coords = 0, posmask = 0, own[8] = {};
	UINT used = 0;
	const DWORD *p = fn + 1;

	for (UINT guard = 0; (*p & 0xFFFF) != D3DSIO_END; ++guard)
	{
		const DWORD ins = *p, op = ins & D3DSI_OPCODE_MASK;
		if (guard > 4096 || (ins & 0x80000000u))
			return false;
		if (op == D3DSIO_COMMENT)
		{
			p += 1 + ((ins & D3DSI_COMMENTSIZE_MASK) >> D3DSI_COMMENTSIZE_SHIFT);
			continue;
		}
		if (op == D3DSIO_DEF)
		{
			defs.insert(defs.end(), p, p + 6);
			own[(reg_num(p[1]) >> 5) & 7] |= 1u << (reg_num(p[1]) & 31);
			p += 6;
			continue;
		}
		if (op == D3DSIO_DCL)
			return false;
		const DWORD *arg = p + 1, *e = arg;
		while (*e & 0x80000000u)
			++e;
		for (const DWORD *a = arg; a < e; ++a)
			if (reg_type(*a) == D3DSPR_TEMP)
				temps |= 1u << (reg_num(*a) & 31);
		if (e > arg)
		{
			const DWORD mask = (*arg >> 16) & 15;
			switch (reg_type(*arg))
			{
			case D3DSPR_RASTOUT: if (reg_num(*arg) != 0) return false; posmask |= mask; break;
			case D3DSPR_ATTROUT: colours |= 1u << (reg_num(*arg) & 31); break;
			case D3DSPR_TEXCRDOUT: coords |= 1u << (reg_num(*arg) & 31); break;
			}
			if (op >= D3DSIO_M4x4 && op <= D3DSIO_M3x2 && e > arg + 1 &&
			    reg_type(arg[0]) == reg_type(arg[1]) && reg_num(arg[0]) == reg_num(arg[1]))
				return false;
		}
		code.push_back(ins & 0x0000FFFFu);
		code.insert(code.end(), arg, e);
		if (e > arg && (op == D3DSIO_M4x3 || op == D3DSIO_M3x3 || op == D3DSIO_M3x2))
			code[code.size() - (e - arg)] &= op == D3DSIO_M3x2 ? ~0x000C0000u : ~0x00080000u;
		used += slots(op);
		p = e;
	}
	if (posmask != 15)
		return false;

	out.clear();
	out.push_back(D3DVS_VERSION(1, 1));
	for (UINT k = 0; k < n; ++k)
	{
		out.push_back(D3DSIO_DCL);
		out.push_back(0x80000000u | el[k].Usage | (static_cast<DWORD>(el[k].UsageIndex) << D3DSP_DCL_USAGEINDEX_SHIFT));
		out.push_back(dst(D3DSPR_INPUT, inputs[k]));
	}
	for (const CmlVsConst &c : consts)
	{
		if (c.reg < 256 && (own[c.reg >> 5] & (1u << (c.reg & 31))))
			continue;
		out.push_back(D3DSIO_DEF);
		out.push_back(dst(D3DSPR_CONST, c.reg));
		out.insert(out.end(), c.v, c.v + 4);
	}
	out.insert(out.end(), defs.begin(), defs.end());

	const auto preset = [&](DWORD type, DWORD set, UINT count) {
		for (UINT j = count; j-- > 0;)   // the text path's order, so both give the same tokens
			if ((set & (1u << j)) && used < 128)
			{
				++used;
				out.push_back(D3DSIO_MOV);
				out.push_back(dst(type, j));
				out.push_back(0x80000000u | (D3DSPR_CONST << 28) | D3DSP_NOSWIZZLE);
			}
	};
	preset(D3DSPR_TEMP, temps, 12);
	preset(D3DSPR_ATTROUT, colours, 2);
	preset(D3DSPR_TEXCRDOUT, coords, 8);
	out.insert(out.end(), code.begin(), code.end());
	out.push_back(D3DSIO_END);
	return true;
}
