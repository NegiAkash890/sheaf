// The layers of Sheaf's small language model for Intel and AMD processors. The numbers it was given are 8 bits wide, and newer processors
// (AVX-VNNI, or AVX-512 VNNI) multiply and add up thirty-two of those at once, where there is room for only eight of the usual kind. What goes in is
// put into 8 bits for each piece of text by itself, between its own smallest and largest number. Older processors do the same with 13
// bits, sixteen at a time. Where there is neither, sheaf_layers_make returns nothing and the plain sums in Swift are used.
#include "csheaf.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#if defined(__x86_64__) || defined(_M_X64)
#include <cpuid.h>
#include <immintrin.h>

enum { NONE = 0, PAIRS = 1, FOURS = 2, FOURS_512 = 3 };
static int kind(void) {
    unsigned a, b, c, d, lo, hi;
    if (!sheaf_is_wide()) return NONE;
    if (!__get_cpuid_count(7, 0, &a, &b, &c, &d)) return NONE;
    unsigned wide7b = b, wide7c = c;
    if (a >= 1 && __get_cpuid_count(7, 1, &a, &b, &c, &d) && (a & (1u << 4))) return FOURS;              // AVX-VNNI
    __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
    if ((lo & 0xE6) == 0xE6 && (wide7b & (1u << 31)) && (wide7c & (1u << 11))) return FOURS_512;          // AVX-512 VL and VNNI
    return PAIRS;
}

#define ACROSS 16                    // results worked out side by side
#define ROWS 48                      // pieces that go up and down again before the next ones, so that they stay close at hand
typedef struct { int kind, out, in; int8_t *four; int16_t *two; float *scale, *add; int32_t *sum; } dense;
typedef struct { dense q, k, v, o, up, down; const float *w1, *b1, *w2, *b2; } layer;
struct sheaf_layers { int kind, layers, width, inner, heads; layer *l; float *norms; };

static void *room(size_t n) { void *p = NULL;
#ifdef _WIN32
    p = _aligned_malloc((n + 63) / 64 * 64, 64);
#else
    if (posix_memalign(&p, 64, (n + 63) / 64 * 64)) p = NULL;
#endif
    return p; }
static void give(void *p) {
#ifdef _WIN32
    _aligned_free(p);
#else
    free(p);
#endif
}

// A table as it lies on the disk: a size for each row, the rows, and what is added to each result.
static const uint8_t *table(dense *d, int k, const uint8_t *at, int out, int in) {
    int wide = (out + ACROSS - 1) / ACROSS * ACROSS, step = k == PAIRS ? 2 : 4;
    d->out = out; d->in = in; d->kind = k;
    d->scale = room(wide * 4); d->add = room(wide * 4); d->sum = room(wide * 4);
    if (k == PAIRS) d->two = room((size_t)wide * in * 2); else d->four = room((size_t)wide * in);
    if (!d->scale || !d->add || !d->sum || !(d->two || d->four)) return NULL;
    memset(d->scale, 0, wide * 4); memset(d->add, 0, wide * 4); memset(d->sum, 0, wide * 4);
    memcpy(d->scale, at, out * 4); at += out * 4;
    const int8_t *w = (const int8_t *)at; at += (size_t)out * in;
    memcpy(d->add, at, out * 4); at += out * 4;
    for (int p = 0; p < wide; p += ACROSS) for (int i = 0; i < in; i += step) for (int j = 0; j < ACROSS; j++) for (int s = 0; s < step; s++) {
        int8_t x = p + j < out ? w[(size_t)(p + j) * in + i + s] : 0;
        size_t to = (size_t)p * in + (size_t)i * ACROSS + j * step + s;
        if (d->two) d->two[to] = x; else d->four[to] = x;
        d->sum[p + j] += x;
    }
    return at;
}
static void drop(dense *d) { give(d->four); give(d->two); give(d->scale); give(d->add); give(d->sum); }

struct sheaf_layers *sheaf_layers_make(const void *from, int layers, int width, int inner, int heads, int most) {
    int k = kind();
    if (k > most) k = most;
    if (k == NONE || width % 32 || inner % 32 || (width / heads) % 8) return NULL;
    struct sheaf_layers *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->kind = k; m->layers = layers; m->width = width; m->inner = inner; m->heads = heads;
    m->l = calloc(layers, sizeof(layer)); m->norms = room((size_t)layers * width * 16);
    if (!m->l || !m->norms) { sheaf_layers_free(m); return NULL; }
    const uint8_t *at = from;
    for (int i = 0; i < layers; i++) {
        layer *l = &m->l[i]; float *n = m->norms + (size_t)i * width * 4;
        if (!(at = table(&l->q, k, at, width, width)) || !(at = table(&l->k, k, at, width, width)) || !(at = table(&l->v, k, at, width, width)) || !(at = table(&l->o, k, at, width, width))) { sheaf_layers_free(m); return NULL; }
        memcpy(n, at, width * 8); at += width * 8;
        if (!(at = table(&l->up, k, at, inner, width)) || !(at = table(&l->down, k, at, width, inner))) { sheaf_layers_free(m); return NULL; }
        memcpy(n + width * 2, at, width * 8); at += width * 8;
        l->w1 = n; l->b1 = n + width; l->w2 = n + width * 2; l->b2 = n + width * 3;
    }
    return m;
}
void sheaf_layers_free(struct sheaf_layers *m) {
    if (!m) return;
    if (m->l) for (int i = 0; i < m->layers; i++) { layer *l = &m->l[i]; drop(&l->q); drop(&l->k); drop(&l->v); drop(&l->o); drop(&l->up); drop(&l->down); }
    free(m->l); give(m->norms); free(m);
}
int sheaf_layers_kind(const struct sheaf_layers *m) { return m ? m->kind : 0; }

#define WIDE __attribute__((target("avx2,fma")))

// What goes in, in few bits. `base` and `size` turn a number back: base + n · size. A few numbers in a row stick out, and if the 255 steps
// had to reach them, all others would be coarse. So those few are cut short here, and what was cut off is added exactly, later.
#define MOST_CUT 12
typedef struct { int n, at[MOST_CUT]; float rest[MOST_CUT]; } cut;
WIDE static void small(const float *x, int n, int in, uint8_t *to, float *base, float *size, cut *cuts) {
    const __m256 sign = _mm256_set1_ps(-0.0f);
    for (int r = 0; r < n; r++, x += in, to += in) {
        __m256 lo = _mm256_setzero_ps(), hi = lo, sq = lo;
        for (int i = 0; i < in; i += 8) { __m256 v = _mm256_loadu_ps(x + i); lo = _mm256_min_ps(lo, v); hi = _mm256_max_ps(hi, v); sq = _mm256_fmadd_ps(v, v, sq); }
        float a[8], b[8], q[8]; _mm256_storeu_ps(a, lo); _mm256_storeu_ps(b, hi); _mm256_storeu_ps(q, sq);
        float l = 0, h = 0, s2 = 0; for (int i = 0; i < 8; i++) { l = a[i] < l ? a[i] : l; h = b[i] > h ? b[i] : h; s2 += q[i]; }
        float far = sqrtf(s2 / in) * (in > 1024 ? 7.0f : 2.6f); cut *c = cuts + r; c->n = 0;
        while (h > far || -l > far) {
            // Where they are. Too many, and the line is drawn further out.
            const __m256 f = _mm256_set1_ps(far); int k = 0;
            for (int i = 0; i < in && k <= MOST_CUT; i += 8) for (int m = _mm256_movemask_ps(_mm256_cmp_ps(_mm256_andnot_ps(sign, _mm256_loadu_ps(x + i)), f, _CMP_GT_OQ)); m; m &= m - 1) { if (k < MOST_CUT) c->at[k] = i + __builtin_ctz(m); k++; }
            if (k <= MOST_CUT) { c->n = k; for (int i = 0; i < k; i++) { float v = x[c->at[i]]; c->rest[i] = v > 0 ? v - far : v + far; } h = h > far ? far : h; l = -l > far ? -far : l; break; }
            far *= 1.2f;
        }
        float s = (h - l) / 255; if (!(s > 1e-20f)) s = 1e-20f;
        base[r] = l; size[r] = s;
        const __m256 m = _mm256_set1_ps(1 / s), z = _mm256_set1_ps(-l / s);
        const __m256i order = _mm256_setr_epi32(0, 4, 1, 5, 2, 6, 3, 7);
        for (int i = 0; i < in; i += 32) {
            __m256i p = _mm256_cvtps_epi32(_mm256_fmadd_ps(_mm256_loadu_ps(x + i), m, z)), q = _mm256_cvtps_epi32(_mm256_fmadd_ps(_mm256_loadu_ps(x + i + 8), m, z));
            __m256i t = _mm256_cvtps_epi32(_mm256_fmadd_ps(_mm256_loadu_ps(x + i + 16), m, z)), u = _mm256_cvtps_epi32(_mm256_fmadd_ps(_mm256_loadu_ps(x + i + 24), m, z));
            _mm256_storeu_si256((__m256i *)(to + i), _mm256_permutevar8x32_epi32(_mm256_packus_epi16(_mm256_packs_epi32(p, q), _mm256_packs_epi32(t, u)), order));
        }
    }
}
WIDE static void middling(const float *x, int n, int in, int16_t *to, float *base, float *size) {
    const __m256 sign = _mm256_set1_ps(-0.0f);
    for (int r = 0; r < n; r++, x += in, to += in) {
        __m256 hi = _mm256_setzero_ps();
        for (int i = 0; i < in; i += 8) hi = _mm256_max_ps(hi, _mm256_andnot_ps(sign, _mm256_loadu_ps(x + i)));
        float b[8], h = 0; _mm256_storeu_ps(b, hi); for (int i = 0; i < 8; i++) h = b[i] > h ? b[i] : h;
        float s = h / (in > 1024 ? 8000 : 16000); if (!(s > 1e-20f)) s = 1e-20f;              // in · 128 · this stays below 2 to the 31st
        base[r] = 0; size[r] = s;
        __m256 m = _mm256_set1_ps(1 / s);
        for (int i = 0; i < in; i += 16) {
            __m256i p = _mm256_cvtps_epi32(_mm256_mul_ps(_mm256_loadu_ps(x + i), m)), q = _mm256_cvtps_epi32(_mm256_mul_ps(_mm256_loadu_ps(x + i + 8), m));
            _mm256_storeu_si256((__m256i *)(to + i), _mm256_permute4x64_epi64(_mm256_packs_epi32(p, q), 0xD8));
        }
    }
}

// Six pieces against sixteen results at a time: that keeps twelve sums going, as many as the processor can have under way. What is left
// over goes three by three, and one by one.
#define LOAD(k) memcpy(&some, y + (size_t)(k) * in + i, 4); t = _mm256_set1_epi32(some)
#define BOTH(k, ADDUP) LOAD(k); c[2 * (k)] = ADDUP(c[2 * (k)], t, u); c[2 * (k) + 1] = ADDUP(c[2 * (k) + 1], t, v)
#define SUMS(STEP, WORK) for (int i = 0; i < in; i += STEP) { \
    const __m256i u = _mm256_load_si256((const __m256i *)(w + (size_t)i * ACROSS)), v = _mm256_load_si256((const __m256i *)(w + (size_t)i * ACROSS + 8 * STEP)); int32_t some; __m256i t; WORK }
#define PRODUCT(NAME, TARGET, IN, W, PART, STEP, ADDUP) \
TARGET static void NAME(const dense *d, const IN *x, int n, const float *base, const float *size, const cut *cuts, float *out, int step) { \
    const int in = d->in; \
    for (int p = 0; p < d->out; p += ACROSS) { \
        const W *w = d->PART + (size_t)p * in; \
        const __m256 s0 = _mm256_load_ps(d->scale + p), s1 = _mm256_load_ps(d->scale + p + 8), a0 = _mm256_load_ps(d->add + p), a1 = _mm256_load_ps(d->add + p + 8); \
        const __m256 m0 = _mm256_cvtepi32_ps(_mm256_load_si256((const __m256i *)(d->sum + p))), m1 = _mm256_cvtepi32_ps(_mm256_load_si256((const __m256i *)(d->sum + p + 8))); \
        for (int r = 0; r < n;) { \
            const int R = n - r >= 6 ? 6 : n - r >= 3 ? 3 : 1; \
            const IN *y = x + (size_t)r * in; \
            __m256i c[12]; for (int k = 0; k < 2 * R; k++) c[k] = _mm256_setzero_si256(); \
            if (R == 6) { SUMS(STEP, BOTH(0, ADDUP); BOTH(1, ADDUP); BOTH(2, ADDUP); BOTH(3, ADDUP); BOTH(4, ADDUP); BOTH(5, ADDUP);) } \
            else if (R == 3) { SUMS(STEP, BOTH(0, ADDUP); BOTH(1, ADDUP); BOTH(2, ADDUP);) } \
            else { SUMS(STEP, BOTH(0, ADDUP);) } \
            for (int k = 0; k < R; k++) { \
                const __m256 s = _mm256_set1_ps(size[r + k]), b = _mm256_set1_ps(base[r + k]); float *to = out + (size_t)(r + k) * step + p; \
                __m256 x0 = _mm256_fmadd_ps(_mm256_cvtepi32_ps(c[2 * k]), s, _mm256_mul_ps(m0, b)), x1 = _mm256_fmadd_ps(_mm256_cvtepi32_ps(c[2 * k + 1]), s, _mm256_mul_ps(m1, b)); \
                if (STEP == 4) for (int z = 0; z < cuts[r + k].n; z++) { \
                    /* The numbers of this table that what was cut off is multiplied with: one byte in every four. */ \
                    const int i = cuts[r + k].at[z]; const W *y = w + (size_t)(i & ~3) * ACROSS; const __m128i left = _mm_cvtsi32_si128(24 - 8 * (i & 3)); const __m256 f = _mm256_set1_ps(cuts[r + k].rest[z]); \
                    x0 = _mm256_fmadd_ps(_mm256_cvtepi32_ps(_mm256_srai_epi32(_mm256_sll_epi32(_mm256_load_si256((const __m256i *)y), left), 24)), f, x0); \
                    x1 = _mm256_fmadd_ps(_mm256_cvtepi32_ps(_mm256_srai_epi32(_mm256_sll_epi32(_mm256_load_si256((const __m256i *)(y + 32)), left), 24)), f, x1); \
                } \
                _mm256_storeu_ps(to, _mm256_fmadd_ps(x0, s0, a0)); _mm256_storeu_ps(to + 8, _mm256_fmadd_ps(x1, s1, a1)); \
            } \
            r += R; \
        } \
    } \
}
#define ADD_PAIRS(c, t, w) _mm256_add_epi32(c, _mm256_madd_epi16(t, w))
PRODUCT(product_pairs, WIDE, int16_t, int16_t, two, 2, ADD_PAIRS)
PRODUCT(product_fours, __attribute__((target("avx2,fma,avxvnni"))), uint8_t, int8_t, four, 4, _mm256_dpbusd_avx_epi32)
PRODUCT(product_fours_512, __attribute__((target("avx2,fma,avx512f,avx512vl,avx512vnni"))), uint8_t, int8_t, four, 4, _mm256_dpbusd_epi32)

typedef struct { void *bits; float *base, *size; cut *cuts; } bits;
static void pack(int kind, bits *b, const float *x, int n, int in) {
    if (kind == PAIRS) middling(x, n, in, b->bits, b->base, b->size); else small(x, n, in, b->bits, b->base, b->size, b->cuts);
}
static void through(const dense *d, const bits *b, int n, float *out) {
    if (d->kind == PAIRS) product_pairs(d, b->bits, n, b->base, b->size, b->cuts, out, d->out);
    else if (d->kind == FOURS) product_fours(d, b->bits, n, b->base, b->size, b->cuts, out, d->out);
    else product_fours_512(d, b->bits, n, b->base, b->size, b->cuts, out, d->out);
}

WIDE static float total(__m256 v) { __m128 a = _mm_add_ps(_mm256_castps256_ps128(v), _mm256_extractf128_ps(v, 1)); a = _mm_hadd_ps(a, a); return _mm_cvtss_f32(_mm_hadd_ps(a, a)); }
// x = even(x + y)
WIDE static void join(float *x, const float *y, int n, int w, const float *gain, const float *add) {
    for (int r = 0; r < n; r++, x += w, y += w) {
        __m256 s = _mm256_setzero_ps(), q = s;
        for (int i = 0; i < w; i += 8) { __m256 v = _mm256_add_ps(_mm256_loadu_ps(x + i), _mm256_loadu_ps(y + i)); _mm256_storeu_ps(x + i, v); s = _mm256_add_ps(s, v); }
        const __m256 mean = _mm256_set1_ps(total(s) / w);
        for (int i = 0; i < w; i += 8) { __m256 v = _mm256_sub_ps(_mm256_loadu_ps(x + i), mean); _mm256_storeu_ps(x + i, v); q = _mm256_fmadd_ps(v, v, q); }
        const __m256 by = _mm256_set1_ps(1 / sqrtf(total(q) / w + 1e-12f));
        for (int i = 0; i < w; i += 8) _mm256_storeu_ps(x + i, _mm256_fmadd_ps(_mm256_mul_ps(_mm256_loadu_ps(x + i), by), _mm256_loadu_ps(gain + i), _mm256_loadu_ps(add + i)));
    }
}
// x · Φ(x), as in Swift: Abramowitz and Stegun 7.1.28.
WIDE static void bend(float *x, size_t n) {
    const __m256 sign = _mm256_set1_ps(-0.0f), one = _mm256_set1_ps(1), half = _mm256_set1_ps(0.5f);
    for (size_t i = 0; i < n; i += 8) {
        __m256 v = _mm256_loadu_ps(x + i), a = _mm256_mul_ps(_mm256_andnot_ps(sign, v), _mm256_set1_ps(0.70710678f)), p = _mm256_set1_ps(0.0000430638f);
        p = _mm256_fmadd_ps(p, a, _mm256_set1_ps(0.0002765672f)); p = _mm256_fmadd_ps(p, a, _mm256_set1_ps(0.0001520143f)); p = _mm256_fmadd_ps(p, a, _mm256_set1_ps(0.0092705272f));
        p = _mm256_fmadd_ps(p, a, _mm256_set1_ps(0.0422820123f)); p = _mm256_fmadd_ps(p, a, _mm256_set1_ps(0.0705230784f)); p = _mm256_fmadd_ps(p, a, one);
        p = _mm256_mul_ps(p, p); p = _mm256_mul_ps(p, p); p = _mm256_mul_ps(p, p); p = _mm256_mul_ps(p, p);
        __m256 tail = _mm256_div_ps(half, p);
        _mm256_storeu_ps(x + i, _mm256_mul_ps(v, _mm256_blendv_ps(_mm256_sub_ps(one, tail), tail, v)));
    }
}

// e to the x, for numbers that are not above 0: as in sheaf_exp.
WIDE static inline __m256 power(__m256 v) {
    v = _mm256_max_ps(v, _mm256_set1_ps(-87.0f));
    __m256 z = _mm256_round_ps(_mm256_mul_ps(v, _mm256_set1_ps(1.44269504088896341f)), _MM_FROUND_TO_NEAREST_INT | _MM_FROUND_NO_EXC);
    __m256 r = _mm256_fnmadd_ps(z, _mm256_set1_ps(0.693359375f), v); r = _mm256_fmadd_ps(z, _mm256_set1_ps(2.12194440e-4f), r);
    __m256 p = _mm256_set1_ps(1.9875691500e-4f);
    p = _mm256_fmadd_ps(p, r, _mm256_set1_ps(1.3981999507e-3f)); p = _mm256_fmadd_ps(p, r, _mm256_set1_ps(8.3334519073e-3f)); p = _mm256_fmadd_ps(p, r, _mm256_set1_ps(4.1665795894e-2f));
    p = _mm256_fmadd_ps(p, r, _mm256_set1_ps(1.6666665459e-1f)); p = _mm256_fmadd_ps(p, r, _mm256_set1_ps(5.0000001201e-1f));
    p = _mm256_add_ps(_mm256_fmadd_ps(_mm256_mul_ps(p, r), r, r), _mm256_set1_ps(1));
    return _mm256_castsi256_ps(_mm256_add_epi32(_mm256_castps_si256(p), _mm256_slli_epi32(_mm256_cvtps_epi32(z), 23)));
}
// One head: how much each piece looks at each other one, and what it sees there. `strip` holds the other side turned, sixteen pieces to
// a strip; `near` the values in one piece. The last strip is filled up with zeros, and what falls on those is left out.
WIDE static void look_around(const float *q, const float *k, const float *v, float *mix, int n, int w, int each, float by, float *strip, float *near, float *look) {
    const int full = (n + 15) / 16 * 16;
    for (int j = 0; j < full; j += 16) for (int i = 0; i < each; i++) for (int c = 0; c < 16; c++) strip[(size_t)j * each + i * 16 + c] = j + c < n ? k[(size_t)(j + c) * w + i] : 0;
    for (int r = 0; r < n; r++) memcpy(near + (size_t)r * each, v + (size_t)r * w, each * 4);
    for (int r = 0; r < n; r += 4) {
        const int R = n - r < 4 ? n - r : 4;
        const float *a0 = q + (size_t)r * w, *a1 = R > 1 ? a0 + w : a0, *a2 = R > 2 ? a0 + 2 * (size_t)w : a0, *a3 = R > 3 ? a0 + 3 * (size_t)w : a0;
        for (int j = 0; j < full; j += 16) {
            const float *s = strip + (size_t)j * each; __m256 c[8]; for (int i = 0; i < 8; i++) c[i] = _mm256_setzero_ps();
            for (int i = 0; i < each; i++, s += 16) {
                const __m256 x = _mm256_load_ps(s), y = _mm256_load_ps(s + 8); __m256 t = _mm256_broadcast_ss(a0 + i);
                c[0] = _mm256_fmadd_ps(t, x, c[0]); c[1] = _mm256_fmadd_ps(t, y, c[1]); t = _mm256_broadcast_ss(a1 + i); c[2] = _mm256_fmadd_ps(t, x, c[2]); c[3] = _mm256_fmadd_ps(t, y, c[3]);
                t = _mm256_broadcast_ss(a2 + i); c[4] = _mm256_fmadd_ps(t, x, c[4]); c[5] = _mm256_fmadd_ps(t, y, c[5]); t = _mm256_broadcast_ss(a3 + i); c[6] = _mm256_fmadd_ps(t, x, c[6]); c[7] = _mm256_fmadd_ps(t, y, c[7]);
            }
            for (int i = 0; i < 4; i++) { _mm256_store_ps(look + (size_t)i * full + j, c[2 * i]); _mm256_store_ps(look + (size_t)i * full + j + 8, c[2 * i + 1]); }
        }
        for (int i = 0; i < R; i++) {
            float *row = look + (size_t)i * full; for (int c = n; c < full; c++) row[c] = -1e30f;
            __m256 top = _mm256_load_ps(row); for (int c = 8; c < full; c += 8) top = _mm256_max_ps(top, _mm256_load_ps(row + c));
            __m128 t = _mm_max_ps(_mm256_castps256_ps128(top), _mm256_extractf128_ps(top, 1)); t = _mm_max_ps(t, _mm_movehl_ps(t, t)); t = _mm_max_ss(t, _mm_shuffle_ps(t, t, 1));
            top = _mm256_set1_ps(_mm_cvtss_f32(t)); const __m256 b = _mm256_set1_ps(by); __m256 sum = _mm256_setzero_ps();
            for (int c = 0; c < full; c += 8) { __m256 e = power(_mm256_mul_ps(_mm256_sub_ps(_mm256_load_ps(row + c), top), b)); _mm256_store_ps(row + c, e); sum = _mm256_add_ps(sum, e); }
            const __m256 part = _mm256_set1_ps(1 / total(sum));
            float *to = mix + (size_t)(r + i) * w;
            for (int e = 0; e < each; e += 32) {
                const int ways = each - e < 32 ? (each - e) / 8 : 4; __m256 c[4]; for (int z = 0; z < 4; z++) c[z] = _mm256_setzero_ps();
                if (ways == 4) for (int z = 0; z < n; z++) { const __m256 s = _mm256_broadcast_ss(row + z); const float *y = near + (size_t)z * each + e;
                    c[0] = _mm256_fmadd_ps(s, _mm256_load_ps(y), c[0]); c[1] = _mm256_fmadd_ps(s, _mm256_load_ps(y + 8), c[1]); c[2] = _mm256_fmadd_ps(s, _mm256_load_ps(y + 16), c[2]); c[3] = _mm256_fmadd_ps(s, _mm256_load_ps(y + 24), c[3]); }
                else for (int z = 0; z < n; z++) for (int g = 0; g < ways; g++) c[g] = _mm256_fmadd_ps(_mm256_broadcast_ss(row + z), _mm256_loadu_ps(near + (size_t)z * each + e + g * 8), c[g]);
                for (int g = 0; g < ways; g++) _mm256_storeu_ps(to + e + g * 8, _mm256_mul_ps(c[g], part));
            }
        }
    }
}

size_t sheaf_layers_room(const struct sheaf_layers *m, int n) {
    size_t w = m->width, i = m->inner, most = n > ROWS ? n : ROWS;
    return (4 * n * w + ROWS * i + (2 * n + 16) * (w / m->heads) + 4 * ((size_t)n + 16) + 2 * most) * 4 + (n * w + ROWS * i) * 2 + most * sizeof(cut) + 64 * 16;
}
// All layers for one text of n pieces, in place.
void sheaf_layers_run(const struct sheaf_layers *m, float *x, int n, void *room_) {
    const int w = m->width, h = m->heads, each = w / h;
    char *at = (char *)(((uintptr_t)room_ + 63) & ~(uintptr_t)63);
#define TAKE(name, type, count) type *name = (type *)at; at += ((size_t)(count) * sizeof(type) + 63) / 64 * 64
    TAKE(q, float, (size_t)n * w); TAKE(k, float, (size_t)n * w); TAKE(v, float, (size_t)n * w); TAKE(mix, float, (size_t)n * w);
    TAKE(big, float, (size_t)ROWS * m->inner); TAKE(strip, float, (size_t)((n + 15) / 16 * 16) * each); TAKE(near, float, (size_t)n * each); TAKE(look, float, (size_t)((n + 15) / 16 * 16) * 4); TAKE(base, float, n > ROWS ? n : ROWS); TAKE(size, float, n > ROWS ? n : ROWS);
    TAKE(cuts, cut, n > ROWS ? n : ROWS);
    TAKE(few, int16_t, (size_t)n * w > (size_t)ROWS * m->inner ? (size_t)n * w : (size_t)ROWS * m->inner);
    bits b = { few, base, size, cuts };
    const float by = 1 / sqrtf((float)each);
    for (int i = 0; i < m->layers; i++) {
        const layer *l = &m->l[i];
        pack(l->q.kind, &b, x, n, w);
        through(&l->q, &b, n, q); through(&l->k, &b, n, k); through(&l->v, &b, n, v);
        for (int a = 0; a < h; a++) look_around(q + a * each, k + a * each, v + a * each, mix + a * each, n, w, each, by, strip, near, look);
        pack(l->o.kind, &b, mix, n, w); through(&l->o, &b, n, q);
        join(x, q, n, w, l->w1, l->b1);
        for (int r = 0; r < n; r += ROWS) {
            const int some = n - r < ROWS ? n - r : ROWS; float *y = x + (size_t)r * w;
            pack(l->up.kind, &b, y, some, w); through(&l->up, &b, some, big);
            bend(big, (size_t)some * m->inner);
            pack(l->down.kind, &b, big, some, m->inner); through(&l->down, &b, some, q);
            join(y, q, some, w, l->w2, l->b2);
        }
    }
}
#else
struct sheaf_layers *sheaf_layers_make(const void *from, int layers, int width, int inner, int heads, int most) { (void)from; (void)layers; (void)width; (void)inner; (void)heads; (void)most; return NULL; }
void sheaf_layers_free(struct sheaf_layers *m) { (void)m; }
int sheaf_layers_kind(const struct sheaf_layers *m) { (void)m; return 0; }
size_t sheaf_layers_room(const struct sheaf_layers *m, int n) { (void)m; (void)n; return 0; }
void sheaf_layers_run(const struct sheaf_layers *m, float *x, int n, void *room) { (void)m; (void)x; (void)n; (void)room; }
#endif
