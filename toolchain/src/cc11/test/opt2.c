#include "test.h"

// (cc11's own: the forms of stage 5 and after, docs/cc11.md section 4: NEG,
// COM, ASL, ASR in place, memory as a source, longs without R2-R3, loops with
// the condition at the bottom; checked against GCC with sim/cc11_oracle.py)

int gi;
unsigned gu;
signed char gc;
unsigned char guc;
long gl, gl2;
unsigned long gul;
int arr[5] = {10, 20, 30, 40, 50};
unsigned char barr[4] = {1, 0x80, 0xFE, 7};
struct pt { int x, y; signed char c; unsigned char u; } pts[2] = {{1, 2, -3, 200}, {4, 5, 6, 7}};

static int neg_in_place(int *p, struct pt *s) {
  gi = -gi;
  gu = ~gu;
  gc = -gc;
  guc = ~guc;
  s->x = -s->x;
  s->c = ~s->c;
  p[1] = -p[1];
  return gi + gu + gc + guc + s->x + s->c + p[1];
}

static int shifts(void) {
  int r = 0;
  gi = -7;
  gi = gi >> 1;          // -4
  r += gi;
  gu = 0x8001;
  gu = gu >> 1;          // 0x4000
  r += gu == 0x4000;
  gc = -128;
  gc = gc >> 1;          // -64
  r += gc;
  guc = 0x81;
  guc = guc >> 1;        // 0x40
  r += guc;
  guc = 0xC1;
  guc = guc << 1;        // 0x82
  r += guc;
  gc = 0x41;
  gc = gc << 2;          // 0x04
  r += gc;
  gi = 0x4001;
  gi = gi << 2;          // 0x0004
  r += gi;
  gi = -9;
  gi >>= 2;              // -3
  r += gi;
  gu = (int)0x8000 >> 1 == -0x4000;
  r += gu;
  return r;              // -4 + 1 - 64 + 64 + 130 + 4 + 4 - 3 + 1 = 133
}

static long id(long x) { return x; }
static unsigned long uid(unsigned long x) { return x; }

static int longs(void) {
  int r = 0;
  gl = 0x12345678L;
  gl2 = 0x0F0F0F0FL;
  r += (gl & 0xFFL) == 0x78;
  r += (gl & 0xFFFF0000L) == 0x12340000L;
  r += (gl & id(gl2)) == 0x02040608L;
  r += (gl ^ id(gl2)) == 0x1D3B5977L;
  r += (id(gl) ^ gl2) == 0x1D3B5977L;
  r += id(gl) == id(0x12345678L);
  r += id(gl) < id(0x12345679L);
  r += !(id(gl) <= id(0x12345677L));
  r += id(-1L) < id(0L);
  gul = 0xFFFFFFFFUL;
  r += !(uid(gul) < uid(1UL));
  gl &= id(gl2);
  r += gl == 0x02040608L;
  gl ^= id(gl2);
  r += gl == 0x0D0B0907L;
  gl = id(gl2) * 3;
  r += gl == 0x2D2D2D2DL;
  gl = id(1000000L) / 7;
  r += gl == 142857L;
  return r;              // 14
}

static int memsrc(int *p, struct pt *s, int i) {
  int t = 0;
  t += p[i];
  t += p[1];
  t -= p[-1 + i];
  t |= s->y << 8;
  gi = 0;
  gi += p[i + 1];
  gi = p[i];
  guc = barr[i];
  gc = s->c;
  return t + gi + guc + gc;
}

static int loops(void) {
  int r = 0, i;
  unsigned char c;
  for (i = 0; i < 5; i++)
    r += arr[i];
  for (i = 5; i < 3; i++)          // never
    r += 1000;
  for (i = 0; i != 0; i++)         // never
    r += 2000;
  for (c = 250; c != 4; c++)       // 250..255, 0..3: 10 turns
    r++;
  for (unsigned u = 0xFFFF; u > 2; u = 0)   // once
    r += 7;
  i = 3;
  while (i--)
    r += 100;
  for (i = 0; i < 10; i++) {
    if (i & 1)
      continue;
    if (i == 8)
      break;
    r += i;                        // 0 2 4 6
  }
  return r;                        // 150 + 10 + 7 + 300 + 12 = 479
}

static int acc;
static int add1(int a) { acc += a; return a + 1; }
static int add2(int a, int b) { acc += a * b; return a + b; }
static int add3(int a, int b, int c) { acc += a - b + c; return a * 100 + b * 10 + c; }

// the drops of calls deferred and joined (f(a); g(b);), and the calls whose
// arguments come from other calls, in every order
static int calls(int x) {
  acc = 0;
  add1(x);
  add2(x, 2);
  add1(add2(1, 2));
  add3(add1(1), x, add2(2, 3));
  int r = add3(1, add1(x), 3);
  r += add2(add1(add1(1)), add3(x, 1, 2)) + add1(2);
  add1(r);
  return acc;                       // (GCC gives the same)
}

// x / 2 (signed: toward 0) and x % k used as an index, from R1
static int half(int x) { return x / 2; }
static int mod_index(int x, unsigned u) { return arr[x % 3 + 1] + arr[u % 5]; }

// without a frame: the parameters from SP, past what was pushed; with one
// when a parameter's address is taken
struct two { int a, b; };
static int pick(int x, int y) { return add2(y, x) + add3(x + 1, y, x); }
static int by_value(struct two t, int k) { return t.a * k + t.b; }
static int addr_of(int x) { int *p = &x; return *p + 1; }
static long wide_arg(long v, int k) { return v + k; }

// while (n--) as SUB #1 and a jump on the borrow; *p++ as a source (r)+
static int sum_n(int *p, int n) { int s = 0; while (n--) s += *p++; return s + n; }
static int count_u(unsigned u) { int c = 0; while (u--) c++; return c; }

// arrays at constant indices without code (a[1] is -6(r5), g[1][2] is
// _g+12, s.v[2]), &a[2] as an argument (mov r5,-(sp); add #k,(sp))
int g2[3][4];
struct withv { int x; int v[3]; } gsv;
static int sum3(int *p, int n) { int s = 0; while (n--) s += *p++; return s; }
static int consts(int k) {
  int a[4];
  a[0] = k;
  a[1] = k * 2;
  a[2] = 5;
  a[3] = 6;
  g2[1][2] = 7;
  gsv.v[2] = 8;
  return a[1] + g2[1][2] + gsv.v[2] + *a + sum3(&a[2], 2) + sum3(a, 1);
}

// an address inside the index of another (each with its own _a(r0)): an
// array of pointers indexed twice, a[b[i]] (found by Gemfall's logo)
static const char *const rows[3] = {".#.##", "#...#", "####."};
static int idx[4] = {3, 0, 2, 1};
static int hashes(void) {
  int n = 0;
  for (int r = 0; r < 3; r++)
    for (int c = 0; rows[r][c]; c++)
      if (rows[r][c] == '#')
        n += r * 10 + c;
  return n;
}
static int nested(int i) { return arr[idx[i]] + g2[idx[i] - 1][idx[i + 1]]; }

// locals sharing a register when they are not live together (stage 8):
// loops one after another, a value carried over a loop, a loop inside a
// loop, a statement expression, a goto (no sharing)
static int share(int n) {
  int total = 0, carried = 5;
  for (int i = 0; i < n; i++)
    total += i;
  for (int j = 0; j < n; j++) {
    int sq = j * j;
    for (int k = 0; k < 2; k++) {
      int t = sq + k;
      total += t;
    }
    carried += j;
  }
  int a = 3, b = 4;
  total += a * b + ({ int y = a + b; y * 2; }) + a;
  for (int m = 0; m < 3; m++) {
    int fresh = m + 100;
    total += fresh;
  }
  return total + carried;
}
static int with_goto(int n) {
  int s = 0, i = 0;
again:
  s += i;
  if (++i < n)
    goto again;
  int z = s * 2;
  return z + i;
}

int main() {
  ASSERT(3086, calls(7));
  // 0+1+2+3 = 6; j: 2*(0+1+4+9) + 4 = 32; 12 + 14 + 3 = 29; 303; carried 5 + 6 = 11
  ASSERT(6 + 32 + 29 + 303 + 11, share(4));
  ASSERT(2 * 10 + 5, with_goto(5));
  ASSERT(1 + 3 + 4 + 10 + 14 + 20 + 21 + 22 + 23, hashes());
  g2[2][0] = 9;
  ASSERT(40 + 9, nested(0));
  ASSERT(6 + 7 + 8 + 3 + 11 + 3, consts(3));
  ASSERT(10 + 20 + 30 - 1, sum_n(arr, 3));  // (n ends at -1)
  ASSERT(-1, sum_n(arr, 0));
  ASSERT(0, count_u(0));
  ASSERT(5, count_u(5));
  ASSERT(5 + 514, pick(4, 1));              // add2(1, 4); add3(5, 1, 4)
  struct two t = {3, 4};
  ASSERT(3 * 5 + 4, by_value(t, 5));
  ASSERT(8, addr_of(7));
  ASSERT(1, wide_arg(70000L, -1) == 69999L);
  ASSERT(-1, half(-3));
  ASSERT(0, half(-1));
  ASSERT(1, half(3));
  ASSERT(-16384, half(-32768));
  ASSERT(16383, half(32767));
  ASSERT(0, half(0));
  ASSERT(10 + 50, mod_index(-4, 9));   // -4 % 3 = -1: arr[0]; 9 % 5: arr[4]
  ASSERT(30 + 10, mod_index(4, 10));   // arr[2], arr[0]
  gi = 5; gu = 0x00F0; gc = 3; guc = 0x0F;
  // -5 + 0xFF0F + -3 + 0xF0 + -1 + 2 + -20: in 16 bits
  ASSERT((int)(-5 + 0xFF0F - 3 + 0xF0 - 1 + 2 - 20), neg_in_place(arr, pts));
  ASSERT(-5, gi);
  ASSERT(-3, gc);
  ASSERT(0xF0, guc);
  ASSERT(-1, pts[0].x);
  ASSERT(2, pts[0].c);
  ASSERT(-20, arr[1]);
  arr[1] = 20;
  pts[0].x = 1;
  pts[0].c = -3;
  ASSERT(133, shifts());
  ASSERT(14, longs());
  // i = 2: t = 30 + 20 - 20 = 30, | 2 << 8 = 542; gi = 30; guc = 0xFE; gc = -3
  ASSERT(542 + 30 + 0xFE - 3, memsrc(arr, pts, 2));
  ASSERT(479, loops());
  printf("OK\n");
  return 0;
}
