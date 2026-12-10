/* mapping.c - The first 248 KB of RAM through the mapping registers
 *
 *   python tools/cc.py board sw/c/examples/mapping.c --soc sw/socs/tang9k
 *
 * Maps the identity (page 7 to the I/O page), enables mapping and walks frames
 * 7 to 30 through page 5 (120000): the 192 KB above the 56 KB visible without
 * mapping. First it writes into every word a value that depends on the frame
 * and the address, then checks everything; then again with the complement.
 * When done it leaves mapping off. (The boards have more: up to 8 MB, with
 * MAPX above 4 MB; these frames are below it, MAPX5 stays 0.)
 */
#include <stdio.h>
#include <updp11.h>

#define WINDOW ((volatile uint16_t *)0120000)
#define WORDS 4096                      /* 8 KB */

static volatile uint16_t *const kisar = &KISAR0;

static uint16_t value(unsigned frame, unsigned i, uint16_t x)
{
    return (uint16_t)((frame << 11) ^ (i * 0x9E37u) ^ x);
}

static unsigned pass(uint16_t x)
{
    unsigned frame, i, errors = 0;

    for (frame = 7; frame <= 30; frame++) {
        kisar[5] = frame << 7;
        for (i = 0; i < WORDS; i++)
            WINDOW[i] = value(frame, i, x);
    }
    for (frame = 7; frame <= 30; frame++) {
        kisar[5] = frame << 7;
        for (i = 0; i < WORDS; i++)
            if (WINDOW[i] != value(frame, i, x)) {
                if (errors < 5)
                    printf("  frame %u, word %u: %06o, expected %06o\n",
                           frame, i, WINDOW[i], value(frame, i, x));
                errors++;
            }
        putchar('.');
    }
    putchar('\n');
    return errors;
}

int main(void)
{
    unsigned n, errors;

    for (n = 0; n < 7; n++)
        kisar[n] = n << 7;              /* identity */
    kisar[7] = MAP_IO;
    SR0 = MAP_EN;

    printf("Frames 7-30 (192 KB) through page 5\n");
    errors = pass(0);
    errors += pass(0xFFFF);

    kisar[5] = 5 << 7;
    SR0 = 0;
    printf(errors ? "%u errors\n" : "ok: 248 KB of RAM\n", errors);
    return errors != 0;
}
