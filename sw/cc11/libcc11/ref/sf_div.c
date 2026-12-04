// sf_div.c - libcc11: float / (fp.h)
#define SINGLE
#include "fp.h"

float __divsf3(float a, float b) { return from_rep(fp_div(to_rep(a), to_rep(b))); }
