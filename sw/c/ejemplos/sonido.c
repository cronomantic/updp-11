/* sonido.c - El periférico de sonido de la Xyloni: una voz con volumen
 *
 *   python tools/cc.py placa sw/c/ejemplos/sonido.c --soc sw/socs/xyloni
 *
 * El sonido sale por J3 pin 3 (IO0) como PWM: con una resistencia y un
 * condensador (p. ej. 1 kOhm y 10 nF a GND) se quita el PWM y queda la onda,
 * para un amplificador o un altavoz pequeño (con un transistor). La nota de f Hz
 * es FRQ = reloj / (16 x f) - 1; el volumen, de 0 a 15. Las duraciones se
 * cuentan con el reloj de línea (50 tics por segundo).
 *
 * Toca una escala, «Frère Jacques» (tradicional) y una nota que crece y se
 * apaga.
 */
#include <stdio.h>
#include <updp11.h>

/* Do4 ... Si4 y Do5, en Hz */
enum { DO = 262, RE = 294, MI = 330, FA = 349, SOL = 392, LA = 440, SI = 494, DO5 = 523 };

static void espera(unsigned tics)               /* 50 tics por segundo */
{
    while (tics--) {
        LKS = 0;                                /* borra MONITOR */
        while (!(LKS & 0200))
            ;
    }
}

static void tono(unsigned hz)
{
    SONIDO_FRQ = (uint16_t)(UPDP11_CLK_HZ / 16 / hz - 1);
}

static void nota(unsigned hz, unsigned tics)
{
    tono(hz);
    SONIDO_VOL = 12;
    espera(tics);
    SONIDO_VOL = 0;                             /* silencio entre notas */
    espera(1);
}

static const unsigned cancion[][2] = {
    {DO, 12}, {RE, 12}, {MI, 12}, {DO, 12},  {DO, 12}, {RE, 12}, {MI, 12}, {DO, 12},
    {MI, 12}, {FA, 12}, {SOL, 24},           {MI, 12}, {FA, 12}, {SOL, 24},
    {SOL, 6}, {LA, 6}, {SOL, 6}, {FA, 6}, {MI, 12}, {DO, 12},
    {SOL, 6}, {LA, 6}, {SOL, 6}, {FA, 6}, {MI, 12}, {DO, 12},
    {DO, 12}, {SOL / 2, 12}, {DO, 24},       {DO, 12}, {SOL / 2, 12}, {DO, 24},
};

int main(void)
{
    static const unsigned escala[] = {DO, RE, MI, FA, SOL, LA, SI, DO5};
    unsigned i, v;

    printf("Escala\n");
    for (i = 0; i < 8; i++)
        nota(escala[i], 10);
    espera(25);
    printf("Frère Jacques\n");
    for (i = 0; i < sizeof cancion / sizeof cancion[0]; i++)
        nota(cancion[i][0], cancion[i][1]);
    espera(25);
    printf("Volumen: crece y se apaga\n");
    tono(LA);
    for (v = 0; v <= 15; v++) {
        SONIDO_VOL = v;
        espera(4);
    }
    for (v = 15; v-- > 0; ) {
        SONIDO_VOL = v;
        espera(4);
    }
    printf("FRQ = %u, VOL = %u\n", SONIDO_FRQ, SONIDO_VOL);
    printf("fin\n");
    return 0;
}
