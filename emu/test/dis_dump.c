/* dis_dump.c - Test of dis.c: disassembles a memory image (32768 words in
 * hex, one per line) from START to END (octal) and prints, per instruction,
 * "address words text" for sim/emu_check.py to assemble back with asm11.
 * With STRIDE (bytes), one instruction at START, START + STRIDE... */
#include <stdio.h>
#include <stdlib.h>

#include "dis.h"

static uint16_t mem[32768];

static int rd(void *ctx, uint16_t a, uint16_t *v)
{
    (void)ctx;
    *v = mem[a >> 1];
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 4 && argc != 5) {
        fprintf(stderr, "usage: dis_dump image.hex START END [STRIDE]\n");
        return 2;
    }
    FILE *f = fopen(argv[1], "r");
    if (!f)
        return 1;
    for (int i = 0; i < 32768; i++) {
        unsigned w;
        if (fscanf(f, "%x", &w) != 1)
            return 1;
        mem[i] = (uint16_t)w;
    }
    fclose(f);
    unsigned pc = (unsigned)strtoul(argv[2], NULL, 8), end = (unsigned)strtoul(argv[3], NULL, 8);
    unsigned stride = argc == 5 ? (unsigned)strtoul(argv[4], NULL, 8) : 0;
    while (pc < end) {
        char text[80];
        uint16_t w[3];
        int n = dis((uint16_t)pc, rd, NULL, NULL, text, sizeof text, w);
        printf("%06o %d %s\n", pc, n, text);
        pc += stride ? stride : 2u * (unsigned)n;
    }
    return 0;
}
