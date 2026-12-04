// df_float.c - libcc11: integers to double, rounded to nearest even (fp.h)
#define DOUBLE
#include "fp.h"

double __floatsidf(int32_t i) {
  return from_rep(fp_from_int(i < 0 ? SIGN : 0, i < 0 ? 0 - (uint64_t)i : (uint64_t)i));
}
double __floatunsidf(uint32_t i) { return from_rep(fp_from_int(0, i)); }
double __floatdidf(int64_t i) {
  return from_rep(fp_from_int(i < 0 ? SIGN : 0, i < 0 ? 0 - (uint64_t)i : (uint64_t)i));
}
double __floatundidf(uint64_t i) { return from_rep(fp_from_int(0, i)); }
