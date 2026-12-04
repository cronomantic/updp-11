// df_trunc.c - libcc11: double to float, rounded to nearest even (fp.h for
// the float)
#define SINGLE
#include "fp.h"

static inline uint64_t df_rep(double x) {
  union { double f; uint64_t r; } u;
  u.f = x;
  return u.r;
}

float __truncdfsf2(double x) {
  uint64_t a = df_rep(x), abs = a & 0x7FFFFFFFFFFFFFFFULL;
  rep_t sign = (rep_t)(a >> 32) & SIGN;
  if (abs >= 0x7FF0000000000000ULL) {   // an infinity, or a NaN (quiet, its high bits)
    if (abs == 0x7FF0000000000000ULL)
      return from_rep(sign | INF);
    return from_rep(sign | QNAN | ((rep_t)(abs >> 29) & SIG_MASK));
  }
  int e = (int)(abs >> 52);
  if (!e)                               // a subnormal double: 0 as a float
    return from_rep(sign);
  // the significand to SIG_BITS + 3 bits below its leading one, with sticky
  uint64_t sig = (abs & 0xFFFFFFFFFFFFFULL) | 0x10000000000000ULL;
  rep_t s = (rep_t)(sig >> 26) | ((sig & 0x3FFFFFF) != 0);
  return from_rep(pack(sign, e - 1023 + BIAS, s));
}
