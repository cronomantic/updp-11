/* sd.c - Prueba de la SD por el SPI (sd.h) en un SoC generado con SPI0
 *
 * Pruebas "sd_hc" y "sd_sc" (sim/sd_check.py), contra sim/tb/sdcard_model.v:
 * inicializa, lee un bloque sin escribir (E5), escribe dos bloques con
 * patrones distintos, los lee y compara. Escribe "tipo N" y "bien" o
 * "mal N", y acaba con exit(0) o exit(N).
 */
#include <stdio.h>
#include <string.h>
#include <sd.h>

static uint8_t a[512], b[512];

static int fallo(int n, int r)
{
    printf("mal %d (%d)\n", n, r);
    return n;
}

int main(void)
{
    int i, r;

    r = sd_init(&SPI0_CSR, SPI_CS0);
    if (r < 0)
        return fallo(1, r);
    printf("tipo %d\n", r);

    if ((r = sd_read(3, a)) != 0)
        return fallo(2, r);
    for (i = 0; i < 512; i++)
        if (a[i] != 0xE5)
            return fallo(3, i);

    for (i = 0; i < 512; i++) {
        a[i] = (uint8_t)(i * 7 + 1);
        b[i] = (uint8_t)(255 - i);
    }
    if ((r = sd_write(5, a)) != 0)
        return fallo(4, r);
    if ((r = sd_write(6, b)) != 0)
        return fallo(5, r);
    memset(a, 0, sizeof a);
    if ((r = sd_read(5, a)) != 0)
        return fallo(6, r);
    for (i = 0; i < 512; i++)
        if (a[i] != (uint8_t)(i * 7 + 1))
            return fallo(7, i);
    if ((r = sd_read(6, a)) != 0)
        return fallo(8, r);
    if (memcmp(a, b, 512) != 0)
        return fallo(9, 0);

    printf("bien\n");
    return 0;
}
