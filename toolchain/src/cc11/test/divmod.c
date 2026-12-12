#include "test.h"

// (cc11) A division and a remainder of the same operands with one DIV
// (parse.c, ND_DIVMOD): the pairs it makes, and those it must not make

static int digits(unsigned n) {         // n = n / 10 straight from the DIV
  int s = 0;
  while (n) {
    s += n % 10;
    n /= 10;
  }
  return s;
}

static char buf[8];

static char *utoa10(unsigned n) {
  char *p = buf + 7;
  *p = 0;
  do {
    *--p = '0' + n % 10;
    n /= 10;
  } while (n);
  return p;
}

static int sdigits(int n) {             // signed: the remainder takes n's sign
  int s = 0;
  for (int i = 0; i < 5; i++) {
    s = s * 3 + n % 7;
    n = n / 7;
  }
  return s;
}

static int scratch(int n, int d) {      // a variable divisor; the quotient later
  int s = 0;
  for (int i = 0; i < 3; i++) {
    int r = n % d;
    s += r;
    s += n / d * 100;
    n += 11;
  }
  return s;
}

static unsigned big(unsigned n, unsigned d) {   // past 32767: __udiv
  unsigned s = 0;
  for (int i = 0; i < 2; i++) {
    unsigned q = n / d;
    s = s * 7 + q;
    s += n % d;
    n -= 1000;
  }
  return s;
}

static int written(int n) {             // n written between: two DIVs
  int s = 0;
  for (int i = 0; i < 2; i++) {
    s += n % 10;
    n += 3;
    s += n / 10 * 100;
  }
  return s;
}

static int cond_first(int n, int c) {   // the first may not be computed
  int s = 0;
  for (int i = 0; i < 2; i++) {
    s += c ? n % 10 : 0;
    s += n / 10 * 100;
    c = !c;
  }
  return s;
}

static int through_ptr(int n) {         // its address taken: a store may change it
  int s = 0, *p = &n;
  for (int i = 0; i < 2; i++) {
    s += n % 10;
    *p = 47;
    s += n / 10 * 100;
  }
  return s;
}

static int jump_in(int n, int k) {      // a label between: the jump skips the first
  int s = 0, i = 0;
  if (k)
    goto in;
  for (; i < 2; i++) {
    s += n % 10;
  in:
    s += n / 10 * 100;
    n++;
  }
  return s;
}

static int cases(int n, int k) {        // a case between
  int s = 0;
  for (int i = 0; i < 2; i++)
    switch (k) {
    case 0:
      s += n % 10;
    case 1:
      s += n / 10 * 100;
    }
  return s;
}

static int in_if(int n) {               // the second in an if's condition
  int s = 0;
  for (int i = 0; i < 2; i++) {
    s += n % 10;
    if (n / 10 == 4)
      s += 1000;
    n += 10;
  }
  return s;
}

static int twice(int n) {               // the same quotient twice
  int s = 0;
  for (int i = 0; i < 2; i++) {
    s += n / 9;
    s += n / 9 * 10;
  }
  return s;
}

static int narrow(unsigned char c) {    // a char widened
  int s = 0;
  for (int i = 0; i < 2; i++) {
    s += c % 10;
    s += c / 10 * 100;
  }
  return s;
}

static int dest_used(int n) {           // q read before the second: a scratch
  int q = 5, s = 0;
  for (int i = 0; i < 2; i++) {
    s += n % 10 + q;
    q = n / 10;
  }
  return s + q;
}

static char lbuf[12];

static char *number(unsigned long n, int d) {   // unsigned long: one __udiv32
  lbuf[d] = 0;
  while (d--) {
    lbuf[d] = '0' + (int)(n % 10);
    n /= 10;
  }
  return lbuf;
}

static unsigned long lscratch(unsigned long n, unsigned long d) {
  unsigned long s = 0;
  for (int i = 0; i < 2; i++) {
    unsigned long q = n / d;
    s += n % d;
    s = s * 3 + q;
    n += 100000;
  }
  return s;
}

static long lsigned(long n) {           // signed long: not paired, still right
  long s = 0;
  for (int i = 0; i < 2; i++) {
    s += n % 10;
    n /= 10;
  }
  return s;
}

int main() {
  ASSERT(15, digits(12345));
  ASSERT(24, digits(65535));
  ASSERT(0, strcmp(utoa10(40961), "40961"));
  ASSERT(0, strcmp(utoa10(0), "0"));
  ASSERT(0, strcmp(utoa10(65535), "65535"));
  // 1000 = 2626 base 7, reversed: 6,2,6,2,0
  ASSERT(((6 * 3 + 2) * 3 + 6) * 3 * 3 + 2 * 3, sdigits(1000));
  ASSERT(-(((6 * 3 + 2) * 3 + 6) * 3 * 3 + 2 * 3), sdigits(-1000));
  ASSERT(100 / 7 * 100 + 100 % 7 + 111 / 7 * 100 + 111 % 7 + 122 / 7 * 100 + 122 % 7,
         scratch(100, 7));
  ASSERT(-100 / 7 * 100 + -100 % 7 + -89 / 7 * 100 + -89 % 7 + -78 / 7 * 100 + -78 % 7,
         scratch(-100, 7));
  ASSERT((unsigned)((60000u / 300 + 60000u % 300) * 7 + 59000u / 300 + 59000u % 300),
         big(60000, 300));
  ASSERT((unsigned)((60001u / 40000 + 60001u % 40000) * 7 + 59001u / 40000 + 59001u % 40000),
         big(60001, 40000));
  ASSERT(7 + 400 + 0 + 400, written(37));
  ASSERT(7 + 300 + 0 + 300, cond_first(37, 1));
  ASSERT(300 + 7 + 300, cond_first(37, 0));
  ASSERT(7 + 400 + 7 + 400, through_ptr(37));
  ASSERT(300 + 8 + 300, jump_in(37, 1));
  ASSERT(7 + 300 + 8 + 300, jump_in(37, 0));
  ASSERT(2 * (7 + 300), cases(37, 0));
  ASSERT(2 * 300, cases(37, 1));
  ASSERT(7 + 7 + 1000, in_if(37));
  ASSERT(2 * (11 + 110), twice(100));
  ASSERT(2 * (5 + 2500), narrow(255));
  ASSERT(7 + 5 + 7 + 3 + 3, dest_used(37));

  ASSERT(0, strcmp(number(4000000123ul, 10), "4000000123"));
  ASSERT(0, strcmp(number(65536ul, 7), "0065536"));
  // n = 1000000, d = 300000: q 3, r 100000; then 1100000: q 3, r 200000
  ASSERT((int)(((100000ul + 0) * 3 + 3 + 200000ul) * 3 + 3),
         (int)lscratch(1000000ul, 300000ul));
  ASSERT(-7 - 3, (int)lsigned(-123437l));

  printf("OK\n");
  return 0;
}
