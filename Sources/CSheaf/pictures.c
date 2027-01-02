// What a picture shows: a small picture model (MobileNet V2, Google, Apache 2.0) written out in plain sums. See windows/pictures/make.py
// for its file. The numbers of a picture lie point by point, all of one point together.
#include "csheaf.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint32_t kind, keep, k, stride, in, out; float lo, hi; float *w; float *b; } step;
struct sheaf_sight { uint32_t steps, things; step *s; };
enum { SIDE = 224, MOST = 112 * 112 * 96, FIRST = 112 * 112 * 27 };

struct sheaf_sight *sheaf_sight_make(const uint8_t *d, size_t size) {
    uint32_t h[4];
    if (size < 20 || memcmp(d, "SHPI", 4)) return NULL;
    memcpy(h, d + 4, 16);
    if (h[0] != 1 || h[1] == 0 || h[1] > 200 || h[2] == 0 || h[2] > 100000 || h[3] > size - 20) return NULL;
    struct sheaf_sight *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->things = h[2]; m->s = calloc(h[1], sizeof(step));
    const uint8_t *at = d + 20, *end = at + h[3];
    uint32_t side = SIDE, deep = 3, kept = 0;
    for (uint32_t i = 0; m->s && i < h[1]; i++) {
        uint32_t n[7]; float f[3]; step *s = &m->s[i];
        if ((size_t)(end - at) < 40) goto bad;
        memcpy(n, at, 28); memcpy(f, at + 28, 12); at += 40; m->steps = i + 1;
        s->kind = n[0]; s->keep = n[1]; s->k = n[2]; s->stride = n[3]; s->in = n[4]; s->out = n[5]; s->lo = f[1]; s->hi = f[2];
        // Every size is followed through, so that a damaged file is turned down here and nothing is written beyond its room later.
        if (s->kind == 1 || s->kind == 2) {
            if (s->in != deep || s->out == 0 || s->out > 4096 || (s->k != 1 && s->k != 3) || s->stride < 1 || s->stride > 2 || (s->kind == 2 && (s->out != deep || s->k != 3)) || (s->kind == 1 && s->k == 3 && deep != 3)) goto bad;
            side = (side + s->stride - 1) / s->stride; deep = s->out;
            if ((uint64_t)side * side * deep > MOST) goto bad;
            size_t c = (size_t)s->k * s->k * s->in * (s->kind == 2 ? 1 : s->out), whole = (c + 3) / 4 * 4;
            if ((size_t)(end - at) < whole + s->out * 4) goto bad;
            s->w = malloc(c * 4); s->b = malloc(s->out * 4);
            if (!s->w || !s->b) goto bad;
            for (size_t j = 0; j < c; j++) s->w[j] = ((int)at[j] - (int)n[6]) * f[0];
            at += whole; memcpy(s->b, at, s->out * 4); at += s->out * 4;
        } else if (s->kind == 3) { if (kept != side * side * deep || !kept) goto bad; }
        else if (s->kind == 4) side = 1;
        else goto bad;
        if (s->keep) kept = side * side * deep;
    }
    if (m->s && side == 1 && deep == m->things) return m;
bad:
    sheaf_sight_free(m);
    return NULL;
}
void sheaf_sight_free(struct sheaf_sight *m) {
    if (!m) return;
    if (m->s) for (uint32_t i = 0; i < m->steps; i++) { free(m->s[i].w); free(m->s[i].b); }
    free(m->s); free(m);
}

static void within(float *x, size_t n, float lo, float hi) { for (size_t i = 0; i < n; i++) { float v = x[i]; v = v < lo ? lo : v; x[i] = v > hi ? hi : v; } }
// Nine neighbours of a point, each number with its own.
static void nine(const float *const p[9], const float *w, const float *b, float *o, size_t n) {
    memcpy(o, b, n * 4);
    for (int t = 0; t < 9; t++) if (p[t]) sheaf_multiply_add(p[t], w + (size_t)t * n, o, o, n);
}

int sheaf_sight_look(const struct sheaf_sight *m, const uint8_t *rgb, float *out) {
    float *room = malloc(((size_t)MOST * 3 + FIRST) * 4);
    if (!room) return 0;
    float *x = room, *y = room + MOST, *kept = y + MOST, *first = kept + MOST;
    int side = SIDE, deep = 3;
    for (int i = 0; i < SIDE * SIDE * 3; i++) x[i] = ((int)rgb[i] - 128) * 0.0078125f;
    for (uint32_t i = 0; i < m->steps; i++) {
        const step *s = &m->s[i];
        if (s->kind == 3) { for (size_t j = 0; j < (size_t)side * side * deep; j++) x[j] += kept[j]; within(x, (size_t)side * side * deep, s->lo, s->hi); }
        else if (s->kind == 4) {
            for (int c = 0; c < deep; c++) { float t = 0; for (int j = 0; j < side * side; j++) t += x[(size_t)j * deep + c]; y[c] = t / (side * side); }
            side = 1; memcpy(x, y, (size_t)deep * 4);
        } else {
            const int st = s->stride, to = (side + st - 1) / st, k = s->k, edge = (to - 1) * st + k - side, before = (edge > 0 ? edge : 0) / 2;
            const size_t n = s->out;
            if (s->kind == 2) {
                for (int r = 0; r < to; r++) for (int c = 0; c < to; c++) {
                    const float *p[9];
                    for (int t = 0; t < 9; t++) { int a = r * st - before + t / 3, b = c * st - before + t % 3; p[t] = a < 0 || b < 0 || a >= side || b >= side ? NULL : x + ((size_t)a * side + b) * n; }
                    nine(p, s->w, s->b, y + ((size_t)r * to + c) * n, n);
                }
            } else {
                const float *from = x; size_t in = s->in;
                if (k == 3) {
                    in = 27; from = first;
                    for (int r = 0; r < to; r++) for (int c = 0; c < to; c++) for (int t = 0; t < 9; t++) {
                        int a = r * st - before + t / 3, b = c * st - before + t % 3; float *q = first + ((size_t)r * to + c) * 27 + t * 3;
                        if (a < 0 || b < 0 || a >= side || b >= side) q[0] = q[1] = q[2] = 0; else memcpy(q, x + ((size_t)a * side + b) * 3, 12);
                    }
                }
                sheaf_product((size_t)to * to, n, in, 1, from, in, s->w, in, 1, y, n);
                for (int j = 0; j < to * to; j++) sheaf_scaled_add(y + j * n, 1, s->b, y + j * n, n);
            }
            side = to; deep = (int)n;
            within(y, (size_t)side * side * deep, s->lo, s->hi);
            float *z = x; x = y; y = z;
        }
        if (s->keep) memcpy(kept, x, (size_t)side * side * deep * 4);
    }
    float top = sheaf_max(x, m->things), sum = 0;
    for (uint32_t i = 0; i < m->things; i++) sum += out[i] = expf(x[i] - top);
    for (uint32_t i = 0; i < m->things; i++) out[i] /= sum;
    free(room);
    return 1;
}
