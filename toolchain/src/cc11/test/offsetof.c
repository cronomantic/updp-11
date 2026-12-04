#include "test.h"
#include <stddef.h>

typedef struct {
  int a;
  char b;
  int c;
  double d;
} T;

int main() {
  ASSERT(0, offsetof(T, a));
  ASSERT(2, offsetof(T, b));
  ASSERT(4, offsetof(T, c));
  ASSERT(6, offsetof(T, d));

  printf("OK\n");
  return 0;
}
