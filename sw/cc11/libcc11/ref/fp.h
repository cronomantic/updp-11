// fp.h - libcc11: IEEE 754 arithmetic in software, the model in C of fp.s
// (docs/cc11.md section 4): what it does, in a form checked against the PC's
// FPU. cc11 compiles it, but too big for now: libcc11 has fp.s instead.
//
// Written once for both formats: the file that includes it defines SINGLE
// (float, binary32) or DOUBLE (double, binary64). Round to nearest, ties to
// even; subnormals, infinities and NaNs as the standard says (a NaN operand
// comes back quiet; an invalid operation gives the quiet NaN 7FC00000 /
// 7FF8000000000000); no exception flags nor other rounding modes.
//
// A value travels as its bits (rep_t): the functions of the files that
// include this take and give float or double, and work on the bits with
// to_rep and from_rep. Nothing here uses floating point, so it compiles to
// the same results with cc11 and with the PC's compiler (sim/softfp_check.py
// checks it against the PC's FPU, and fp.s against the PC). The static inline
// functions are only emitted where they are used.
#include <stdint.h>

#if defined(SINGLE)
typedef float fp_t;
typedef uint32_t rep_t;
#define SIG_BITS 23
#define EXP_BITS 8
#elif defined(DOUBLE)
typedef double fp_t;
typedef uint64_t rep_t;
#define SIG_BITS 52
#define EXP_BITS 11
#else
#error "fp.h: SINGLE or DOUBLE"
#endif

#define BITS (SIG_BITS + EXP_BITS + 1)
#define ONE ((rep_t)1)
#define IMPLICIT (ONE << SIG_BITS)
#define SIG_MASK (IMPLICIT - 1)
#define SIGN (ONE << (BITS - 1))
#define ABS_MASK (SIGN - 1)
#define MAX_EXP ((1 << EXP_BITS) - 1)
#define BIAS (MAX_EXP >> 1)
#define INF ((rep_t)MAX_EXP << SIG_BITS)
#define QUIET (IMPLICIT >> 1)
#define QNAN (INF | QUIET)

static inline rep_t to_rep(fp_t x) {
  union { fp_t f; rep_t r; } u;
  u.f = x;
  return u.r;
}

static inline fp_t from_rep(rep_t r) {
  union { fp_t f; rep_t r; } u;
  u.r = r;
  return u.f;
}

// A subnormal's significand (not 0) with its leading bit moved up to
// IMPLICIT; returns the exponent it then has (1 or less)
static inline int normalize(rep_t *sig) {
  int shift = 0;
  while (!(*sig & IMPLICIT)) {
    *sig <<= 1;
    shift++;
  }
  return 1 - shift;
}

// x >> n (0 < n), the bits shifted out ORed into the lowest one (sticky)
static inline rep_t shift_sticky(rep_t x, int n) {
  if (n >= BITS)
    return x != 0;
  return x >> n | ((x << (BITS - n)) != 0);
}

// The value of a sign, a biased exponent e and a significand whose leading
// bit is at IMPLICIT << 3 (three more bits below it: guard, round and
// sticky), rounded to nearest even: an infinity past the largest, a
// subnormal or 0 below the smallest
static inline rep_t pack(rep_t sign, int e, rep_t sig) {
  if (e >= MAX_EXP)
    return sign | INF;
  if (e <= 0) {
    sig = shift_sticky(sig, 1 - e);
    e = 0;
  }
  int rgs = (int)(sig & 7);
  rep_t r = (sig >> 3 & SIG_MASK) | (rep_t)e << SIG_BITS | sign;
  if (rgs > 4 || (rgs == 4 && (r & 1)))
    r++;                                // (a carry goes on into the exponent)
  return r;
}

// The exponent field and the significand (the implicit bit added, or the
// subnormal normalized); *e is the exponent of that significand
static inline rep_t unpack(rep_t abs, int *e) {
  rep_t sig = abs & SIG_MASK;
  *e = (int)(abs >> SIG_BITS);
  if (*e)
    sig |= IMPLICIT;
  else
    *e = normalize(&sig);
  return sig;
}

// a + b
static inline rep_t fp_add(rep_t a, rep_t b) {
  rep_t aAbs = a & ABS_MASK, bAbs = b & ABS_MASK;
  if (aAbs - 1 >= INF - 1 || bAbs - 1 >= INF - 1) {    // a 0, an infinity or a NaN
    if (aAbs > INF)
      return a | QUIET;
    if (bAbs > INF)
      return b | QUIET;
    if (aAbs == INF)
      return (a ^ b) == SIGN ? QNAN : a;              // inf - inf
    if (bAbs == INF)
      return b;
    if (!aAbs)
      return bAbs ? b : a & b;                        // (-0 only for -0 + -0)
    return a;
  }
  if (bAbs > aAbs) {                    // a the larger
    rep_t t = a;
    a = b;
    b = t;
    t = aAbs;
    aAbs = bAbs;
    bAbs = t;
  }
  int aExp, bExp;
  rep_t aSig = unpack(aAbs, &aExp) << 3, bSig = unpack(bAbs, &bExp) << 3;
  if (aExp != bExp)
    bSig = shift_sticky(bSig, aExp - bExp);
  if ((a ^ b) & SIGN) {
    aSig -= bSig;
    if (!aSig)
      return 0;                         // x - x is +0
    while (!(aSig & IMPLICIT << 3)) {
      aSig <<= 1;
      aExp--;
    }
  } else {
    aSig += bSig;
    if (aSig & IMPLICIT << 4) {
      aSig = aSig >> 1 | (aSig & 1);
      aExp++;
    }
  }
  return pack(a & SIGN, aExp, aSig);
}

// The product of two significands (IMPLICIT up to 2 * IMPLICIT - 1) in hi:lo
static inline void wide_mul(rep_t a, rep_t b, rep_t *hi, rep_t *lo) {
#ifdef SINGLE
  uint64_t p = (uint64_t)a * b;
  *hi = (rep_t)(p >> 32);
  *lo = (rep_t)p;
#else
  uint64_t aH = a >> 32, aL = a & 0xFFFFFFFF, bH = b >> 32, bL = b & 0xFFFFFFFF;
  uint64_t mid = aH * bL + aL * bH;     // (each under 2^53: no carry out)
  uint64_t l = aL * bL, m = mid << 32;
  *lo = l + m;
  *hi = aH * bH + (mid >> 32) + (*lo < l);
#endif
}

// a * b
static inline rep_t fp_mul(rep_t a, rep_t b) {
  rep_t aAbs = a & ABS_MASK, bAbs = b & ABS_MASK, sign = (a ^ b) & SIGN;
  if (aAbs - 1 >= INF - 1 || bAbs - 1 >= INF - 1) {
    if (aAbs > INF)
      return a | QUIET;
    if (bAbs > INF)
      return b | QUIET;
    if (aAbs == INF)
      return bAbs ? sign | INF : QNAN;                // inf * 0
    if (bAbs == INF)
      return aAbs ? sign | INF : QNAN;
    return sign;                                      // a 0
  }
  int aExp, bExp;
  rep_t aSig = unpack(aAbs, &aExp), bSig = unpack(bAbs, &bExp), hi, lo;
  wide_mul(aSig, bSig, &hi, &lo);
  // the product: its leading bit at 2 * SIG_BITS or one more
  int e = aExp + bExp - BIAS, s = SIG_BITS - 3;
  if (hi & ONE << (2 * SIG_BITS + 1 - BITS)) {
    e++;
    s++;
  }
  rep_t sig = hi << (BITS - s) | lo >> s | ((lo << (BITS - s)) != 0);
  return pack(sign, e, sig);
}

// a / b
static inline rep_t fp_div(rep_t a, rep_t b) {
  rep_t aAbs = a & ABS_MASK, bAbs = b & ABS_MASK, sign = (a ^ b) & SIGN;
  if (aAbs - 1 >= INF - 1 || bAbs - 1 >= INF - 1) {
    if (aAbs > INF)
      return a | QUIET;
    if (bAbs > INF)
      return b | QUIET;
    if (aAbs == INF)
      return bAbs == INF ? QNAN : sign | INF;         // inf / inf
    if (bAbs == INF)
      return sign;
    if (!aAbs)
      return bAbs ? sign : QNAN;                      // 0 / 0
    return sign | INF;                                // x / 0
  }
  int aExp, bExp;
  rep_t aSig = unpack(aAbs, &aExp), bSig = unpack(bAbs, &bExp);
  int e = aExp - bExp + BIAS;
  if (aSig < bSig) {
    aSig <<= 1;
    e--;
  }
  // the quotient in [1, 2): a bit at a time, SIG_BITS + 3 of them (with the
  // guard and round bits), then the sticky one from the remainder
  rep_t q = 0, r = aSig;
  for (int i = 0; i < SIG_BITS + 3; i++) {
    q <<= 1;
    if (r >= bSig) {
      r -= bSig;
      q |= 1;
    }
    r <<= 1;
  }
  return pack(sign, e, q << 1 | (r != 0));
}

// Comparisons, as libgcc's: <0, 0 or >0 as a < b, a == b or a > b (+0 and
// -0 equal); `unordered` when a NaN is in it
static inline int fp_cmp(rep_t a, rep_t b, int unordered) {
  rep_t aAbs = a & ABS_MASK, bAbs = b & ABS_MASK;
  if (aAbs > INF || bAbs > INF)
    return unordered;
  if (!(aAbs | bAbs))
    return 0;
  if (!(a & b & SIGN)) {                // (one at least positive: as integers)
    if ((a ^ b) & SIGN)
      return a & SIGN ? -1 : 1;
    return a < b ? -1 : a > b;
  }
  return a > b ? -1 : a < b;            // both negative: the larger the smaller
}

// The value of an integer: its sign (SIGN or 0) and magnitude
static inline rep_t fp_from_int(rep_t sign, uint64_t m) {
  if (!m)
    return 0;
  int lead = 63;
  while (!(m & 0x8000000000000000ULL)) {
    m <<= 1;
    lead--;
  }
  // m now has its leading bit at 63: down to SIG_BITS + 3
  int s = 63 - (SIG_BITS + 3);
  rep_t sig = (rep_t)(m >> s) | ((m << (64 - s)) != 0);
  return pack(sign, BIAS + lead, sig);
}

// The magnitude of a, truncated to an integer, if under 2^bits; else all
// ones (and a NaN as an infinity)
static inline uint64_t fp_to_uint(rep_t a, int bits) {
  int e = (int)(a >> SIG_BITS & MAX_EXP) - BIAS;
  if (e < 0)
    return 0;
  if (e >= bits)
    return ~(uint64_t)0;
  uint64_t sig = (a & SIG_MASK) | IMPLICIT;
  return e < SIG_BITS ? sig >> (SIG_BITS - e) : sig << (e - SIG_BITS);
}

// a to a signed integer of `bits` bits, toward 0; out of range (and a NaN)
// the largest or the smallest, by the sign
static inline int64_t fp_to_int(rep_t a, int bits) {
  uint64_t max = ~(uint64_t)0 >> (65 - bits);         // 2^(bits-1) - 1
  uint64_t m = fp_to_uint(a & ABS_MASK, bits);
  if (a & SIGN)
    return m > max ? -(int64_t)max - 1 : -(int64_t)m;
  return m > max ? (int64_t)max : (int64_t)m;
}

// a to an unsigned integer of `bits` bits: a negative one is 0, too large all
// ones
static inline uint64_t fp_to_unsigned(rep_t a, int bits) {
  if ((a & SIGN) && (a & ABS_MASK) <= INF)
    return 0;
  uint64_t m = fp_to_uint(a & ABS_MASK, 64);
  if (bits < 64 && m >> bits)
    return ~(uint64_t)0 >> (64 - bits);
  return m;
}
