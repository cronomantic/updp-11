/* sound.c - The Xyloni sound peripheral: one voice with volume
 *
 *   python tools/cc.py board sw/c/examples/sound.c --soc sw/socs/xyloni
 *
 * The sound comes out on J3 pin 3 (IO0) as PWM: a resistor and a capacitor
 * (e.g. 1 kOhm and 10 nF to GND) remove the PWM and leave the waveform, for an
 * amplifier or a small speaker (with a transistor). The note of f Hz is
 * FRQ = clock / (16 x f) - 1; the volume, from 0 to 15. Durations are counted
 * with the line clock (50 ticks per second).
 *
 * Plays a scale, "Frère Jacques" (traditional) and a note that swells and
 * fades.
 */
#include <stdio.h>
#include <updp11.h>

/* C4 ... B4 and C5, in Hz */
enum { C4 = 262, D4 = 294, E4 = 330, F4 = 349, G4 = 392, A4 = 440, B4 = 494, C5 = 523 };

static void delay(unsigned ticks)               /* 50 ticks per second */
{
    while (ticks--) {
        LKS = 0;                                /* clears MONITOR */
        while (!(LKS & 0200))
            ;
    }
}

static void tone(unsigned hz)
{
    SOUND_FRQ = (uint16_t)(UPDP11_CLK_HZ / 16 / hz - 1);
}

static void note(unsigned hz, unsigned ticks)
{
    tone(hz);
    SOUND_VOL = 12;
    delay(ticks);
    SOUND_VOL = 0;                             /* silence between notes */
    delay(1);
}

static const unsigned song[][2] = {
    {C4, 12}, {D4, 12}, {E4, 12}, {C4, 12},  {C4, 12}, {D4, 12}, {E4, 12}, {C4, 12},
    {E4, 12}, {F4, 12}, {G4, 24},            {E4, 12}, {F4, 12}, {G4, 24},
    {G4, 6}, {A4, 6}, {G4, 6}, {F4, 6}, {E4, 12}, {C4, 12},
    {G4, 6}, {A4, 6}, {G4, 6}, {F4, 6}, {E4, 12}, {C4, 12},
    {C4, 12}, {G4 / 2, 12}, {C4, 24},        {C4, 12}, {G4 / 2, 12}, {C4, 24},
};

int main(void)
{
    static const unsigned scale[] = {C4, D4, E4, F4, G4, A4, B4, C5};
    unsigned i, v;

    printf("Scale\n");
    for (i = 0; i < 8; i++)
        note(scale[i], 10);
    delay(25);
    printf("Frère Jacques\n");
    for (i = 0; i < sizeof song / sizeof song[0]; i++)
        note(song[i][0], song[i][1]);
    delay(25);
    printf("Volume: swell and fade\n");
    tone(A4);
    for (v = 0; v <= 15; v++) {
        SOUND_VOL = v;
        delay(4);
    }
    for (v = 15; v-- > 0; ) {
        SOUND_VOL = v;
        delay(4);
    }
    printf("FRQ = %u, VOL = %u\n", SOUND_FRQ, SOUND_VOL);
    printf("end\n");
    return 0;
}
