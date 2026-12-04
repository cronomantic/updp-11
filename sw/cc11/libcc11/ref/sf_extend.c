// sf_extend.c - libcc11: float to double, exact (fp.h for the double)
#define DOUBLE
#include "fp.h"

static inline uint32_t sf_rep(float x) {
  union { float f; uint32_t r; } u;
  u.f = x;
  return u.r;
}

double __extendsfdf2(float x) {
  uint32_t a = sf_rep(x), abs = a & 0x7FFFFFFF, sig = abs & 0x7FFFFF;
  rep_t sign = (rep_t)(a & 0x80000000) << 32;
  if (abs >= 0x7F800000) {              // an infinity, or a NaN (quiet)
    rep_t r = sign | INF | (rep_t)sig << 29;
    return from_rep(abs > 0x7F800000 ? r | QUIET : r);
  }
  if (!abs)
    return from_rep(sign);
  int e = (int)(abs >> 23);
  if (!e) {                             // a subnormal: a normal double
    e = 1;
    while (!(sig & 0x800000)) {
      sig <<= 1;
      e--;
    }
    sig &= 0x7FFFFF;
  }
  return from_rep(sign | (rep_t)(e + BIAS - 127) << SIG_BITS | (rep_t)sig << 29);
}
