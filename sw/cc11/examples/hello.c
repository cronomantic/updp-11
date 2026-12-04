/* hello.c - A first C program for the micro (cc11, docs/cc11.md)
 *
 *   toolchain/build/cc11 -o hello.px sw/cc11/examples/hello.c
 *
 * then on the card (python tools/sdcard.py IMG put hello.px HELLO) and, in the
 * BASIC, RUN "SD:HELLO"; or in the emulator, --exec hello.px.
 */
#include <stdio.h>

int main(void)
{
    printf("Hello from C on the uPDP-11\n");
    for (int i = 1; i <= 5; i++)
        printf("%d squared: %d (%o octal, %x hex)\n", i, i * i, i * i, i * i);
    long big = 123456789L;
    printf("%ld / 1000 = %ld, rest %ld\n", big, big / 1000, big % 1000);
    double x = 1.0;
    for (int i = 0; i < 10; i++)
        x = x / 2 + 1 / x;              /* towards the square root of 2 */
    printf("sqrt(2) is about %ld/1000000\n", (long)(x * 1000000));      /* (no %f) */
    printf("Press Enter\n");
    getchar();
    return 0;
}
