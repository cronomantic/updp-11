/* softfp_host.c - libcc11's floating point, its model in C (sw/cc11/libcc11/ref, fp.h), against the
 * PC's FPU, bit for bit (sim/softfp_check.py builds it with the PC's compiler
 * and those sources).
 *
 *   softfp_host N SEED     N random cases of each operation; exit 1 on a difference
 *
 * The operands: random bits, but mostly of chosen kinds (0, subnormals, the
 * largest and smallest normals, infinities, NaNs, values near 1, near each
 * other, integers) so that the edges come up. Any NaN equals any NaN (the
 * FPU's payloads and sign differ from libcc11's: the standard leaves them
 * open). Conversions to integers only where C defines them.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

float __addsf3(float, float), __subsf3(float, float), __mulsf3(float, float),
    __divsf3(float, float);
double __adddf3(double, double), __subdf3(double, double), __muldf3(double, double),
    __divdf3(double, double);
int __eqsf2(float, float), __nesf2(float, float), __ltsf2(float, float), __lesf2(float, float),
    __gtsf2(float, float), __gesf2(float, float), __unordsf2(float, float);
int __eqdf2(double, double), __nedf2(double, double), __ltdf2(double, double),
    __ledf2(double, double), __gtdf2(double, double), __gedf2(double, double),
    __unorddf2(double, double);
int32_t __fixsfsi(float), __fixdfsi(double);
uint32_t __fixunssfsi(float), __fixunsdfsi(double);
int64_t __fixsfdi(float), __fixdfdi(double);
uint64_t __fixunssfdi(float), __fixunsdfdi(double);
float __floatsisf(int32_t), __floatunsisf(uint32_t), __floatdisf(int64_t), __floatundisf(uint64_t);
double __floatsidf(int32_t), __floatunsidf(uint32_t), __floatdidf(int64_t), __floatundidf(uint64_t);
double __extendsfdf2(float);
float __truncdfsf2(double);

static uint64_t state;

static uint64_t rnd(void) {           /* xorshift64* */
  state ^= state >> 12;
  state ^= state << 25;
  state ^= state >> 27;
  return state * 2685821657736338717ULL;
}

static uint32_t fbits(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }
static uint64_t dbits(double d) { uint64_t u; memcpy(&u, &d, 8); return u; }
static float fval(uint32_t u) { float f; memcpy(&f, &u, 4); return f; }
static double dval(uint64_t u) { double d; memcpy(&d, &u, 8); return d; }

/* An operand of a chosen kind: exponent field and significand */
static uint64_t operand(int sig_bits, int exp_bits, uint64_t near) {
  uint64_t max_exp = (1ULL << exp_bits) - 1, sig_mask = (1ULL << sig_bits) - 1, e, s;
  int k = (int)(rnd() % 16);
  uint64_t r = rnd();
  switch (k) {
  case 0: e = 0; s = 0; break;                                  /* 0 */
  case 1: e = 0; s = r & sig_mask; break;                       /* subnormal */
  case 2: e = 0; s = r & sig_mask >> (r % sig_bits); break;     /* tiny subnormal */
  case 3: e = 1 + r % 3; s = rnd() & sig_mask; break;           /* smallest normals */
  case 4: e = max_exp - 1 - r % 3; s = rnd() & sig_mask; break; /* largest normals */
  case 5: e = max_exp; s = 0; break;                            /* infinity */
  case 6: e = max_exp; s = (r & sig_mask) | 1; break;           /* NaN */
  case 7:                                                       /* near the other one */
    return (near + (rnd() % 7) - 3) ^ ((rnd() & 1) << (sig_bits + exp_bits));
  case 8: e = (max_exp >> 1) + (int)(r % 5) - 2; s = rnd() & sig_mask; break;   /* near 1 */
  case 9: e = (max_exp >> 1) + r % 70; s = rnd() & sig_mask & ~(sig_mask >> (r % (sig_bits + 1))); break;
  case 10: e = (max_exp >> 1) + r % 64; s = rnd() & sig_mask; break;           /* integer range */
  case 11: e = (max_exp >> 1) - 2 + r % 6; s = (r & 1) ? sig_mask : 0; break;
  default: return rnd() & ((1ULL << (sig_bits + exp_bits + 1)) - 1);          /* anything */
  }
  return (rnd() & 1) << (sig_bits + exp_bits) | e << sig_bits | s;
}

static uint32_t fop(uint32_t near) { return (uint32_t)operand(23, 8, near); }
static uint64_t dop(uint64_t near) { return operand(52, 11, near); }

static int fails;

static void bad(const char *what, uint64_t a, uint64_t b, uint64_t got, uint64_t want) {
  if (fails++ < 20)
    printf("DIFF %s %016llx %016llx: libcc11 %016llx, FPU %016llx\n", what, (unsigned long long)a,
           (unsigned long long)b, (unsigned long long)got, (unsigned long long)want);
}

static int fsame(uint32_t x, uint32_t y) {
  int xn = (x & 0x7FFFFFFF) > 0x7F800000, yn = (y & 0x7FFFFFFF) > 0x7F800000;
  return xn || yn ? xn && yn : x == y;
}

static int dsame(uint64_t x, uint64_t y) {
  int xn = (x & 0x7FFFFFFFFFFFFFFFULL) > 0x7FF0000000000000ULL;
  int yn = (y & 0x7FFFFFFFFFFFFFFFULL) > 0x7FF0000000000000ULL;
  return xn || yn ? xn && yn : x == y;
}

static int sgn(int c) { return (c > 0) - (c < 0); }

int main(int argc, char **argv) {
  long n = argc > 1 ? atol(argv[1]) : 100000;
  state = argc > 2 ? strtoull(argv[2], 0, 10) * 2654435761ULL + 1 : 1;
  for (long i = 0; i < n; i++) {
    /* float */
    uint32_t ua = fop(0), ub = fop(ua);
    volatile float a = fval(ua), b = fval(ub);
    float r;
#define FCHK(name, mine, fpu) \
    r = fpu; \
    if (!fsame(fbits(mine), fbits(r))) bad(name, ua, ub, fbits(mine), fbits(r));
    FCHK("addsf", __addsf3(a, b), a + b);
    FCHK("subsf", __subsf3(a, b), a - b);
    FCHK("mulsf", __mulsf3(a, b), a * b);
    FCHK("divsf", __divsf3(a, b), a / b);
    int un = a != a || b != b;
    if (!un && sgn(__ltsf2(a, b)) != (a < b ? -1 : a > b)) bad("cmpsf", ua, ub, __ltsf2(a, b), 0);
    if ((__eqsf2(a, b) == 0) != (a == b)) bad("eqsf", ua, ub, __eqsf2(a, b), a == b);
    if ((__nesf2(a, b) != 0) != (a != b)) bad("nesf", ua, ub, __nesf2(a, b), a != b);
    if ((__ltsf2(a, b) < 0) != (a < b)) bad("ltsf", ua, ub, __ltsf2(a, b), a < b);
    if ((__lesf2(a, b) <= 0) != (a <= b)) bad("lesf", ua, ub, __lesf2(a, b), a <= b);
    if ((__gtsf2(a, b) > 0) != (a > b)) bad("gtsf", ua, ub, __gtsf2(a, b), a > b);
    if ((__gesf2(a, b) >= 0) != (a >= b)) bad("gesf", ua, ub, __gesf2(a, b), a >= b);
    if ((__unordsf2(a, b) != 0) != un) bad("unordsf", ua, ub, __unordsf2(a, b), un);
    if (a > -2147483648.0f && a < 2147483648.0f && __fixsfsi(a) != (int32_t)a)
      bad("fixsfsi", ua, 0, (uint32_t)__fixsfsi(a), (uint32_t)(int32_t)a);
    if (a > -1.0f && a < 4294967296.0f && __fixunssfsi(a) != (uint32_t)a)
      bad("fixunssfsi", ua, 0, __fixunssfsi(a), (uint32_t)a);
    if (a > -9223372036854775808.0f && a < 9223372036854775808.0f && __fixsfdi(a) != (int64_t)a)
      bad("fixsfdi", ua, 0, (uint64_t)__fixsfdi(a), (uint64_t)(int64_t)a);
    if (a > -1.0f && a < 18446744073709551616.0f && __fixunssfdi(a) != (uint64_t)a)
      bad("fixunssfdi", ua, 0, __fixunssfdi(a), (uint64_t)a);
    if (!dsame(dbits(__extendsfdf2(a)), dbits((double)a)))
      bad("extendsfdf2", ua, 0, dbits(__extendsfdf2(a)), dbits((double)a));

    /* double */
    uint64_t va = dop(0), vb = dop(va);
    volatile double c = dval(va), d = dval(vb);
    double s;
#define DCHK(name, mine, fpu) \
    s = fpu; \
    if (!dsame(dbits(mine), dbits(s))) bad(name, va, vb, dbits(mine), dbits(s));
    DCHK("adddf", __adddf3(c, d), c + d);
    DCHK("subdf", __subdf3(c, d), c - d);
    DCHK("muldf", __muldf3(c, d), c * d);
    DCHK("divdf", __divdf3(c, d), c / d);
    un = c != c || d != d;
    if ((__eqdf2(c, d) == 0) != (c == d)) bad("eqdf", va, vb, __eqdf2(c, d), c == d);
    if ((__nedf2(c, d) != 0) != (c != d)) bad("nedf", va, vb, __nedf2(c, d), c != d);
    if ((__ltdf2(c, d) < 0) != (c < d)) bad("ltdf", va, vb, __ltdf2(c, d), c < d);
    if ((__ledf2(c, d) <= 0) != (c <= d)) bad("ledf", va, vb, __ledf2(c, d), c <= d);
    if ((__gtdf2(c, d) > 0) != (c > d)) bad("gtdf", va, vb, __gtdf2(c, d), c > d);
    if ((__gedf2(c, d) >= 0) != (c >= d)) bad("gedf", va, vb, __gedf2(c, d), c >= d);
    if ((__unorddf2(c, d) != 0) != un) bad("unorddf", va, vb, __unorddf2(c, d), un);
    if (c > -2147483649.0 && c < 2147483648.0 && __fixdfsi(c) != (int32_t)c)
      bad("fixdfsi", va, 0, (uint32_t)__fixdfsi(c), (uint32_t)(int32_t)c);
    if (c > -1.0 && c < 4294967296.0 && __fixunsdfsi(c) != (uint32_t)c)
      bad("fixunsdfsi", va, 0, __fixunsdfsi(c), (uint32_t)c);
    if (c > -9223372036854775808.0 && c < 9223372036854775808.0 && __fixdfdi(c) != (int64_t)c)
      bad("fixdfdi", va, 0, (uint64_t)__fixdfdi(c), (uint64_t)(int64_t)c);
    if (c > -1.0 && c < 18446744073709551616.0 && __fixunsdfdi(c) != (uint64_t)c)
      bad("fixunsdfdi", va, 0, __fixunsdfdi(c), (uint64_t)c);
    if (!fsame(fbits(__truncdfsf2(c)), fbits((float)c)))
      bad("truncdfsf2", va, 0, fbits(__truncdfsf2(c)), fbits((float)c));

    /* integers to both: random widths */
    uint64_t w = rnd() >> (rnd() % 64);
    volatile int32_t i32 = (int32_t)w;
    volatile uint32_t u32 = (uint32_t)w;
    volatile int64_t i64 = (int64_t)(w ^ -(rnd() & 1));
    volatile uint64_t u64 = w;
    FCHK("floatsisf", __floatsisf(i32), (float)i32);
    FCHK("floatunsisf", __floatunsisf(u32), (float)u32);
    FCHK("floatdisf", __floatdisf(i64), (float)i64);
    FCHK("floatundisf", __floatundisf(u64), (float)u64);
    DCHK("floatsidf", __floatsidf(i32), (double)i32);
    DCHK("floatunsidf", __floatunsidf(u32), (double)u32);
    DCHK("floatdidf", __floatdidf(i64), (double)i64);
    DCHK("floatundidf", __floatundidf(u64), (double)u64);
  }
  printf("%s: %ld cases of each, %d differences\n", fails ? "FAIL" : "ok", n, fails);
  return fails != 0;
}
