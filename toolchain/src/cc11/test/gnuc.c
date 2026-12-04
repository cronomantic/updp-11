#include "test.h"

// (cc11's own: the GNU C that picolibc uses, docs/cc11.md section 7)

_Static_assert(sizeof(int) == 2, "int of 16 bits");

#if !__has_attribute(__weak__) || !__has_attribute(alias) || __has_attribute(no_such_one)
#error "__has_attribute"
#endif
#if !defined(__has_builtin) || !__has_builtin(__builtin_clz) || __has_builtin(__builtin_no_such_one)
#error "__has_builtin"
#endif

static int real(int x) { return x + 1; }
extern __typeof(real) other __attribute__((__alias__("real")));
extern int weakother(int) __attribute__((__weak__, __alias__("real")));
#ifndef __GNUC__  // (cc11: weak references that stay undefined: not in GCC pdp11's a.out)
__attribute__((weak)) int nowhere(void);
extern int nowhere_var __attribute__((weak));
#endif
int __attribute__((weak)) wdef = 3;
int renamed(int) __asm__("_real2");
int real2(int x) { return x * 2; }
static int f1(void), f2(void);
static int f1(void) { return 11; }
static int f2(void) { return 22; }
void *__attribute__((__unused__)) self(void *p) { return p; }

int main() {
  ASSERT(4, other(3));
  ASSERT(5, weakother(4));
#ifndef __GNUC__
  ASSERT(0, (int)nowhere);
  ASSERT(0, (int)&nowhere_var);
#endif
  ASSERT(3, wdef);
  ASSERT(14, renamed(7));
  ASSERT(33, f1() + f2());
  ASSERT(1, ({ char c; self(&c) == &c; }));
  ASSERT(5, ({ __typeof(wdef) x = __extension__ 5; _Static_assert(sizeof(x) == 2, "x"); x; }));
  ASSERT(7, ({ int x = 7; __asm__ __volatile__("" : : "r"(x) : "memory"); x; }));

  ASSERT(15, __builtin_clz(1));
  ASSERT(0, __builtin_clz(0x8000));
  ASSERT(7, __builtin_clz(0x100));
  ASSERT(31, __builtin_clzl(1));
  ASSERT(12, __builtin_clzl(0x80000L));
  ASSERT(63, __builtin_clzll(1));
  ASSERT(20, __builtin_clzll(0x80000000000LL));
  ASSERT(0, __builtin_ctz(1));
  ASSERT(15, __builtin_ctz(0x8000));
  ASSERT(19, __builtin_ctzl(0x80000L));
  ASSERT(43, __builtin_ctzll(0x80000000000LL));
  ASSERT(0, __builtin_ffs(0));
  ASSERT(1, __builtin_ffs(1));
  ASSERT(5, __builtin_ffs(0x30));
  ASSERT(20, __builtin_ffsl(0x80000L));
  ASSERT(44, __builtin_ffsll(0x80000000000LL));
  ASSERT(0, __builtin_ffsll(0));
  ASSERT(3, __builtin_expect(3, 1));

  ASSERT(1, ({ double d = __builtin_nan(""); d != d; }));
  ASSERT(1, ({ float f = __builtin_nanf(""); f != f; }));
  ASSERT(1, __builtin_inf() > 1e308);
  ASSERT(1, __builtin_huge_valf() > 3e38f);
  ASSERT(1, -__builtin_inf() < -1e308);

  printf("OK\n");
  return 0;
}
