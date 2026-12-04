#include "test.h"

// (cc11: alignments of 2 at most, as in GCC pdp11, where the object files
// end; the x86-64 alignments of 8, 16, 32 and 512 became 2, and the shifts
// fit the widths of 16, 32 and 64 bits)

int _Alignas(2) g1;
int _Alignas(2) g2;
char g3;
int g4;
long g5;
char g6;

int main() {
  ASSERT(1, _Alignof(char));
  ASSERT(2, _Alignof(short));
  ASSERT(2, _Alignof(int));
  ASSERT(2, _Alignof(long));
  ASSERT(2, _Alignof(long long));
  ASSERT(1, _Alignof(char[3]));
  ASSERT(2, _Alignof(int[3]));
  ASSERT(1, _Alignof(struct {char a; char b;}[2]));
  ASSERT(2, _Alignof(struct {char a; long b;}[2]));

  ASSERT(1, ({ _Alignas(char) char x, y; &y-&x; }));
  ASSERT(2, ({ _Alignas(long) char x, y; &y-&x; }));
  ASSERT(2, ({ _Alignas(2) char x, y; &y-&x; }));
  ASSERT(2, ({ _Alignas(2) int *x, *y; ((char *)&y)-((char *)&x); }));
  ASSERT(2, ({ struct { _Alignas(2) char x, y; } a; &a.y-&a.x; }));
  ASSERT(2, ({ struct T { _Alignas(2) char a; }; _Alignof(struct T); }));

  ASSERT(0, (long)(char *)&g1 % 2);
  ASSERT(0, (long)(char *)&g2 % 2);
  ASSERT(0, (long)(char *)&g4 % 2);
  ASSERT(0, (long)(char *)&g5 % 2);

  ASSERT(1, ({ char x; _Alignof(x); }));
  ASSERT(2, ({ int x; _Alignof(x); }));
  ASSERT(1, ({ char x; _Alignof x; }));
  ASSERT(2, ({ int x; _Alignof x; }));

  ASSERT(1, _Alignof(char) << 15 >> 15);
  ASSERT(1, (unsigned long)_Alignof(char) << 31 >> 31);
  ASSERT(1, ({ char x; (unsigned long long)_Alignof(x) << 63 >> 63; }));

  ASSERT(0, ({ char x[16]; (unsigned long)&x % 2; }));
  ASSERT(0, ({ char x[17]; (unsigned long)&x % 2; }));
  ASSERT(0, ({ char x[100]; (unsigned long)&x % 2; }));
  ASSERT(0, ({ char x[101]; (unsigned long)&x % 2; }));

  printf("OK\n");
  return 0;
}
