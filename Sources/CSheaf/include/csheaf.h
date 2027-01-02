#pragma once
#include <stddef.h>
#include <stdint.h>
// The sums Sheaf's reader is made of, for computers without Apple's Accelerate. On Intel and AMD they use the wide registers (AVX2) when
// the processor has them, and the narrow ones when it does not.

/// c (rows × columns) = by · a (rows × inner) · b, where b is inner × columns, or its transpose when `turned`.
void sheaf_product(size_t rows, size_t columns, size_t inner, float by, const float *a, size_t a_step, const float *b, size_t b_step, int turned, float *c, size_t c_step);
float sheaf_dot(const float *a, const float *b, size_t n);
float sheaf_sum(const float *a, size_t n);
float sheaf_largest(const float *a, size_t n);        // 0 or more: of the sizes, not the numbers
float sheaf_max(const float *a, size_t n);
void sheaf_exp(float *x, size_t n);
/// d = a · by + c
void sheaf_scaled_add(const float *a, float by, const float *c, float *d, size_t n);
/// d = a · b + c
void sheaf_multiply_add(const float *a, const float *b, const float *c, float *d, size_t n);
void sheaf_scale(const float *a, float by, float *d, size_t n);
void sheaf_shift(const float *a, float by, float *d, size_t n);
void sheaf_widen(const int8_t *a, float *d, size_t n);
/// 1 when the wide registers are in use.
int sheaf_is_wide(void);

/// The layers of the small language model, for processors that are quick with small whole numbers (see reader.c). `from` is where the
/// layers begin in the model's file. NULL when the processor has no such thing. `most`: 1 for 13 bits only, 3 for whatever is there.
struct sheaf_layers;
struct sheaf_layers *sheaf_layers_make(const void *from, int layers, int width, int inner, int heads, int most);
void sheaf_layers_free(struct sheaf_layers *m);
int sheaf_layers_kind(const struct sheaf_layers *m);
/// The bytes that `sheaf_layers_run` needs beside x for a text of n pieces.
size_t sheaf_layers_room(const struct sheaf_layers *m, int n);
/// Sends one text of n pieces (n × width, in place) through every layer. May be called from several threads, each with a room of its own.
void sheaf_layers_run(const struct sheaf_layers *m, float *x, int n, void *room);

/// What a picture shows (see pictures.c). NULL when the file is not what it should be.
struct sheaf_sight;
struct sheaf_sight *sheaf_sight_make(const uint8_t *file, size_t size);
void sheaf_sight_free(struct sheaf_sight *m);
/// `rgb`: 224 by 224 points, three bytes each. `out`: how sure it is of each thing it knows, together 1. 0 when there is no memory.
int sheaf_sight_look(const struct sheaf_sight *m, const uint8_t *rgb, float *out);
