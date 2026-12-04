/* setjmp.h - cc11's C library (docs/cc11.md section 5): R2-R5, SP and the return */
#ifndef SETJMP_H
#define SETJMP_H

typedef int jmp_buf[6];

int setjmp(jmp_buf b);
void longjmp(jmp_buf b, int v) __attribute__((noreturn));

#endif
