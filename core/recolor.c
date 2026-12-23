// core/recolor.c — region recolour.  See recolor.h.
#include "recolor.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

#define MAX_SEEDS 48
#define MAX_IMAGES 64
#define MAX_ISEEDS 96
#define MAX_RECTS 256
#define MAX_BLOBS 8
#define MAX_LINES 8
#define MAX_THIN 8

typedef struct { float L, a, b, tol; } seed_t;
typedef struct { char id[32], name[64]; float lw; int hidden, nseed; seed_t seed[MAX_SEEDS]; int has_base; float base[3]; } region_t;
typedef struct { int region, kind, x0, y0, x1, y1; } rect_t;          // kind 0 only, 1 not, 2 none, 3 shade
typedef struct {
    char glob[128];
    unsigned drop;                                                     // regions whose global seeds don't apply
    int nseed; struct { int region; seed_t s; } seed[MAX_ISEEDS];
    int nrect; rect_t rect[MAX_RECTS];
    int cel, radius, chr, frame, whole;                                // chr / whole: -1 = not set
    int nblob; struct { int big, small, area; float y; } blob[MAX_BLOBS];
    int nthin; struct { uint8_t c[3]; int region, near; } thin[MAX_THIN];
    int tint;                                                          // 0xrrggbb, -1 = none
    unsigned has_base; float base[RR_MAX_REGIONS][3];
} image_t;
struct rr_rules { int nreg, nimg, nline; uint8_t line[MAX_LINES][3]; region_t reg[RR_MAX_REGIONS]; image_t *img[MAX_IMAGES]; };

// ---- colour -------------------------------------------------------------------------------------------------
static float g_lin[256];
static int g_lin_ok;
static void lin_init(void) {
    if (g_lin_ok) return;
    for (int i = 0; i < 256; i++) {
        float c = i / 255.0f;
        g_lin[i] = c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f);
    }
    g_lin_ok = 1;
}
static float lab_f(float t) { return t > 0.008856f ? cbrtf(t) : 7.787f * t + 16.0f / 116.0f; }
static float lab_finv(float t) { float t3 = t * t * t; return t3 > 0.008856f ? t3 : (t - 16.0f / 116.0f) / 7.787f; }
static int to8(float c) {
    c = c <= 0.0031308f ? 12.92f * c : 1.055f * powf(c > 0 ? c : 0, 1 / 2.4f) - 0.055f;
    int v = (int)lroundf(c * 255.0f);
    return v < 0 ? 0 : v > 255 ? 255 : v;
}
void rr_rgb_to_lab(int R, int G, int B, float *L, float *a, float *b) {
    lin_init();
    float r = g_lin[R & 255], g = g_lin[G & 255], bl = g_lin[B & 255];
    float x = (0.4124f * r + 0.3576f * g + 0.1805f * bl) / 0.95047f;
    float y =  0.2126f * r + 0.7152f * g + 0.0722f * bl;
    float z = (0.0193f * r + 0.1192f * g + 0.9505f * bl) / 1.08883f;
    float fx = lab_f(x), fy = lab_f(y), fz = lab_f(z);
    *L = 116 * fy - 16; *a = 500 * (fx - fy); *b = 200 * (fy - fz);
}
void rr_lab_to_rgb(float L, float a, float b, int *R, int *G, int *B) {
    float fy = (L + 16) / 116, fx = fy + a / 500, fz = fy - b / 200;
    float x = lab_finv(fx) * 0.95047f, y = lab_finv(fy), z = lab_finv(fz) * 1.08883f;
    *R = to8( 3.2406f * x - 1.5372f * y - 0.4986f * z);
    *G = to8(-0.9689f * x + 1.8758f * y + 0.0415f * z);
    *B = to8( 0.0557f * x - 0.2040f * y + 1.0570f * z);
}

// per-call memo: pictures reuse few colours (the field sheet: ~90), the LAB maths is the cost
#define MEMO_BITS 16
typedef struct { uint64_t key; float v[3]; } memo_t;   // key 0 = empty (keys carry bit 63)
static float *memo_get(memo_t *m, uint64_t key) {
    if (!m) return NULL;
    key |= 1ull << 63;
    unsigned i = (unsigned)((key * 0x9E3779B97F4A7C15ull) >> (64 - MEMO_BITS));
    for (int n = 0; n < 8; n++, i = (i + 1) & ((1u << MEMO_BITS) - 1)) {
        if (m[i].key == key) return m[i].v;
        if (!m[i].key) { m[i].key = key; m[i].v[0] = NAN; return m[i].v; }
    }
    return NULL;
}
static void lab_memo(memo_t *m, const uint8_t *p, float *L, float *A, float *B) {
    float *c = memo_get(m, (uint64_t)p[0] << 16 | p[1] << 8 | p[2]);
    if (c && !isnan(c[0])) { *L = c[0]; *A = c[1]; *B = c[2]; return; }
    rr_rgb_to_lab(p[0], p[1], p[2], L, A, B);
    if (c) { c[0] = *L; c[1] = *A; c[2] = *B; }
}

// ---- rules --------------------------------------------------------------------------------------------------
static int find_region(const rr_rules *r, const char *id) {
    for (int i = 0; i < r->nreg; i++) if (!strcmp(r->reg[i].id, id)) return i;
    return -1;
}
void rr_free(rr_rules *r) {
    if (!r) return;
    for (int i = 0; i < r->nimg; i++) free(r->img[i]);
    free(r);
}
#define FAIL(...) do { snprintf(err, errlen, __VA_ARGS__); rr_free(r); return NULL; } while (0)

rr_rules *rr_parse(const char *text, char *err, int errlen) {
    char dummy[8];
    if (!err) { err = dummy; errlen = sizeof dummy; }
    err[0] = 0;
    rr_rules *r = calloc(1, sizeof *r);
    if (!r) { snprintf(err, errlen, "out of memory"); return NULL; }
    image_t *cur = NULL;
    int lineno = 0;
    const char *p = text;
    while (p && *p) {
        const char *e = strchr(p, '\n');
        size_t n = e ? (size_t)(e - p) : strlen(p);
        char line[512];
        if (n >= sizeof line) n = sizeof line - 1;
        memcpy(line, p, n); line[n] = 0;
        p = e ? e + 1 : NULL;
        lineno++;
        char line_raw[512];
        memcpy(line_raw, line, sizeof line_raw);
        char *h = strchr(line, '#'); if (h) *h = 0;
        char kw[16] = "", a1[128] = "";
        int off = 0;
        if (sscanf(line, " %15s%n", kw, &off) != 1) continue;
        const char *rest = line + off;
        float v[5]; int iv[4];
        if (!strcmp(kw, "region")) {
            int o2 = 0;
            if (sscanf(rest, " %31s%n", a1, &o2) != 1) FAIL("line %d: region ID name", lineno);
            if (r->nreg >= RR_MAX_REGIONS) FAIL("line %d: too many regions", lineno);
            if (find_region(r, a1) >= 0) FAIL("line %d: region %s twice", lineno, a1);
            region_t *g = &r->reg[r->nreg++];
            snprintf(g->id, sizeof g->id, "%s", a1);
            const char *nm = rest + o2;
            while (*nm == ' ' || *nm == '\t') nm++;
            snprintf(g->name, sizeof g->name, "%s", *nm ? nm : a1);
            size_t k = strlen(g->name);
            while (k && isspace((unsigned char)g->name[k - 1])) g->name[--k] = 0;
            g->lw = 0.5f;
            g->hidden = !strncmp(a1, "keep", 4);
        } else if (!strcmp(kw, "seed")) {
            if (sscanf(rest, " %127s %f %f %f %f", a1, &v[0], &v[1], &v[2], &v[3]) != 5 || v[3] <= 0)
                FAIL("line %d: seed ID L a b tol", lineno);
            int ri = find_region(r, a1);
            if (ri < 0) FAIL("line %d: unknown region %s", lineno, a1);
            seed_t s = { v[0], v[1], v[2], v[3] };
            if (cur) {
                if (cur->nseed >= MAX_ISEEDS) FAIL("line %d: too many image seeds", lineno);
                cur->seed[cur->nseed].region = ri; cur->seed[cur->nseed++].s = s;
            } else {
                region_t *g = &r->reg[ri];
                if (g->nseed >= MAX_SEEDS) FAIL("line %d: too many seeds", lineno);
                g->seed[g->nseed++] = s;
            }
        } else if (!strcmp(kw, "tone")) {            // a seed written as the colour itself
            unsigned c; float tol = 3.0f;
            int hash = 0;
            const char *raw = line_raw + off;        // '#' starts a comment in every other line
            if (sscanf(raw, " %127s #%6x%n %f", a1, &c, &hash, &tol) < 2 || tol <= 0) FAIL("line %d: tone ID #rrggbb [tol]", lineno);
            int ri = find_region(r, a1);
            if (ri < 0) FAIL("line %d: unknown region %s", lineno, a1);
            seed_t s; s.tol = tol;
            rr_rgb_to_lab(c >> 16 & 255, c >> 8 & 255, c & 255, &s.L, &s.a, &s.b);
            if (cur) {
                if (cur->nseed >= MAX_ISEEDS) FAIL("line %d: too many image seeds", lineno);
                cur->seed[cur->nseed].region = ri; cur->seed[cur->nseed++].s = s;
            } else {
                region_t *g = &r->reg[ri];
                if (g->nseed >= MAX_SEEDS) FAIL("line %d: too many seeds", lineno);
                g->seed[g->nseed++] = s;
            }
        } else if (!strcmp(kw, "like")) {            // an earlier block's tones and bases (not its rects)
            int k = 0;
            if (!cur || sscanf(rest, " %127s", a1) != 1) FAIL("line %d: like GLOB (inside an image block)", lineno);
            while (k < r->nimg - 1 && strcmp(r->img[k]->glob, a1)) k++;
            if (k >= r->nimg - 1) FAIL("line %d: no earlier block %s", lineno, a1);
            const image_t *o = r->img[k];
            if (cur->nseed + o->nseed > MAX_ISEEDS) FAIL("line %d: too many image seeds", lineno);
            memcpy(cur->seed + cur->nseed, o->seed, (size_t)o->nseed * sizeof o->seed[0]);
            cur->nseed += o->nseed;
            for (int g = 0; g < o->nthin && cur->nthin < MAX_THIN; g++) cur->thin[cur->nthin++] = o->thin[g];
            for (int g = 0; g < r->nreg; g++) if (o->has_base & (1u << g)) memcpy(cur->base[g], o->base[g], sizeof cur->base[g]);
            cur->has_base |= o->has_base;
        } else if (!strcmp(kw, "base")) {
            unsigned c;
            if (sscanf(line_raw + off, " %127s #%6x", a1, &c) != 2) FAIL("line %d: base ID #rrggbb", lineno);
            int ri = find_region(r, a1);
            if (ri < 0) FAIL("line %d: unknown region %s", lineno, a1);
            float *q = cur ? cur->base[ri] : r->reg[ri].base;
            rr_rgb_to_lab(c >> 16 & 255, c >> 8 & 255, c & 255, &q[0], &q[1], &q[2]);
            if (cur) cur->has_base |= 1u << ri; else r->reg[ri].has_base = 1;
        } else if (!strcmp(kw, "thin")) {
            unsigned c; char a2[128];
            if (!cur || cur->nthin >= MAX_THIN || sscanf(line_raw + off, " %127s #%6x %127s", a1, &c, a2) != 3)
                FAIL("line %d: thin ID #rrggbb NEAR (inside an image block)", lineno);
            int g1 = find_region(r, a1), g2 = find_region(r, a2);
            if (g1 < 0 || g2 < 0) FAIL("line %d: unknown region", lineno);
            uint8_t *q = cur->thin[cur->nthin].c;
            q[0] = (uint8_t)(c >> 16); q[1] = (uint8_t)(c >> 8); q[2] = (uint8_t)c;
            cur->thin[cur->nthin].region = g1; cur->thin[cur->nthin++].near = g2;
        } else if (!strcmp(kw, "tint")) {
            unsigned c;
            if (!cur || sscanf(line_raw + off, " #%6x", &c) != 1) FAIL("line %d: tint #rrggbb (inside an image block)", lineno);
            cur->tint = (int)c;
        } else if (!strcmp(kw, "line")) {
            unsigned c;
            if (sscanf(line_raw + off, " #%6x", &c) != 1 || r->nline >= MAX_LINES) FAIL("line %d: line #rrggbb (at most %d)", lineno, MAX_LINES);
            uint8_t *q = r->line[r->nline++];
            q[0] = (uint8_t)(c >> 16); q[1] = (uint8_t)(c >> 8); q[2] = (uint8_t)c;
        } else if (!strcmp(kw, "cel")) {
            if (!cur || sscanf(rest, " %d", &iv[0]) != 1 || iv[0] < 0 || iv[0] > 8) FAIL("line %d: cel RADIUS (0..8, inside an image block)", lineno);
            cur->cel = 1; cur->radius = iv[0];
        } else if (!strcmp(kw, "sheet")) {
            if (!cur || sscanf(rest, " %d %d", &iv[0], &iv[1]) != 2 || iv[0] < 0 || iv[1] < 8 || iv[1] > 256 || iv[1] % 8)
                FAIL("line %d: sheet CHR FRAME (inside an image block)", lineno);
            cur->cel = 1; cur->chr = iv[0]; cur->frame = iv[1];
        } else if (!strcmp(kw, "whole")) {
            if (!cur || sscanf(rest, " %127s", a1) != 1) FAIL("line %d: whole ID (inside an image block)", lineno);
            cur->whole = find_region(r, a1);
            if (cur->whole < 0) FAIL("line %d: unknown region %s", lineno, a1);
            cur->cel = 1;
        } else if (!strcmp(kw, "blob")) {
            char a2[128];
            if (!cur || sscanf(rest, " %127s %127s %d %f", a1, a2, &iv[0], &v[0]) != 4 || cur->nblob >= MAX_BLOBS)
                FAIL("line %d: blob BIG SMALL AREA Y (inside an image block)", lineno);
            int b1 = find_region(r, a1), b2 = find_region(r, a2);
            if (b1 < 0 || b2 < 0) FAIL("line %d: unknown region", lineno);
            cur->blob[cur->nblob].big = b1; cur->blob[cur->nblob].small = b2;
            cur->blob[cur->nblob].area = iv[0]; cur->blob[cur->nblob++].y = v[0];
        } else if (!strcmp(kw, "drop")) {
            if (!cur || sscanf(rest, " %127s", a1) != 1) FAIL("line %d: drop ID (inside an image block)", lineno);
            int ri = find_region(r, a1);
            if (ri < 0) FAIL("line %d: unknown region %s", lineno, a1);
            cur->drop |= 1u << ri;
        } else if (!strcmp(kw, "lw")) {
            if (sscanf(rest, " %127s %f", a1, &v[0]) != 2) FAIL("line %d: lw ID w", lineno);
            int ri = find_region(r, a1);
            if (ri < 0) FAIL("line %d: unknown region %s", lineno, a1);
            r->reg[ri].lw = v[0];
        } else if (!strcmp(kw, "image")) {
            if (sscanf(rest, " %127s", a1) != 1) FAIL("line %d: image GLOB", lineno);
            if (r->nimg >= MAX_IMAGES) FAIL("line %d: too many images", lineno);
            cur = calloc(1, sizeof *cur);
            if (!cur) FAIL("out of memory");
            cur->chr = cur->whole = cur->tint = -1;
            r->img[r->nimg++] = cur;
            for (char *c = a1; *c; c++) *c = *c == '\\' ? '/' : (char)tolower((unsigned char)*c);
            snprintf(cur->glob, sizeof cur->glob, "%s", a1);
        } else if (!strcmp(kw, "only") || !strcmp(kw, "not") || !strcmp(kw, "none") || !strcmp(kw, "shade")) {
            if (!cur) FAIL("line %d: %s outside an image block", lineno, kw);
            if (cur->nrect >= MAX_RECTS) FAIL("line %d: too many rects", lineno);
            rect_t *q = &cur->rect[cur->nrect];
            if (!strcmp(kw, "none") || !strcmp(kw, "shade")) {
                if (sscanf(rest, " %d %d %d %d", &iv[0], &iv[1], &iv[2], &iv[3]) != 4) FAIL("line %d: %s x0 y0 x1 y1", lineno, kw);
                q->region = -1; q->kind = kw[0] == 'n' ? 2 : 3;
            } else {
                if (sscanf(rest, " %127s %d %d %d %d", a1, &iv[0], &iv[1], &iv[2], &iv[3]) != 5)
                    FAIL("line %d: %s ID x0 y0 x1 y1", lineno, kw);
                q->region = find_region(r, a1);
                if (q->region < 0) FAIL("line %d: unknown region %s", lineno, a1);
                q->kind = kw[0] == 'o' ? 0 : 1;
            }
            q->x0 = iv[0]; q->y0 = iv[1]; q->x1 = iv[2]; q->y1 = iv[3];
            cur->nrect++;
        } else FAIL("line %d: unknown directive %s", lineno, kw);
    }
    if (!r->nreg) FAIL("no regions");
    return r;
}

int rr_regions(const rr_rules *r) { return r ? r->nreg : 0; }
const char *rr_region_id(const rr_rules *r, int i) { return r && i >= 0 && i < r->nreg ? r->reg[i].id : NULL; }
const char *rr_region_name(const rr_rules *r, int i) { return r && i >= 0 && i < r->nreg ? r->reg[i].name : NULL; }
int rr_region_hidden(const rr_rules *r, int i) { return r && i >= 0 && i < r->nreg ? r->reg[i].hidden : 0; }
int rr_images(const rr_rules *r) { return r ? r->nimg : 0; }
const char *rr_image_glob(const rr_rules *r, int i) { return r && i >= 0 && i < r->nimg ? r->img[i]->glob : NULL; }

static int glob_match(const char *g, const char *s) {
    for (; *g; g++, s++) {
        if (*g == '*') {
            for (g++; ; s++) { if (glob_match(g, s)) return 1; if (!*s) return 0; }
        }
        if (!*s || (*g != '?' && *g != *s)) return 0;
    }
    return !*s;
}
int rr_match(const rr_rules *r, const char *path) {
    if (!r || !path) return -1;
    for (int i = 0; i < r->nimg; i++) if (glob_match(r->img[i]->glob, path)) return i;
    return -1;
}

// ---- segment ------------------------------------------------------------------------------------------------
int rr_segment(const rr_rules *r, int image, const uint8_t *rgba, int w, int h, uint8_t *seg, uint8_t *wt) {
    if (!r || image < 0 || image >= r->nimg) return 0;
    const image_t *im = r->img[image];
    // per region: its seeds for this image, its rect rules
    const seed_t *sp[RR_MAX_REGIONS][MAX_SEEDS + MAX_ISEEDS];
    int ns[RR_MAX_REGIONS], has_only[RR_MAX_REGIONS];
    for (int g = 0; g < r->nreg; g++) {
        ns[g] = 0; has_only[g] = 0;
        for (int k = 0; k < im->nseed; k++) if (im->seed[k].region == g) sp[g][ns[g]++] = &im->seed[k].s;
        if (!(im->drop & (1u << g))) for (int k = 0; k < r->reg[g].nseed; k++) sp[g][ns[g]++] = &r->reg[g].seed[k];
        for (int k = 0; k < im->nrect; k++) if (im->rect[k].kind == 0 && im->rect[k].region == g) has_only[g] = 1;
    }
    int count = 0;
    memo_t *memo = calloc(1u << MEMO_BITS, sizeof *memo);
    memo_t *cls = calloc(1u << MEMO_BITS, sizeof *cls);   // (colour, allowed set) → region, weight
    for (int y = 0; y < h; y++) {
        // rects that touch this row
        const rect_t *rows[MAX_RECTS]; int nr = 0;
        for (int k = 0; k < im->nrect; k++) if (y >= im->rect[k].y0 && y < im->rect[k].y1) rows[nr++] = &im->rect[k];
        for (int x = 0; x < w; x++) {
            size_t i = (size_t)y * w + x;
            const uint8_t *p = rgba + i * 4;
            seg[i] = RR_NONE; wt[i] = 0;
            if (p[3] == 0 || (p[0] == 0 && p[1] == 255 && p[2] == 0)) continue;
            unsigned allow = (1u << r->nreg) - 1, inside_only = 0;
            int blocked = 0;
            for (int k = 0; k < nr; k++) {
                const rect_t *q = rows[k];
                if (x < q->x0 || x >= q->x1) continue;
                if (q->kind == 2) { blocked = 1; break; }
                if (q->kind == 3) continue;
                if (q->kind == 1) allow &= ~(1u << q->region);
                else inside_only |= 1u << q->region;
            }
            if (blocked) continue;
            for (int g = 0; g < r->nreg; g++) if (has_only[g] && !(inside_only & (1u << g))) allow &= ~(1u << g);
            if (!allow) continue;
            float *cc = memo_get(cls, ((uint64_t)allow << 24) ^ ((uint64_t)p[0] << 16 | p[1] << 8 | p[2]));
            if (cc && !isnan(cc[0])) {
                if (cc[0] >= 0) {
                    seg[i] = (uint8_t)cc[0]; wt[i] = (uint8_t)cc[1];
                    if (!r->reg[seg[i]].hidden) count++;
                }
                continue;
            }
            float L, A, B;
            lab_memo(memo, p, &L, &A, &B);
            float best = 1.0f; int bg = -1;
            for (int g = 0; g < r->nreg; g++) {
                if (!(allow & (1u << g))) continue;
                float lw = r->reg[g].lw;
                for (int k = 0; k < ns[g]; k++) {
                    const seed_t *s = sp[g][k];
                    float dL = (L - s->L) * lw, da = A - s->a, db = B - s->b;
                    float d = sqrtf(dL * dL + da * da + db * db) / s->tol;
                    if (d < best) { best = d; bg = g; }
                }
            }
            if (bg < 0) { if (cc) cc[0] = -1; continue; }
            float t = best <= 0.6f ? 0.0f : (best - 0.6f) / 0.4f;
            float wv = 1.0f - t * t * (3 - 2 * t);
            seg[i] = (uint8_t)bg; wt[i] = (uint8_t)lroundf(wv * 255.0f);
            if (cc) { cc[0] = bg; cc[1] = wt[i]; }
            if (!r->reg[bg].hidden) count++;
        }
    }
    free(memo); free(cls);
    return count;
}

// ---- apply --------------------------------------------------------------------------------------------------
int rr_apply(const rr_rules *r, const uint8_t *seg, const uint8_t *wt, uint8_t *rgba, int w, int h,
             const rr_target *t) {
    if (!r) return 0;
    int any = 0;
    for (int g = 0; g < r->nreg; g++) if (t[g].on && !r->reg[g].hidden) any = 1;
    if (!any) return 0;
    size_t np = (size_t)w * h;
    memo_t *memo = calloc(1u << MEMO_BITS, sizeof *memo);
    memo_t *out = calloc(1u << MEMO_BITS, sizeof *out);   // (colour, region, weight) → new colour
    double sum[RR_MAX_REGIONS][4] = { { 0 } };
    for (size_t i = 0; i < np; i++) {
        if (seg[i] == RR_NONE || wt[i] < 128 || !t[seg[i]].on) continue;
        float L, A, B;
        lab_memo(memo, rgba + i * 4, &L, &A, &B);
        double k = wt[i] / 255.0;
        sum[seg[i]][0] += L * k; sum[seg[i]][1] += A * k; sum[seg[i]][2] += B * k; sum[seg[i]][3] += k;
    }
    struct { float mL, ma, mb, rot_c, rot_s, scale; int rot; } m[RR_MAX_REGIONS];
    for (int g = 0; g < r->nreg; g++) {
        double k = sum[g][3] > 0 ? sum[g][3] : 1;
        m[g].mL = (float)(sum[g][0] / k); m[g].ma = (float)(sum[g][1] / k); m[g].mb = (float)(sum[g][2] / k);
        if (m[g].mL < 1) m[g].mL = 1;
        if (m[g].mL > 99) m[g].mL = 99;
        float mc = hypotf(m[g].ma, m[g].mb), tc = hypotf(t[g].a, t[g].b);
        m[g].rot = mc > 4.0f;
        if (m[g].rot) {
            float ang = atan2f(t[g].b, t[g].a) - atan2f(m[g].mb, m[g].ma);
            m[g].rot_c = cosf(ang); m[g].rot_s = sinf(ang); m[g].scale = tc / mc;
        }
    }
    int changed = 0;
    for (size_t i = 0; i < np; i++) {
        int g = seg[i];
        if (g == RR_NONE || !wt[i] || !t[g].on || r->reg[g].hidden) continue;
        uint8_t *p = rgba + i * 4;
        float *oc = memo_get(out, (uint64_t)p[0] << 16 | p[1] << 8 | p[2] | (uint64_t)g << 24 | (uint64_t)wt[i] << 32);
        if (oc && !isnan(oc[0])) {
            if (p[0] != (uint8_t)oc[0] || p[1] != (uint8_t)oc[1] || p[2] != (uint8_t)oc[2]) changed++;
            p[0] = (uint8_t)oc[0]; p[1] = (uint8_t)oc[1]; p[2] = (uint8_t)oc[2];
            continue;
        }
        float L, A, B;
        lab_memo(memo, p, &L, &A, &B);
        float mL = m[g].mL, tL = t[g].L, nL;
        nL = L <= mL ? L * (tL / mL) : tL + (L - mL) * ((100 - tL) / (100 - mL));
        float na, nb;
        if (m[g].rot) {
            na = (A * m[g].rot_c - B * m[g].rot_s) * m[g].scale;
            nb = (A * m[g].rot_s + B * m[g].rot_c) * m[g].scale;
        } else { na = t[g].a + (A - m[g].ma); nb = t[g].b + (B - m[g].mb); }
        float k = wt[i] / 255.0f;
        nL = L + (nL - L) * k; na = A + (na - A) * k; nb = B + (nb - B) * k;
        int R, G, Bb;
        rr_lab_to_rgb(nL, na, nb, &R, &G, &Bb);
        if (R != p[0] || G != p[1] || Bb != p[2]) changed++;
        p[0] = (uint8_t)R; p[1] = (uint8_t)G; p[2] = (uint8_t)Bb;
        if (oc) { oc[0] = (float)R; oc[1] = (float)G; oc[2] = (float)Bb; }
    }
    free(memo); free(out);
    return changed ? changed : 1;   // a target set ⇒ the caller re-encodes even if no pixel moved
}

// ---- plans: segmentation kept apart from the colours, so a colour change is only the second half ---------------
typedef struct { uint32_t i; uint8_t ra, rb, w, a[3], b[3]; } mix_t;   // pixel = w/255 of a + the rest of b
struct rr_plan { int w, h, cel, image; uint8_t *seg, *wt; mix_t *mix; size_t nmix, cap; };

void rr_plan_free(rr_plan *p) { if (p) { free(p->seg); free(p->wt); free(p->mix); free(p); } }
size_t rr_plan_bytes(const rr_plan *p) { return p ? (size_t)p->w * p->h * (p->wt ? 2 : 1) + p->cap * sizeof(mix_t) : 0; }

typedef struct {
    const rr_rules *r; const image_t *im;
    const seed_t *sp[RR_MAX_REGIONS][MAX_SEEDS + MAX_ISEEDS];
    uint8_t rgb[RR_MAX_REGIONS][MAX_SEEDS + MAX_ISEEDS][3];
    int ns[RR_MAX_REGIONS]; unsigned only;
    memo_t *memo, *cls;
} cel_t;

// the region of a flat tone: nearest seed within its tolerance
static int cel_class(cel_t *c, const uint8_t *p, unsigned allow) {
    float *cc = memo_get(c->cls, ((uint64_t)allow << 24) ^ ((uint64_t)p[0] << 16 | p[1] << 8 | p[2]));
    if (cc && !isnan(cc[0])) return (int)cc[0];
    float L, A, B, best = 1.0f; int bg = RR_NONE;
    lab_memo(c->memo, p, &L, &A, &B);
    for (int g = 0; g < c->r->nreg; g++) {
        if (!(allow & (1u << g))) continue;
        for (int k = 0; k < c->ns[g]; k++) {
            const seed_t *s = c->sp[g][k];
            float dL = L - s->L, da = A - s->a, db = B - s->b, d = sqrtf(dL * dL + da * da + db * db) / s->tol;
            if (d < best) { best = d; bg = g; }
        }
    }
    if (cc) cc[0] = (float)bg;
    return bg;
}

static void blobs(const image_t *im, uint8_t *seg, const uint8_t *px, int w, int h) {
    size_t n = (size_t)w * h;
    int top = h, bot = -1;
    for (size_t i = 0; i < n; i++) if (px[i * 4 + 3]) { int y = (int)(i / w); if (y < top) top = y; if (y > bot) bot = y; }
    if (bot < 0) return;
    uint8_t *seen = calloc(n, 1);
    int *q = malloc(n * sizeof *q);
    for (int b = 0; seen && q && b < im->nblob; b++) {
        memset(seen, 0, n);
        for (size_t s = 0; s < n; s++) {
            if (seen[s] || seg[s] != im->blob[b].big) continue;
            int head = 0, tail = 0; double sy = 0;
            q[tail++] = (int)s; seen[s] = 1;
            while (head < tail) {
                int i = q[head++], x = i % w, y = i / w;
                sy += y;
                for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
                    int nx = x + dx, ny = y + dy;
                    if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
                    int j = ny * w + nx;
                    if (!seen[j] && seg[j] == im->blob[b].big) { seen[j] = 1; q[tail++] = j; }
                }
            }
            double at = (sy / tail - top) / (bot - top + 1);
            if (tail < im->blob[b].area && (im->blob[b].y >= 0 ? at > im->blob[b].y : at < -im->blob[b].y))
                for (int k = 0; k < tail; k++) seg[q[k]] = (uint8_t)im->blob[b].small;
        }
    }
    free(seen); free(q);
}

static int plan_mix(rr_plan *p, mix_t m) {
    if (p->nmix == p->cap) {
        size_t c = p->cap ? p->cap * 2 : 4096;
        mix_t *n = realloc(p->mix, c * sizeof *n);
        if (!n) return 0;
        p->mix = n; p->cap = c;
    }
    p->mix[p->nmix++] = m;
    return 1;
}

// one canvas (a picture or a frame of a sheet): seg filled, mixes appended with their index in this canvas
static void cel_segment(cel_t *c, rr_plan *p, const uint8_t *px, int w, int h, uint8_t *seg) {
    const image_t *im = c->im;
    const rr_rules *r = c->r;
    size_t n = (size_t)w * h;
#define CLEAR(q) ((q)[3] == 0 || ((q)[0] == 0 && (q)[1] == 255 && (q)[2] == 0))
    for (int y = 0; y < h; y++) {
        const rect_t *rows[MAX_RECTS]; int nr = 0;
        for (int k = 0; k < im->nrect; k++) if (y >= im->rect[k].y0 && y < im->rect[k].y1) rows[nr++] = &im->rect[k];
        for (int x = 0; x < w; x++) {
            size_t i = (size_t)y * w + x;
            const uint8_t *q = px + i * 4;
            seg[i] = RR_NONE;
            if (CLEAR(q)) continue;
            unsigned allow = (1u << r->nreg) - 1, in = 0;
            int blocked = 0;
            for (int k = 0; k < nr; k++) {
                if (x < rows[k]->x0 || x >= rows[k]->x1) continue;
                if (rows[k]->kind == 2) { blocked = 1; break; }
                if (rows[k]->kind == 3) continue;
                if (rows[k]->kind == 1) allow &= ~(1u << rows[k]->region); else in |= 1u << rows[k]->region;
            }
            if (blocked) continue;
            allow &= ~(c->only & ~in);
            seg[i] = (uint8_t)(im->whole >= 0 ? im->whole : cel_class(c, q, allow));
        }
    }
    if (im->nblob) blobs(im, seg, px, w, h);
    if (im->radius <= 0) return;
    // a thin line's or an edge's pixel can hit another region's tone by chance: alone among its neighbours it is a mix
    if (im->whole < 0) {
        uint8_t *lone = calloc(n, 1);
        for (int y = 1; lone && y < h - 1; y++) for (int x = 1; x < w - 1; x++) {
            size_t i = (size_t)y * w + x;
            if (seg[i] == RR_NONE) continue;
            int k = 0;
            for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) k += seg[i + (ptrdiff_t)dy * w + dx] == seg[i];
            if (k >= 4) continue;
            k = 0;                       // a thin strip of its own colour goes on further out
            for (int dy = -4; dy <= 4; dy++) for (int dx = -4; dx <= 4; dx++)
                if (x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h) k += seg[i + (ptrdiff_t)dy * w + dx] == seg[i];
            lone[i] = k < 10;
        }
        for (size_t i = 0; lone && i < n; i++) if (lone[i]) seg[i] = RR_NONE;
        free(lone);
    }
    for (size_t i = 0; i < n; i++) {
        const uint8_t *q = px + i * 4;
        if (seg[i] != RR_NONE || CLEAR(q)) continue;
        int x = (int)(i % w), y = (int)(i / w), blocked = 0, shade = 0;
        unsigned no = 0;
        for (int k = 0; k < im->nrect; k++) {
            const rect_t *t = &im->rect[k];
            if (x < t->x0 || x >= t->x1 || y < t->y0 || y >= t->y1) continue;
            if (t->kind == 2) { blocked = 1; break; }
            if (t->kind == 3) shade = 1;
            if (t->kind == 1) no |= 1u << t->region;
        }
        if (blocked) continue;
        if (shade) {              // under a translucent black: the tone it is a darker copy of
            float be = 40.0f; mix_t m = { 0 };
            for (int g = 0; g < r->nreg; g++) for (int k = 0; k < c->ns[g] && !(no & (1u << g)); k++) {
                int R = c->rgb[g][k][0], G = c->rgb[g][k][1], B = c->rgb[g][k][2];
                float t = (float)(q[0] * R + q[1] * G + q[2] * B) / (float)(R * R + G * G + B * B + 1), e = 0;
                if (t > 1 || t < 0.05f) continue;
                int v[3] = { R, G, B };
                for (int j = 0; j < 3; j++) { float d = (float)q[j] - t * (float)v[j]; e += d * d; }
                e /= t * t * 0.8f + 0.2f;
                if (e < be) {
                    be = e; m.w = (uint8_t)(t * 255 + 0.5f); m.ra = (uint8_t)g; m.rb = RR_NONE;
                    m.a[0] = (uint8_t)R; m.a[1] = (uint8_t)G; m.a[2] = (uint8_t)B;
                }
            }
            if (be < 40.0f) {
                m.i = (uint32_t)i;
                if (!r->reg[m.ra].hidden && !plan_mix(p, m)) return;
                continue;
            }
        }
        struct { uint8_t c[3], g; int d; } s[32];
        int ns = 0, live = 0, seen = r->nline; unsigned near = 0, had = 0; uint32_t last = 0xffu;
        for (int k = 0; k < r->nline; k++, ns++) { memcpy(s[ns].c, r->line[k], 3); s[ns].g = RR_NONE; s[ns].d = 1; }
        float best = 1e9f, fr[32], fg[32], fb[32], fd[32]; mix_t m = { 0 };
        for (int k = 0; k < ns; k++) { fr[k] = s[k].c[0]; fg[k] = s[k].c[1]; fb[k] = s[k].c[2]; fd[k] = 12.0f; }
        for (int rad = 1; rad <= im->radius; rad++) {
            for (int dy = -rad; dy <= rad; dy++) for (int dx = -rad; dx <= rad; dx++) {
                if (abs(dx) != rad && abs(dy) != rad) continue;
                int nx = x + dx, ny = y + dy;
                if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
                size_t j = (size_t)ny * w + nx;
                if (seg[j] == RR_NONE) continue;
                near |= 1u << seg[j];
                const uint8_t *t = px + j * 4;
                uint32_t v = (uint32_t)t[0] << 24 | (uint32_t)t[1] << 16 | (uint32_t)t[2] << 8 | seg[j];
                if (v == last) continue;       // mostly the same flat tone again
                last = v;
                int k = 0;
                while (k < ns && !(s[k].g == seg[j] && abs(s[k].c[0] - t[0]) + abs(s[k].c[1] - t[1]) + abs(s[k].c[2] - t[2]) < 12)) k++;
                if (k < ns || ns >= 32) continue;
                memcpy(s[ns].c, t, 3); s[ns].g = seg[j]; s[ns].d = rad; ns++;
                if (!r->reg[seg[j]].hidden) live = 1;
            }
            for (int k = 0; k < im->nthin && ns < 32; k++)
                if (!(had & (1u << k)) && near & (1u << im->thin[k].near)) {
                    had |= 1u << k; live = 1;
                    memcpy(s[ns].c, im->thin[k].c, 3); s[ns].g = (uint8_t)im->thin[k].region; s[ns].d = 2; ns++;
                }
            // pairs of an earlier ring were weighed there
            for (int a = seen; a < ns; a++) {
                float err[32], mix[32], ar = s[a].c[0], ag = s[a].c[1], ab = s[a].c[2], qr = q[0], qg = q[1], qb = q[2];
                fr[a] = ar; fg[a] = ag; fb[a] = ab; fd[a] = 12.0f * (float)s[a].d;
                for (int b = 0; b < a; b++) {                 // plain arrays: the compiler does four at a time
                    float dr = ar - fr[b], dg = ag - fg[b], db = ab - fb[b], pr = qr - fr[b], pg = qg - fg[b], pb = qb - fb[b];
                    float t = (dr * pr + dg * pg + db * pb) / (dr * dr + dg * dg + db * db + 1e-3f);
                    t = t < 0 ? 0 : t; t = t > 1 ? 1 : t;
                    pr -= t * dr; pg -= t * dg; pb -= t * db;
                    err[b] = pr * pr + pg * pg + pb * pb + fd[b]; mix[b] = t;
                }
                for (int b = 0; b < a; b++) if (err[b] + fd[a] - 24.0f < best) {
                    best = err[b] + fd[a] - 24.0f; m.w = (uint8_t)(mix[b] * 255 + 0.5f); m.ra = s[a].g; m.rb = s[b].g;
                    memcpy(m.a, s[a].c, 3); memcpy(m.b, s[b].c, 3);
                }
            }
            seen = ns;
            if (best < 60.0f) break;
        }
        if (!live || best > 1e8f) continue;
        if ((m.ra == RR_NONE || r->reg[m.ra].hidden) && (m.rb == RR_NONE || r->reg[m.rb].hidden)) continue;
        m.i = (uint32_t)i;
        if (!plan_mix(p, m)) return;
    }
#undef CLEAR
}

static unsigned be16(const uint8_t *p) { return (unsigned)p[0] << 8 | p[1]; }

rr_plan *rr_plan_make(const rr_rules *r, int image, const uint8_t *rgba, int w, int h, const uint8_t *form, size_t nform) {
    if (!r || image < 0 || image >= r->nimg || w <= 0 || h <= 0) return NULL;
    const image_t *im = r->img[image];
    size_t n = (size_t)w * h;
    rr_plan *p = calloc(1, sizeof *p);
    if (!p) return NULL;
    p->w = w; p->h = h; p->cel = im->cel; p->image = image;
    p->seg = malloc(n);
    if (!p->seg) { rr_plan_free(p); return NULL; }
    if (!im->cel) {
        p->wt = malloc(n);
        if (!p->wt) { rr_plan_free(p); return NULL; }
        rr_segment(r, image, rgba, w, h, p->seg, p->wt);
        return p;
    }
    cel_t *c = calloc(1, sizeof *c);
    if (!c) { rr_plan_free(p); return NULL; }
    c->r = r; c->im = im;
    c->memo = calloc(1u << MEMO_BITS, sizeof(memo_t)); c->cls = calloc(1u << MEMO_BITS, sizeof(memo_t));
    for (int g = 0; g < r->nreg; g++) {
        for (int k = 0; k < im->nseed; k++) if (im->seed[k].region == g) c->sp[g][c->ns[g]++] = &im->seed[k].s;
        if (!(im->drop & (1u << g))) for (int k = 0; k < r->reg[g].nseed; k++) c->sp[g][c->ns[g]++] = &r->reg[g].seed[k];
        for (int k = 0; k < im->nrect; k++) if (im->rect[k].kind == 0 && im->rect[k].region == g) c->only |= 1u << g;
        for (int k = 0; k < c->ns[g]; k++) {
            int R, G, B;
            rr_lab_to_rgb(c->sp[g][k]->L, c->sp[g][k]->a, c->sp[g][k]->b, &R, &G, &B);
            c->rgb[g][k][0] = (uint8_t)R; c->rgb[g][k][1] = (uint8_t)G; c->rgb[g][k][2] = (uint8_t)B;
        }
    }
    memset(p->seg, RR_NONE, n);
    if (im->chr < 0) cel_segment(c, p, rgba, w, h, p->seg);
    else if (form && nform >= 0x500 && 4u * (unsigned)im->chr + 4 <= 220) {
        // a packed sheet: every picture is a run of 8x8 tiles; bmp/chr/formdata.bin says where each tile goes in the
        // frame (chantelise-foss docs/formats/images-fonts.md).  Each frame is put together, segmented, taken apart
        const uint8_t *o4 = form + 4 * im->chr;
        size_t o = (size_t)be16(o4) << 16 | be16(o4 + 2);
        int fw = im->frame, fc = fw / 8, cols = w / 8, tiles = cols * (h / 8);
        uint8_t *fpx = malloc((size_t)fw * fw * 4), *fsg = malloc((size_t)fw * fw);
        int *back = malloc((size_t)fc * fc * sizeof *back);
        for (int pic = 0; fpx && fsg && back && cols > 0 && pic < 256 && o + 0x500 <= nform; pic++) {
            int cnt = (int)be16(form + o + 0x100 + 2 * pic), first = (int)be16(form + o + 0x300 + 2 * pic);
            if (cnt <= 0 || cnt > fc * fc || first + cnt > tiles || o + 0x500 + 2 * (size_t)(first + cnt) > nform) continue;
            memset(fpx, 0, (size_t)fw * fw * 4);
            for (int k = 0; k < fc * fc; k++) back[k] = -1;
            for (int k = 0; k < cnt; k++) {
                int cell = (int)be16(form + o + 0x500 + 2 * (size_t)(first + k)), t = first + k;
                if (cell >= fc * fc) continue;
                back[cell] = t;
                for (int y = 0; y < 8; y++)
                    memcpy(fpx + (((size_t)(cell / fc) * 8 + y) * fw + (size_t)(cell % fc) * 8) * 4,
                           rgba + (((size_t)(t / cols) * 8 + y) * w + (size_t)(t % cols) * 8) * 4, 32);
            }
            size_t m0 = p->nmix;
            cel_segment(c, p, fpx, fw, fw, fsg);
            for (int cell = 0; cell < fc * fc; cell++) {
                int t = back[cell];
                if (t < 0) continue;
                for (int y = 0; y < 8; y++)
                    memcpy(p->seg + ((size_t)(t / cols) * 8 + y) * w + (size_t)(t % cols) * 8,
                           fsg + ((size_t)(cell / fc) * 8 + y) * fw + (size_t)(cell % fc) * 8, 8);
            }
            size_t out = m0;
            for (size_t k = m0; k < p->nmix; k++) {
                mix_t m = p->mix[k];
                int x = (int)(m.i % fw), y = (int)(m.i / fw), t = back[y / 8 * fc + x / 8];
                if (t < 0) continue;
                m.i = (uint32_t)(((size_t)(t / cols) * 8 + y % 8) * w + (size_t)(t % cols) * 8 + x % 8);
                p->mix[out++] = m;
            }
            p->nmix = out;
        }
        free(fpx); free(fsg); free(back);
    }
    free(c->memo); free(c->cls); free(c);
    if (p->nmix < p->cap) { mix_t *q = realloc(p->mix, (p->nmix ? p->nmix : 1) * sizeof *q); if (q) { p->mix = q; p->cap = p->nmix ? p->nmix : 1; } }
    return p;
}

const uint8_t *rr_plan_seg(const rr_plan *p) { return p ? p->seg : NULL; }
size_t rr_plan_mixes(const rr_plan *p) { return p ? p->nmix : 0; }

// a tone of a region moved to the target: the region's base tone lands on it, lighter and darker tones keep their distance (a
// little more of it at most, so black clothes don't get white folds), hue shifts of highlights and shadows are kept
static void tone(const float *base, const rr_target *t, const float *c, float *o) {
    float bL = base[0] < 1 ? 1 : base[0] > 99 ? 99 : base[0], d = c[0] - base[0];
    float k = d < 0 ? t->L / bL : (100 - t->L) / (100 - bL);
    if (k > 1.25f) k = 1.25f;
    o[0] = t->L + d * k;
    float mc = hypotf(base[1], base[2]), tc = hypotf(t->a, t->b);
    if (mc > 4.0f) {
        float ang = atan2f(t->b, t->a) - atan2f(base[2], base[1]), cs = cosf(ang), sn = sinf(ang), cc = hypotf(c[1], c[2]);
        float s = tc / mc;
        // a tone more colourful than its base stays only a little more so, or shadows glow
        if (cc > mc) s = (tc + (cc - mc) * 0.5f * (s < 1 ? s : 1)) / cc;
        o[1] = (c[1] * cs - c[2] * sn) * s; o[2] = (c[1] * sn + c[2] * cs) * s;
    } else { o[1] = t->a + c[1] - base[1]; o[2] = t->b + c[2] - base[2]; }
}

int rr_plan_apply(const rr_rules *r, const rr_plan *p, uint8_t *rgba, const rr_target *t) {
    if (!r || !p) return 0;
    if (!p->cel) return rr_apply(r, p->seg, p->wt, rgba, p->w, p->h, t);
    int any = 0;
    for (int g = 0; g < r->nreg; g++) any |= t[g].on && !r->reg[g].hidden;
    if (!any) return 0;
    const image_t *im = r->img[p->image];
    float base[RR_MAX_REGIONS][3];
    for (int g = 0; g < r->nreg; g++) memcpy(base[g], im->has_base & (1u << g) ? im->base[g] : r->reg[g].base, sizeof base[g]);
    int lit = im->tint >= 0, tr = im->tint >> 16 & 255, tg = im->tint >> 8 & 255, tb = im->tint & 255;
    if (!tr || !tg || !tb) lit = 0;
#define DAY(c, k) ((c) * 255 / (k) > 255 ? 255 : (c) * 255 / (k))
    memo_t *out = calloc(1u << MEMO_BITS, sizeof *out);
    size_t np = (size_t)p->w * p->h;
    int changed = 0;
#define ON(g) ((g) != RR_NONE && t[g].on && !r->reg[g].hidden)
#define MOVE(src, g, dst) do { \
        float *oc_ = memo_get(out, (uint64_t)(src)[0] << 16 | (src)[1] << 8 | (src)[2] | (uint64_t)(g) << 24), v_[3]; \
        if (!oc_ || isnan(oc_[0])) { \
            float l_[3], n_[3]; int R_, G_, B_; \
            if (lit) rr_rgb_to_lab(DAY((src)[0], tr), DAY((src)[1], tg), DAY((src)[2], tb), &l_[0], &l_[1], &l_[2]); \
            else rr_rgb_to_lab((src)[0], (src)[1], (src)[2], &l_[0], &l_[1], &l_[2]); \
            tone(base[g], &t[g], l_, n_); \
            rr_lab_to_rgb(n_[0], n_[1], n_[2], &R_, &G_, &B_); \
            if (lit) { R_ = R_ * tr / 255; G_ = G_ * tg / 255; B_ = B_ * tb / 255; } \
            v_[0] = (float)R_; v_[1] = (float)G_; v_[2] = (float)B_; \
            if (oc_) memcpy(oc_, v_, sizeof v_); \
        } else memcpy(v_, oc_, sizeof v_); \
        memcpy(dst, v_, sizeof v_); } while (0)
    // mixes first: they read nothing but themselves, and the flat pixels don't read them
    for (size_t k = 0; k < p->nmix; k++) {
        const mix_t *m = &p->mix[k];
        if (!ON(m->ra) && !ON(m->rb)) continue;
        uint8_t *q = rgba + (size_t)m->i * 4;
        float d[3] = { 0 }, v[3];
        if (ON(m->ra)) { MOVE(m->a, m->ra, v); for (int j = 0; j < 3; j++) d[j] += (v[j] - m->a[j]) * (m->w / 255.0f); }
        if (ON(m->rb)) { MOVE(m->b, m->rb, v); for (int j = 0; j < 3; j++) d[j] += (v[j] - m->b[j]) * (1 - m->w / 255.0f); }
        for (int j = 0; j < 3; j++) { float x = q[j] + d[j]; q[j] = (uint8_t)(x < 0 ? 0 : x > 255 ? 255 : x + 0.5f); }
        changed++;
    }
    for (size_t i = 0; i < np; i++) {
        int g = p->seg[i];
        if (!ON(g)) continue;
        uint8_t *q = rgba + i * 4;
        float v[3];
        MOVE(q, g, v);
        for (int j = 0; j < 3; j++) q[j] = (uint8_t)v[j];
        changed++;
    }
#undef MOVE
#undef DAY
#undef ON
    // pure green is the BMPs' transparent colour: no recoloured pixel may become it
    for (size_t i = 0; i < np; i++) if (p->seg[i] != RR_NONE && !rgba[i * 4] && rgba[i * 4 + 1] == 255 && !rgba[i * 4 + 2]) rgba[i * 4 + 1] = 254;
    free(out);
    return changed ? changed : 1;
}
