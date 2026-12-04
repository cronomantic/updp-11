// df_add.c - libcc11: double + and - (fp.h)
#define DOUBLE
#include "fp.h"

double __adddf3(double a, double b) { return from_rep(fp_add(to_rep(a), to_rep(b))); }
double __subdf3(double a, double b) { return from_rep(fp_add(to_rep(a), to_rep(b) ^ SIGN)); }
