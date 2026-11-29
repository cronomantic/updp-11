/* mapeo.c - Los 248 KB de la SRAM con los registros de mapeo (Xyloni)
 *
 *   python tools/cc.py placa sw/c/examples/mapping.c --soc sw/socs/xyloni
 *
 * Mapea la identidad (página 7 a la de E/S), habilita el mapeo y recorre por la
 * página 5 (120000) los marcos 7 a 30: los 192 KB por encima de los 56 KB que se
 * ven sin mapeo. Primero escribe en cada palabra un valor que depende del marco y
 * de la dirección, y después lo comprueba todo; luego, con el complemento. Al
 * acabar deja el mapeo apagado.
 */
#include <stdio.h>
#include <updp11.h>

#define VENTANA ((volatile uint16_t *)0120000)
#define PALABRAS 4096                   /* 8 KB */

static volatile uint16_t *const kisar = &KISAR0;

static uint16_t valor(unsigned marco, unsigned i, uint16_t x)
{
    return (uint16_t)((marco << 11) ^ (i * 0x9E37u) ^ x);
}

static unsigned pasada(uint16_t x)
{
    unsigned marco, i, fallos = 0;

    for (marco = 7; marco <= 30; marco++) {
        kisar[5] = marco << 7;
        for (i = 0; i < PALABRAS; i++)
            VENTANA[i] = valor(marco, i, x);
    }
    for (marco = 7; marco <= 30; marco++) {
        kisar[5] = marco << 7;
        for (i = 0; i < PALABRAS; i++)
            if (VENTANA[i] != valor(marco, i, x)) {
                if (fallos < 5)
                    printf("  marco %u, palabra %u: %06o, esperado %06o\n",
                           marco, i, VENTANA[i], valor(marco, i, x));
                fallos++;
            }
        putchar('.');
    }
    putchar('\n');
    return fallos;
}

int main(void)
{
    unsigned n, fallos;

    for (n = 0; n < 7; n++)
        kisar[n] = n << 7;              /* identidad */
    kisar[7] = MAP_IO;
    SR0 = MAP_EN;

    printf("Marcos 7-30 (192 KB) por la página 5\n");
    fallos = pasada(0);
    fallos += pasada(0xFFFF);

    kisar[5] = 5 << 7;
    SR0 = 0;
    printf(fallos ? "%u fallos\n" : "bien: 248 KB de RAM\n", fallos);
    return fallos != 0;
}
