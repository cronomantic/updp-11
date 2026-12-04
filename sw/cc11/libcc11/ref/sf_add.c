// sf_add.c - libcc11: float + and - (fp.h)
#define SINGLE
#include "fp.h"

float __addsf3(float a, float b) { return from_rep(fp_add(to_rep(a), to_rep(b))); }
float __subsf3(float a, float b) { return from_rep(fp_add(to_rep(a), to_rep(b) ^ SIGN)); }
