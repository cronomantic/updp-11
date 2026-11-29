/* arith.c - Arithmetic routines that GCC calls and the PDP-11 libgcc lacks
 *
 * Without EIS (-m10, the 11/10 instruction set), GCC calls routines to
 * multiply, do 16-bit signed division and XOR that the pdp11-aout target's
 * libgcc does not include. Here, signed division, built on libgcc's unsigned
 * one (__udivhi3, __umodhi3). Multiplication and XOR are in mul.s and xor.s:
 * written in C, GCC recognizes the loop or the expression and calls the same
 * routine again. With EIS they are not used.
 */

/* 16-bit signed division and remainder, truncating towards zero (as in C) */
int __divhi3(int a, int b)
{
    int neg = (a < 0) != (b < 0);
    unsigned q = (unsigned)(a < 0 ? -a : a) / (unsigned)(b < 0 ? -b : b);
    return neg ? -(int)q : (int)q;
}

int __modhi3(int a, int b)
{
    unsigned r = (unsigned)(a < 0 ? -a : a) % (unsigned)(b < 0 ? -b : b);
    return a < 0 ? -(int)r : (int)r;
}
