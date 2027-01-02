#include "csheaf.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef float f8 __attribute__((vector_size(32), aligned(4)));
typedef int32_t i8v __attribute__((vector_size(32), aligned(4)));

#if defined(__x86_64__) || defined(_M_X64)
#define X86 1
#include <cpuid.h>
static int wide(void) {
    static int known = -1;
    if (known < 0) {
        unsigned a, b, c, d; int yes = 0;
        if (__get_cpuid(1, &a, &b, &c, &d) && (c & (1u << 12)) && (c & (1u << 27)) && (c & (1u << 28))) {   // FMA, OSXSAVE, AVX
            unsigned lo, hi; __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
            if ((lo & 6) == 6 && __get_cpuid_count(7, 0, &a, &b, &c, &d) && (b & (1u << 5))) yes = 1;        // AVX2
        }
        known = yes;
    }
    return known;
}
#define TWICE(ret, name, args, call, ...) \
    __attribute__((target("avx2,fma"))) static ret name##_wide args __VA_ARGS__ \
    static ret name##_narrow args __VA_ARGS__ \
    ret name args { if (wide()) return name##_wide call; return name##_narrow call; }
#else
static int wide(void) { return 1; }
#define TWICE(ret, name, args, call, ...) ret name args __VA_ARGS__
#endif
int sheaf_is_wide(void) { return wide(); }

TWICE(float, sheaf_dot, (const float *a, const float *b, size_t n), (a, b, n), {
    f8 s = {0}, t = {0}, u = {0}, v = {0}; size_t i = 0;
    for (; i + 32 <= n; i += 32) {
        s += *(const f8 *)(a + i) * *(const f8 *)(b + i);           t += *(const f8 *)(a + i + 8) * *(const f8 *)(b + i + 8);
        u += *(const f8 *)(a + i + 16) * *(const f8 *)(b + i + 16); v += *(const f8 *)(a + i + 24) * *(const f8 *)(b + i + 24);
    }
    s += t + u + v; float r = 0;
    for (int k = 0; k < 8; k++) r += s[k];
    for (; i < n; i++) r += a[i] * b[i];
    return r;
})
TWICE(float, sheaf_sum, (const float *a, size_t n), (a, n), {
    f8 s = {0}, t = {0}; size_t i = 0;
    for (; i + 16 <= n; i += 16) { s += *(const f8 *)(a + i); t += *(const f8 *)(a + i + 8); }
    s += t; float r = 0;
    for (int k = 0; k < 8; k++) r += s[k];
    for (; i < n; i++) r += a[i];
    return r;
})
float sheaf_largest(const float *a, size_t n) { float m = 0; for (size_t i = 0; i < n; i++) { float x = fabsf(a[i]); m = x > m ? x : m; } return m; }
float sheaf_max(const float *a, size_t n) { float m = n ? a[0] : 0; for (size_t i = 1; i < n; i++) m = a[i] > m ? a[i] : m; return m; }

TWICE(void, sheaf_scaled_add, (const float *a, float by, const float *c, float *d, size_t n), (a, by, c, d, n), { for (size_t i = 0; i < n; i++) d[i] = a[i] * by + c[i]; })
TWICE(void, sheaf_multiply_add, (const float *a, const float *b, const float *c, float *d, size_t n), (a, b, c, d, n), { for (size_t i = 0; i < n; i++) d[i] = a[i] * b[i] + c[i]; })
TWICE(void, sheaf_scale, (const float *a, float by, float *d, size_t n), (a, by, d, n), { for (size_t i = 0; i < n; i++) d[i] = a[i] * by; })
TWICE(void, sheaf_shift, (const float *a, float by, float *d, size_t n), (a, by, d, n), { for (size_t i = 0; i < n; i++) d[i] = a[i] + by; })
TWICE(void, sheaf_widen, (const int8_t *a, float *d, size_t n), (a, d, n), { for (size_t i = 0; i < n; i++) d[i] = (float)a[i]; })

// e to the x: x = k·ln2 + r, a polynomial for r, and k goes straight into the exponent. Right to about seven digits.
TWICE(void, sheaf_exp, (float *x, size_t n), (x, n), {
    size_t i = 0;
    for (; i < n; i += 8) {
        float room[8] = {0}; int part = n - i < 8; f8 v;
        if (part) { memcpy(room, x + i, (n - i) * 4); v = *(f8 *)room; } else v = *(f8 *)(x + i);
        for (int k = 0; k < 8; k++) v[k] = v[k] < -87.0f ? -87.0f : v[k] > 88.0f ? 88.0f : v[k];
        f8 z = v * 1.44269504088896341f + 12582912.0f; i8v e = (i8v)z - 0x4B400000; z -= 12582912.0f;
        f8 r = v - z * 0.693359375f + z * 2.12194440e-4f;
        f8 p = r * 1.9875691500e-4f + 1.3981999507e-3f; p = p * r + 8.3334519073e-3f; p = p * r + 4.1665795894e-2f; p = p * r + 1.6666665459e-1f; p = p * r + 5.0000001201e-1f;
        p = p * r * r + r + 1.0f;
        p *= (f8)((e + 127) << 23);
        if (part) { memcpy(room, &p, 32); memcpy(x + i, room, (n - i) * 4); } else *(f8 *)(x + i) = p;
    }
})

// Four rows of a against a strip of sixteen columns of b, which lies ready in one piece.
#define WIDE 16
#define KERNEL(R) \
    for (size_t k = 0; k < inner; k++) { \
        f8 u = *(const f8 *)(s + k * WIDE), v = *(const f8 *)(s + k * WIDE + 8); \
        for (int r = 0; r < R; r++) { f8 t = {0}; t += a[r * a_step + k]; lo[r] += u * t; hi[r] += v * t; } \
    }
static void sheaf_strip(size_t, size_t, float, const float *, size_t, const float *, float *, size_t, size_t);
TWICE(void, sheaf_strip, (size_t rows, size_t inner, float by, const float *a, size_t a_step, const float *s, float *c, size_t c_step, size_t columns), (rows, inner, by, a, a_step, s, c, c_step, columns), {
    while (rows > 0) {
        size_t R = rows >= 4 ? 4 : 1;
        f8 lo[4] = {{0}}; f8 hi[4] = {{0}};
        if (R == 4) { KERNEL(4) } else { KERNEL(1) }
        for (size_t r = 0; r < R; r++) {
            f8 l = lo[r] * by; f8 h = hi[r] * by;
            if (columns == WIDE) { *(f8 *)(c + r * c_step) = l; *(f8 *)(c + r * c_step + 8) = h; }
            else { float room[WIDE]; memcpy(room, &l, 32); memcpy(room + 8, &h, 32); memcpy(c + r * c_step, room, columns * 4); }
        }
        rows -= R; a += R * a_step; c += R * c_step;
    }
})

void sheaf_product(size_t rows, size_t columns, size_t inner, float by, const float *a, size_t a_step, const float *b, size_t b_step, int turned, float *c, size_t c_step) {
    if (!rows || !columns) return;
    float *s = malloc((inner ? inner : 1) * WIDE * sizeof(float));
    if (!s) return;
    for (size_t j = 0; j < columns; j += WIDE) {
        size_t w = columns - j < WIDE ? columns - j : WIDE;
        if (w < WIDE) memset(s, 0, inner * WIDE * sizeof(float));
        if (turned) { for (size_t q = 0; q < w; q++) { const float *row = b + (j + q) * b_step; for (size_t k = 0; k < inner; k++) s[k * WIDE + q] = row[k]; } }
        else for (size_t k = 0; k < inner; k++) memcpy(s + k * WIDE, b + k * b_step + j, w * 4);
        // A few hundred rows at a time stay close at hand.
        for (size_t i = 0; i < rows; i += 256) sheaf_strip(rows - i < 256 ? rows - i : 256, inner, by, a + i * a_step, a_step, s, c + i * c_step + j, c_step, w);
    }
    free(s);
}
