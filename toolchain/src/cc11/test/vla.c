#include "test.h"

// (cc11: the sizes of a 16-bit int and pointer; the rest of the file, cc11's)

// a VLA parameter, an array of VLAs, and a VLA in a function with locals in
// registers (R2-R4 saved below R5, taken back by __cretN)
static int sum(int n, int a[n]) {
  int s = 0;
  for (int i = 0; i < n; i++)
    s += a[i];
  return s;
}

static int trace(int n, int m, int a[n][m]) {
  int s = 0;
  for (int i = 0; i < n && i < m; i++)
    s += a[i][i];
  return s;
}

static int squares(int n) {
  int a[n];
  for (int i = 0; i < n; i++)
    a[i] = i * i;
  return sum(n, a);
}

// SP as it is: a VLA in a loop is freed each turn, and after the loop
static unsigned sp_now(void) {
  int x;
  return (unsigned)&x;
}

static int leak;   // (SP after the loops less SP before them, in the function)

static int turns(int k) {
  int s = 0;
  unsigned before = sp_now();
  for (int t = 0; t < k; t++) {
    int a[t % 7 + 20];
    a[0] = t;
    a[t % 7 + 19] = 1;
    if (t % 3 == 0)
      continue;
    s += a[0] + a[t % 7 + 19];
    if (t == 1000)
      break;
  }
  unsigned after = sp_now();   // (alone: -O0 pushes before for the -)
  leak = after - before;
  return s;
}

static int nested(int k) {
  int s = 0;
  int i = 0;
  unsigned before = sp_now();
  while (i < k) {
    for (int j = 0; j < 3; j++) {
      char b[i + j + 40];
      b[i + j + 39] = (char)j;
      s += b[i + j + 39];
    }
    i++;
  }
  do {
    long c[k];
    c[k - 1] = 5;
    s += (int)c[k - 1];
  } while (--k > 0);
  unsigned after = sp_now();   // (alone: -O0 pushes before for the -)
  leak = after - before;
  return s;
}

// recursion: each call its own VLA
static int rec(int n) {
  int a[n + 1];
  a[n] = n;
  if (n == 0)
    return 0;
  return a[n] + rec(n - 1);
}

// a VLA whose size is computed once, at its declaration
static int once(int n) {
  int a[n];
  n = 100;
  return sizeof(a) / sizeof(a[0]);
}

// a goto back over a VLA frees it: the same size again at the same address
static int reuse(void) {
  int n = 0, same = 0;
  int *first = 0;
again:;
  int x[n % 4 + 1];
  if (n % 4 == 0) {
    if (!first)
      first = x;
    same += first == x;
  }
  x[n % 4] = n;
  if (++n < 400)
    goto again;
  return same;
}

// a function that calls alloca: a label leaves SP, so the block made before
// it is not taken by the VLA after it
static int keep(void) {
  char *p = alloca(8);
  int n = 0, s = 0;
  p[6] = p[7] = 'k';   // (where v[n] would land, v at the function's start)
back:;
  char v[n + 1];
  v[n] = 'v';
  s += p[6] == 'k' && p[7] == 'k';
  if (++n < 20)
    goto back;
  return s;
}

// alloca among arguments already pushed: they go down with SP
static int add3(int x, char *p, int y) { return x + p[0] + y; }

static int vla2(int n) {
  int x[n][n + 1];
  for (int i = 0; i < n; i++)
    for (int j = 0; j <= n; j++)
      x[i][j] = i * 10 + j;
  int (*p)[n + 1] = x;
  return p[n - 1][n] + trace(n, n + 1, x);
}

// the length a parameter's VLA loses in becoming a pointer is still evaluated,
// in order: n is 2 and m 6 in the body, and b points to int[2]
static int lens(int n, int a[n++], int m, int b[m *= 2][n]) {
  return n * 100 + m * 10 + sizeof(*b);
}

int main() {
  ASSERT(10, ({ int n=5; int x[n]; sizeof(x); }));
  ASSERT((5+1)*(8*2)*2, ({ int m=5, n=8; int x[m+1][n*2]; sizeof(x); }));

  ASSERT(2, ({ char n=10; int (*x)[n][n+2]; sizeof(x); }));
  ASSERT(240, ({ char n=10; int (*x)[n][n+2]; sizeof(*x); }));
  ASSERT(24, ({ char n=10; int (*x)[n][n+2]; sizeof(**x); }));
  ASSERT(2, ({ char n=10; int (*x)[n][n+2]; sizeof(***x); }));

  ASSERT(30, ({ char n=3; int x[5][n]; sizeof(x); }));
  ASSERT(6, ({ char n=3; int x[5][n]; sizeof(*x); }));

  ASSERT(30, ({ char n=3; int x[n][5]; sizeof(x); }));
  ASSERT(10, ({ char n=3; int x[n][5]; sizeof(*x); }));

  ASSERT(0, ({ int n=10; int x[n+1][n+6]; int *p=x; for (int i = 0; i<sizeof(x)/2; i++) p[i]=i; x[0][0]; }));
  ASSERT(5, ({ int n=10; int x[n+1][n+6]; int *p=x; for (int i = 0; i<sizeof(x)/2; i++) p[i]=i; x[0][5]; }));
  ASSERT(5*16+2, ({ int n=10; int x[n+1][n+6]; int *p=x; for (int i = 0; i<sizeof(x)/2; i++) p[i]=i; x[5][2]; }));

  ASSERT(10, ({ int n=5; sizeof(char[2][n]); }));

  ASSERT(285, squares(10));
  ASSERT(4, once(4));
  ASSERT(55, rec(10));
  ASSERT(45 + 0 + 11 + 22 + 33 + 44, vla2(5));
  {
    // (2000 turns of 40 bytes or more: past the stack, were they kept)
    ASSERT(6654, turns(2000));   // (the sum wraps at 16 bits)
    ASSERT(0, leak);
    ASSERT(3 * 50 + 5 * 50, nested(50));
    ASSERT(0, leak);
  }
  ASSERT(264, ({ int x[1]; int y[1][2]; lens(1, x, 3, y); }));
  ASSERT(100, reuse());
  ASSERT(20, keep());
  ASSERT(1 + 'q' + 3, ({ int n = 3; add3(1, ({ char *p = alloca(n); p[0] = 'q'; p; }), 3); }));
  ASSERT(1 + 'r' + 3, ({ int n = 3; add3(1, ({ char v[n]; v[0] = 'r'; v; }), 3); }));

  printf("OK\n");
  return 0;
}
