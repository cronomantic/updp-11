// rt.c - What chibicc's tests take from the C library and from test/common,
// for cc11 on the ISA model (compiled by cc11 itself; sim/cc11_check.py).
// assert prints what fails and counts it (rt_fails); exit(n) is HALT with
// R0 = n. The console: the DL11 (XCSR 177564, XBUF 177566).
#include <stdarg.h>

#define XCSR (*(volatile int *)0177564)
#define XBUF (*(volatile int *)0177566)

void exit(int n) {
  asm("mov 4(r5),r0");
  asm("halt");
}

int putchar(int c) {
  while (!(XCSR & 0200))
    ;
  XBUF = c;
  return c;
}

unsigned strlen(char *s) {
  unsigned n = 0;
  while (s[n])
    n++;
  return n;
}

int strcmp(char *p, char *q) {
  for (; *p == *q; p++, q++)
    if (!*p)
      return 0;
  return (unsigned char)*p - (unsigned char)*q;
}

int strncmp(char *p, char *q, unsigned n) {
  for (; n; n--, p++, q++) {
    if (*p != *q)
      return (unsigned char)*p - (unsigned char)*q;
    if (!*p)
      return 0;
  }
  return 0;
}

int memcmp(char *p, char *q, unsigned n) {
  for (; n; n--, p++, q++)
    if (*p != *q)
      return (unsigned char)*p - (unsigned char)*q;
  return 0;
}

void *memcpy(void *dest, void *src, unsigned n) {
  char *d = dest, *s = src;
  while (n--)
    *d++ = *s++;
  return dest;
}

void *memset(void *s, int c, unsigned n) {
  char *p = s;
  while (n--)
    *p++ = c;
  return s;
}

// A small vsprintf: %d %i %u %x %o %c %s %%, a width, - and 0
static char *out_p;
static int out_n;

static void out(int c) {
  if (out_p)
    *out_p++ = c;
  else
    putchar(c);
  out_n++;
}

static void out_num(unsigned v, int base, int neg, int width, int left, int zero) {
  char buf[8];
  int n = 0;
  do {
    buf[n++] = "0123456789abcdef"[v % base];
    v /= base;
  } while (v);
  int len = n + neg;
  if (neg && zero)
    out('-');
  if (!left)
    for (; len < width; len++)
      out(zero ? '0' : ' ');
  if (neg && !zero)
    out('-');
  while (n)
    out(buf[--n]);
  if (left)
    for (; len < width; len++)
      out(' ');
}

int vsprintf(char *buf, char *fmt, va_list ap) {
  out_p = buf;
  out_n = 0;
  for (; *fmt; fmt++) {
    if (*fmt != '%') {
      out(*fmt);
      continue;
    }
    fmt++;
    int left = 0, zero = 0, width = 0;
    if (*fmt == '-')
      left = 1, fmt++;
    if (*fmt == '0')
      zero = 1, fmt++;
    while (*fmt >= '0' && *fmt <= '9')
      width = width * 10 + *fmt++ - '0';
    int prec = 6;
    if (*fmt == '.') {
      prec = 0;
      for (fmt++; *fmt >= '0' && *fmt <= '9'; fmt++)
        prec = prec * 10 + *fmt - '0';
    }
    if (*fmt == 'L' || *fmt == 'l')
      fmt++;
    switch (*fmt) {
    case 'f': {                         // (cc11: a double, as the tests print them)
      double v = va_arg(ap, double), r = 0.5;
      if (v < 0) {
        out('-');
        v = -v;
      }
      for (int i = 0; i < prec; i++)
        r /= 10;
      v += r;
      unsigned long n = v;
      double f = v - n;
      char d[12];
      int k = 0;
      do
        d[k++] = '0' + n % 10;
      while (n /= 10);
      while (k)
        out(d[--k]);
      if (prec)
        out('.');
      for (int i = 0; i < prec; i++) {
        f *= 10;
        int digit = f;
        out('0' + digit);
        f -= digit;
      }
      break;
    }
    case 'd':
    case 'i': {
      int v = va_arg(ap, int);
      out_num(v < 0 ? -(unsigned)v : v, 10, v < 0, width, left, zero);
      break;
    }
    case 'u':
      out_num(va_arg(ap, unsigned), 10, 0, width, left, zero);
      break;
    case 'x':
      out_num(va_arg(ap, unsigned), 16, 0, width, left, zero);
      break;
    case 'o':
      out_num(va_arg(ap, unsigned), 8, 0, width, left, zero);
      break;
    case 'c':
      out(va_arg(ap, int));
      break;
    case 's': {
      char *s = va_arg(ap, char *);
      int len = strlen(s);
      if (!left)
        for (; len < width; len++)
          out(' ');
      while (*s)
        out(*s++);
      if (left)
        for (; len < width; len++)
          out(' ');
      break;
    }
    default:
      out(*fmt);
    }
  }
  if (out_p)
    *out_p = 0;
  return out_n;
}

int sprintf(char *buf, char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int n = vsprintf(buf, fmt, ap);
  va_end(ap);
  return n;
}

int printf(char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  int n = vsprintf(0, fmt, ap);
  va_end(ap);
  return n;
}

// Each wrong value printed; the test goes on, and its start ends with HALT and
// R0 = the number of wrong values (rt_fails)
int rt_fails;

void assert(int expected, int actual, char *code) {
  if (expected != actual) {
    printf("%s => %d expected but got %d\n", code, expected, actual);
    rt_fails++;
  }
}

// From test/common: what the tests call or refer to (cc11: 16-bit int; the
// values of the char_fn... family keep their meaning at 16 bits)
static int static_fn() { return 5; }
int ext1 = 5;
int *ext2 = &ext1;
int ext3 = 7;
int ext_fn1(int x) { return x; }
int ext_fn2(int x) { return x; }
int common_ext2 = 3;
static int common_local;

int false_fn() { return 512; }
int true_fn() { return 513; }
int char_fn() { return (2<<8)+3; }
int short_fn() { return 5; }

int uchar_fn() { return (2<<10)-1-4; }
int ushort_fn() { return -1-7; }

int schar_fn() { return (2<<10)-1-4; }
int sshort_fn() { return -1-7; }

int add_all(int n, ...) {
  va_list ap;
  va_start(ap, n);

  int sum = 0;
  for (int i = 0; i < n; i++)
    sum += va_arg(ap, int);
  return sum;
}

float add_float(float x, float y) {
  return x + y;
}

double add_double(double x, double y) {
  return x + y;
}

int add10_int(int x1, int x2, int x3, int x4, int x5, int x6, int x7, int x8, int x9, int x10) {
  return x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + x9 + x10;
}

float add10_float(float x1, float x2, float x3, float x4, float x5, float x6, float x7, float x8, float x9, float x10) {
  return x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + x9 + x10;
}

double add10_double(double x1, double x2, double x3, double x4, double x5, double x6, double x7, double x8, double x9, double x10) {
  return x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + x9 + x10;
}

typedef struct { int a,b; short c; char d; } Ty4;
typedef struct { int a; float b; double c; } Ty5;
typedef struct { unsigned char a[3]; } Ty6;

int struct_test4(Ty4 x, int n) {
  switch (n) {
  case 0: return x.a;
  case 1: return x.b;
  case 2: return x.c;
  default: return x.d;
  }
}

int struct_test5(Ty5 x, int n) {
  switch (n) {
  case 0: return x.a;
  case 1: return x.b;
  default: return x.c;
  }
}

int struct_test6(Ty6 x, int n) {
  return x.a[n];
}

typedef struct { long a, b, c; } Ty7;

int struct_test7(Ty7 x, int n) {
  switch (n) {
  case 0: return x.a;
  case 1: return x.b;
  default: return x.c;
  }
}

Ty4 struct_test24(void) {
  return (Ty4){10, 20, 30, 40};
}

Ty5 struct_test25(void) {
  return (Ty5){10, 20, 30};
}

Ty6 struct_test26(void) {
  return (Ty6){10, 20, 30};
}

typedef struct { unsigned char a[10]; } Ty20;
typedef struct { unsigned char a[20]; } Ty21;

Ty20 struct_test27(void) {
  return (Ty20){10, 20, 30, 40, 50, 60, 70, 80, 90, 100};
}

Ty21 struct_test28(void) {
  return (Ty21){1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20};
}
