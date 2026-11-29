/* xyloni.c - Prueba de los periféricos del SoC de ejemplo de la Xyloni
 *
 *   python tools/cc.py placa sw/c/examples/xyloni.c --soc sw/socs/xyloni
 *
 * (socs/xyloni.toml). Con interrupciones del temporizador y del GPIO:
 *  1. LEDs: el programa toma los 4 LEDs (DIR) y hace un barrido a 10 Hz con el
 *     temporizador; luego los devuelve al estado.
 *  2. BTN2: espera hasta 10 s a que se pulse (interrupción por cambio).
 *  3. microSD: la inicializa, lee el bloque 0 y, en el bloque 2048 (a 1 MB del
 *     principio), guarda lo que hay, escribe un patrón, lo relee y deja el
 *     bloque como estaba.
 * La salida del temporizador (J3 IO0) da una onda de 5 Hz durante el barrido.
 */
#include <stdio.h>
#include <string.h>
#include <updp11.h>
#include <sd.h>

#define BLOQUE 2048UL

static volatile unsigned tics, cambios;
static uint8_t orig[512], buf[512];

void tic(void)
{
    tics++;
    TIM0_CSR &= ~TIM_DONE;
}
INTERRUPCION(int_tim, tic)

void boton(void)
{
    cambios++;
    GPIO0_CSR = GPIO_IE;                /* borra CHG */
}
INTERRUPCION(int_gpio, boton)

static int prueba_sd(void)
{
    int t, r, i;

    t = sd_init(&SPI0_CSR, SPI_CS0);
    if (t < 0) {
        printf("SD: no se inicializa (%d)\n", t);
        return 1;
    }
    printf("SD: %s\n", t == SD_SDHC ? "SDHC/SDXC" : "SDSC");
    if ((r = sd_read(0, buf)) != 0) {
        printf("SD: no se lee el bloque 0 (%d)\n", r);
        return 1;
    }
    printf("SD: bloque 0:");
    for (i = 0; i < 8; i++)
        printf(" %02x", buf[i]);
    printf(" ... firma %02x%02x\n", buf[510], buf[511]);

    if ((r = sd_read(BLOQUE, orig)) != 0) {
        printf("SD: no se lee el bloque %lu (%d)\n", BLOQUE, r);
        return 1;
    }
    for (i = 0; i < 512; i++)
        buf[i] = (uint8_t)(i * 13 + 5);
    if ((r = sd_write(BLOQUE, buf)) != 0) {
        printf("SD: no se escribe el bloque %lu (%d)\n", BLOQUE, r);
        return 1;
    }
    memset(buf, 0, sizeof buf);
    r = sd_read(BLOQUE, buf);
    for (i = 0; r == 0 && i < 512; i++)
        if (buf[i] != (uint8_t)(i * 13 + 5))
            r = -100 - i;
    if (sd_write(BLOQUE, orig) != 0)
        printf("SD: no se ha podido restaurar el bloque %lu\n", BLOQUE);
    if (r != 0) {
        printf("SD: el bloque releído no coincide (%d)\n", r);
        return 1;
    }
    printf("SD: bloque %lu escrito, releído y restaurado\n", BLOQUE);
    return 0;
}

int main(void)
{
    unsigned n, fallos = 0;

    set_vector(VEC_TIM0, int_tim, 0340);
    set_vector(VEC_GPIO0, int_gpio, 0340);

    /* 1. LEDs con el temporizador: 10 Hz */
    printf("LEDs: barrido de 2 s\n");
    GPIO0_OUT = 1;
    GPIO0_DIR = 017;
    TIM0_CSB = UPDP11_CLK_HZ / 1024 / 10;
    TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024 | TIM_IE;
    spl(0);
    for (n = 0; n < 20; ) {
        cpu_wait();
        if (tics != n) {
            n = tics;
            GPIO0_OUT = 1 << (n & 3);
        }
    }
    TIM0_CSR = 0;
    GPIO0_DIR = 0;                      /* los LEDs vuelven a mostrar el estado */
    printf("LEDs: %u tics\n", tics);

    /* 2. BTN2 */
    printf("Pulsa BTN2 (10 s)...\n");
    GPIO0_CSR = 0;
    GPIO0_CSR = GPIO_IE;
    tics = 0;
    TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024 | TIM_IE;
    while (cambios == 0 && tics < 100)
        cpu_wait();
    TIM0_CSR = 0;
    if (cambios != 0)
        printf("BTN2: pulsado (%u cambios)\n", cambios);
    else {
        printf("BTN2: no se ha pulsado\n");
        fallos++;
    }
    GPIO0_CSR = 0;

    /* 3. microSD */
    spl(7);
    fallos += prueba_sd();

    printf(fallos ? "%u fallos\n" : "bien\n", fallos);
    return fallos;
}
