#include "test.h"

typedef int MyInt, MyInt2[4];
typedef int;

int main() {
  ASSERT(1, ({ typedef int t; t x=1; x; }));
  ASSERT(1, ({ typedef struct {int a;} t; t x; x.a=1; x.a; }));
  ASSERT(1, ({ typedef int t; int r; { t t=1; r=t; } r; }));  // (cc11: t as a variable in an inner block, as GCC takes it)
  ASSERT(2, ({ typedef struct {int a;} t; { typedef int t; } t x; x.a=2; x.a; }));
  ASSERT(2, ({ typedef t; t x; sizeof(x); }));
  ASSERT(3, ({ MyInt x=3; x; }));
  ASSERT(8, ({ MyInt2 x; sizeof(x); }));

  printf("OK\n");
  return 0;
}
