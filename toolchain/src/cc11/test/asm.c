#include "test.h"

// (cc11: the PDP-11's: the result in R0, then cc11's epilogue)
char *asm_fn1(void) {
  asm("mov #50.,r0\n\t"
      "mov r5,sp\n\t"
      "mov (sp)+,r5\n\t"
      "rts pc");
}

char *asm_fn2(void) {
  asm inline volatile("mov #55.,r0\n\t"
                      "mov r5,sp\n\t"
                      "mov (sp)+,r5\n\t"
                      "rts pc");
}

int main() {
  ASSERT(50, asm_fn1());
  ASSERT(55, asm_fn2());

  printf("OK\n");
  return 0;
}
