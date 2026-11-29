/* hello.c - First C program for the uPDP-11
 *
 *   python tools/cc.py board sw/c/examples/hello.c
 */
#include <stdio.h>

int main(void)
{
    printf("Hello from C on the uPDP-11\n");
    for (int i = 1; i <= 5; i++)
        printf("%d squared is %d, %o in octal and %x in hex\n", i, i * i, i * i, i * i);
    long big = 123456789L;
    printf("long: %ld / 1000 = %ld, remainder %ld\n", big, big / 1000, big % 1000);
    return 0;
}
