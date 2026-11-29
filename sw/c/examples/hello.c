/* hola.c - Primer programa en C para el uPDP-11
 *
 *   python tools/cc.py placa sw/c/examples/hello.c
 */
#include <stdio.h>

int main(void)
{
    printf("Hola desde C en el uPDP-11\n");
    for (int i = 1; i <= 5; i++)
        printf("%d al cuadrado es %d, en octal %o y en hex %x\n", i, i * i, i * i, i * i);
    long grande = 123456789L;
    printf("long: %ld / 1000 = %ld, resto %ld\n", grande, grande / 1000, grande % 1000);
    return 0;
}
