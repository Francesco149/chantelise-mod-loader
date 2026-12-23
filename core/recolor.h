// core/recolor.h — region recolour: segment a picture into named regions from shipped *rules* (colour seeds in
// CIELAB + per-image rectangles — never pixels, DESIGN invariant 9), then recolour regions in LAB keeping the
// shading.  Pure C (no Windows): the loader's asset layer runs it on load (any thread) and the authoring tool
// (`../chantelise-mods/tools/wardrobe/`) runs the same code through tools/librecolor (ctypes).
//
// Rules text (one directive per line, '#' comments, coordinates in top-down pixels, x1 / y1 exclusive):
//   region ID Display name…        a region (ID "keep*" = hidden: pixels it wins are never recoloured)
//   seed ID L a b tol              a colour seed (LAB, tolerance in weighted ΔE; lightness counts lw × ΔL)
//   lw ID w                        the region's lightness weight (default 0.5: shading varies L most)
//   image GLOB                     an image block (lower case, '/', * ? globs; the first matching block wins)
//     seed ID L a b tol            more seeds for this image (added to the region's global ones)
//     drop ID                      the region's global seeds don't apply to this image
//     only ID x0 y0 x1 y1          the region only inside these rects (their union)
//     not ID x0 y0 x1 y1           the region never inside
//     none x0 y0 x1 y1             no region inside (another character in the picture)
// A pixel joins the region whose nearest seed is closest (distance / tol < 1); weight 1 up to 0.6, then fading to
// 0 at 1 (soft edges).  Alpha 0 and the BMP key colour (0, 255, 0) never join.
//
// Flat-coloured art (Chantelise's: a few exact tones a region, anti-aliased edges) uses `cel` blocks instead:
//   tone ID #rrggbb [tol]          a seed written as its colour (tol: plain ΔE, default 3); global or in a block
//   base ID #rrggbb                the tone that lands on the player's colour (the others keep their distance to it)
//   line #rrggbb                   (global) an outline colour that edges may be mixed with; stays as it is
//     like GLOB                    takes over the tones and bases (not the rects) of an earlier block
//     cel R                        a pixel within a tone's tol is that region, wholly; any other pixel is taken as a mix of
//                                  the two tones within R (0..8) pixels that explain it best, and moves with them
//     sheet CHR FRAME              the picture is character CHR's packed tile sheet (bmp/chr/formdata.bin): it is worked
//                                  on frame by frame (FRAME = 64 / 128 / 256 px); rects are in frame pixels.  Implies cel
//     thin ID #rrggbb NEAR         a line of ID too thin to show its tone anywhere: edges near region NEAR may be mixed with it
//     shade x0 y0 x1 y1            here a translucent black lies over the figure: a pixel may be a darker copy of any tone
//     tint #rrggbb                 the scene is painted under this light: tones are moved as they would be without it (base =
//                                  the unlit tone)
//     whole ID                     every pixel is that region (additive glows).  Implies cel
//     blob BIG SMALL AREA Y        a connected patch of BIG under AREA pixels whose middle lies below Y (0..1) of the
//                                  figure's height (Y < 0: above -Y) is SMALL (two parts painted with the same tones)
// A "plan" is the segmentation of one picture, kept so that a colour change costs only rr_plan_apply.
#ifndef CML_RECOLOR_H
#define CML_RECOLOR_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RR_MAX_REGIONS 24
#define RR_NONE 255

typedef struct rr_rules rr_rules;

typedef struct { int on; float L, a, b; } rr_target;   // per region; on = 0 → the region stays original

rr_rules   *rr_parse(const char *text, char *err, int errlen);
void        rr_free(rr_rules *r);
int         rr_regions(const rr_rules *r);                 // count (hidden ones included)
const char *rr_region_id(const rr_rules *r, int i);
const char *rr_region_name(const rr_rules *r, int i);
int         rr_region_hidden(const rr_rules *r, int i);
int         rr_images(const rr_rules *r);                  // image blocks
const char *rr_image_glob(const rr_rules *r, int i);
int         rr_match(const rr_rules *r, const char *path); // image block for a path (lower case, '/'), or -1

// seg[i] = region (RR_NONE = none), wt[i] = 0..255; rgba top-down.  Returns pixels assigned.
int  rr_segment(const rr_rules *r, int image, const uint8_t *rgba, int w, int h, uint8_t *seg, uint8_t *wt);
// recolour in place: regions with t[i].on move to t[i]; returns pixels changed (0 = untouched bytes)
int  rr_apply(const rr_rules *r, const uint8_t *seg, const uint8_t *wt, uint8_t *rgba, int w, int h,
              const rr_target *t);
typedef struct rr_plan rr_plan;
// form = bmp/chr/formdata.bin's bytes (only `sheet` blocks need it).  NULL = out of memory
rr_plan    *rr_plan_make(const rr_rules *r, int image, const uint8_t *rgba, int w, int h, const uint8_t *form, size_t nform);
int         rr_plan_apply(const rr_rules *r, const rr_plan *p, uint8_t *rgba, const rr_target *t);   // as rr_apply
void        rr_plan_free(rr_plan *p);
size_t      rr_plan_bytes(const rr_plan *p);
const uint8_t *rr_plan_seg(const rr_plan *p);
size_t      rr_plan_mixes(const rr_plan *p);
void rr_rgb_to_lab(int R, int G, int B, float *L, float *a, float *b);
void rr_lab_to_rgb(float L, float a, float b, int *R, int *G, int *B);

#ifdef __cplusplus
}
#endif
#endif
