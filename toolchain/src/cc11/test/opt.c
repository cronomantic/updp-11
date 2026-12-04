#include "test.h"

// (cc11: the optimizer's forms, docs/cc11.md section 4: operands, changes in
// place, conditions, x++ and ++x as values, locals in registers with (rN)+
// and k(rN), cmpb, sob, the tables of switch. Each function is small, with
// no wider values, so that its locals go to registers.)

static int count_after(const char *s)          // while (*++s): ++s's value, a register
{
  int n = 0;
  while (*++s)
    n++;
  return n;
}

static int my_strlen(const char *s)            // (rN)+ as a condition
{
  const char *p = s;
  while (*p++)
    ;
  return p - s - 1;
}

static void my_copy(char *d, const char *s, int n)      // movb (r2)+,(r3)+, jsob
{
  do
    *d++ = *s++;
  while (--n);
}

static int my_cmp(const char *a, const char *b) // cmpb of two chars
{
  while (*a && *a == *b) {
    a++;
    b++;
  }
  return (unsigned char)*a - (unsigned char)*b;
}

static int sum_back(const int *p, int n)        // *--p: -(rN)
{
  int s = 0;
  p += n;
  while (n--)
    s += *--p;
  return s;
}

struct pt { int x, y; char c; };

static int pt_sum(struct pt *p, int k)           // k(rN): members through a register
{
  p->y += k;
  p->c |= 0x40;
  return p->x - p->y + p[1].x;
}

static int post_pre(int a)                      // x++ and ++x as values
{
  int b = a++;
  int c = ++a;
  int d = a--;
  return b * 1000 + c * 100 + d * 10 + a;
}

static int sw_dense(int v)                      // a table of jumps
{
  switch (v) {
  case 0: return 10;
  case 1: return 11;
  case 2: return 12;
  case 4: return 14;
  case 5: return 15;
  case 6: return 16;
  case 7: return 17;
  default: return -1;
  }
}

static int sw_neg(int v)                        // a table from a negative value
{
  switch (v) {
  case -3: return 3;
  case -2: return 2;
  case -1: return 1;
  case 0: return 0;
  case 1: return -1;
  case 2: return -2;
  case 3: return -3;
  }
  return 99;
}

static int rmw(int *p, unsigned u)              // changes in place
{
  *p += 5;
  *p -= 1;
  *p |= 0x100;
  *p &= ~2;
  *p ^= 1;
  u >>= 3;
  u <<= 1;
  return *p + (int)u;
}

static unsigned char shift_char(unsigned char a, int b)        // (chibicc's type of a << b)
{
  return (unsigned char)(a << b);
}

static int cond_assign(int n)                   // while (--n): sob
{
  int k = 0;
  while (--n)
    k += 2;
  return k;
}

int main() {
  char buf[16];
  int v[5] = {1, 2, 3, 4, 5};
  struct pt pts[2] = {{10, 3, 1}, {7, 0, 0}};
  int x = 0x10;

  ASSERT(3, count_after("abcd"));
  ASSERT(0, count_after("a"));
  ASSERT(5, my_strlen("hello"));
  ASSERT(0, my_strlen(""));
  my_copy(buf, "copied", 7);
  ASSERT(0, my_cmp(buf, "copied"));
  ASSERT(1, my_cmp("b", "a") > 0);
  ASSERT(1, my_cmp("a", "b") < 0);
  ASSERT(1, my_cmp("ab", "a") > 0);
  ASSERT(15, sum_back(v, 5));
  ASSERT(3, sum_back(v, 2));
  ASSERT(10 - 8 + 7, pt_sum(pts, 5));
  ASSERT(8, pts[0].y);
  ASSERT(0x41, pts[0].c);
  ASSERT(5 * 1000 + 7 * 100 + 7 * 10 + 6, post_pre(5));
  ASSERT(10, sw_dense(0));
  ASSERT(14, sw_dense(4));
  ASSERT(17, sw_dense(7));
  ASSERT(-1, sw_dense(3));
  ASSERT(-1, sw_dense(8));
  ASSERT(-1, sw_dense(-1));
  ASSERT(3, sw_neg(-3));
  ASSERT(-3, sw_neg(3));
  ASSERT(99, sw_neg(4));
  ASSERT(99, sw_neg(-4));
  ASSERT(((0x10 + 4) | 0x100) - 0 + ((40 >> 3) << 1) ^ 1, rmw(&x, 40));
  ASSERT((0x114 & ~2) ^ 1, x);
  ASSERT(0, shift_char(220, 6));
  ASSERT(128, shift_char(1, 7));
  ASSERT(8, cond_assign(5));
  ASSERT(0, cond_assign(1));

  printf("OK\n");
  return 0;
}
