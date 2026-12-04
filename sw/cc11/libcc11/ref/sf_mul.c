// sf_mul.c - libcc11: float * (fp.h)
#define SINGLE
#include "fp.h"

float __mulsf3(float a, float b) { return from_rep(fp_mul(to_rep(a), to_rep(b))); }
