/* reloj.c - Interrupción del reloj de línea en C (50 tics por segundo)
 *
 *   python tools/cc.py placa sw/c/ejemplos/reloj.c
 *
 * El manejador cuenta tics; main duerme con WAIT entre interrupciones y
 * escribe un punto cada segundo, durante 5 segundos.
 */
#include <stdio.h>
#include <updp11.h>

volatile unsigned tics;

void tic(void)                          /* no static: solo la llama el ensamblador */
{
    tics++;
}

INTERRUPCION(reloj, tic)

int main(void)
{
    set_vector(VEC_CLOCK, reloj, 0340);
    LKS = CSR_IE;
    spl(0);
    for (unsigned s = 1; s <= 5; s++) {
        while (tics < 50 * s)
            cpu_wait();
        printf("%u s\n", s);
    }
    spl(7);
    LKS = 0;
    printf("%u tics\n", tics);
    return 0;
}
