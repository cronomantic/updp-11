// df_mul.c - libcc11: double * (fp.h)
#define DOUBLE
#include "fp.h"

double __muldf3(double a, double b) { return from_rep(fp_mul(to_rep(a), to_rep(b))); }
