// df_div.c - libcc11: double / (fp.h)
#define DOUBLE
#include "fp.h"

double __divdf3(double a, double b) { return from_rep(fp_div(to_rep(a), to_rep(b))); }
