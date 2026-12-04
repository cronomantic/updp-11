#include "test.h"
#include "stddef.h"

int main() {
  ASSERT(3, ({ struct { char a; int b; } __attribute__((packed)) x; sizeof(x); }));
  ASSERT(0, offsetof(struct __attribute__((packed)) { char a; int b; }, a));
  ASSERT(1, offsetof(struct __attribute__((packed)) { char a; int b; }, b));

  ASSERT(3, ({ struct __attribute__((packed)) { char a; int b; } x; sizeof(x); }));
  ASSERT(0, offsetof(struct { char a; int b; } __attribute__((packed)), a));
  ASSERT(1, offsetof(struct { char a; int b; } __attribute__((packed)), b));

  ASSERT(5, ({ typedef struct { char a; int b[2]; } __attribute__((packed)) T; sizeof(T); }));
  ASSERT(5, ({ typedef struct __attribute__((packed)) { char a; int b[2]; } T; sizeof(T); }));

  ASSERT(1, offsetof(struct __attribute__((packed)) T { char a; int b[2]; }, b));
  ASSERT(1, _Alignof(struct __attribute__((packed)) { char a; int b[2]; }));

  // (cc11: alignments of 2 at most, as in GCC pdp11: aligned(8) became 2)
  ASSERT(2, ({ struct __attribute__((aligned(2))) { int a; } x; _Alignof(x); }));
  ASSERT(2, ({ struct { int a; } __attribute__((aligned(2))) x; _Alignof(x); }));

  ASSERT(2, ({ struct __attribute__((aligned(2), packed)) { char a; int b; } x; _Alignof(x); }));
  ASSERT(2, ({ struct { char a; int b; } __attribute__((aligned(2), packed)) x; _Alignof(x); }));
  ASSERT(1, offsetof(struct __attribute__((aligned(2), packed)) { char a; int b; }, b));
  ASSERT(1, offsetof(struct { char a; int b; } __attribute__((aligned(2), packed)), b));

  ASSERT(2, ({ struct __attribute__((aligned(2))) __attribute__((packed)) { char a; int b; } x; _Alignof(x); }));
  ASSERT(2, ({ struct { char a; int b; } __attribute__((aligned(2))) __attribute__((packed)) x; _Alignof(x); }));
  ASSERT(1, offsetof(struct __attribute__((aligned(2))) __attribute__((packed)) { char a; int b; }, b));
  ASSERT(1, offsetof(struct { char a; int b; } __attribute__((aligned(2))) __attribute__((packed)), b));

  ASSERT(2, ({ struct __attribute__((aligned(2))) { char a; int b; } __attribute__((packed)) x; _Alignof(x); }));
  ASSERT(1, offsetof(struct __attribute__((aligned(2))) { char a; int b; } __attribute__((packed)), b));

  ASSERT(2, ({ struct __attribute__((aligned(1+1))) { char a; int b; } x; _Alignof(x); }));

  printf("OK\n");
  return 0;
}
