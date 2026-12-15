/* asm_native.c - the native assembler (sw/utils/asm) on the PC, for comparing it
 * with as11 (sim/asm_native_check.py)
 *
 *   asm_native FILE...     for each source: "OK passes entry low length size" and the
 *                          code in hexadecimal, or "ERR n" and "file|line|message|word"
 *                          for each error kept (file: empty, or one included)
 *
 * The regions of the extra memory are seen a frame at a time, as through page 5:
 * what is not mapped is garbage.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "disk.h"
#include "text.h"
#include "asm.h"

static unsigned char mem[AS_REGIONS][65536], win[8192];
static int frame = -1, region;

void scr_unmap(void)
{
    if (frame >= 0)
        memcpy(mem[region] + frame * 8192, win, 8192);
    memset(win, 0xEE, 8192);
    frame = -1;
}

static unsigned char *at(int r, unsigned off)
{
    if (off > 65535 || r < 0 || r >= AS_REGIONS) {
        printf("region %d, offset %u\n", r, off);
        exit(3);
    }
    if ((int)(off >> 13) != frame || r != region) {
        scr_unmap();
        region = r;
        frame = (int)(off >> 13);
        memcpy(win, mem[r] + frame * 8192, 8192);
    }
    return win + (off & 8191);
}

volatile unsigned char *scr_at(unsigned off)
{
    return at(0, off);
}

void scr_get(int r, unsigned off, void *to, unsigned n)
{
    for (unsigned k = 0; k < n; k++)
        ((unsigned char *)to)[k] = *at(r, off + k);
}

void scr_put(int r, unsigned off, const void *from, unsigned n)
{
    for (unsigned k = 0; k < n; k++)
        *at(r, off + k) = ((const unsigned char *)from)[k];
}

/* (next to the source: the tests run there) */
long as_include(const char *name, int region, unsigned off, unsigned max)
{
    static unsigned char buf[65536];
    FILE *f = fopen(name, "rb");
    unsigned n;
    if (!f)
        return -1;
    n = (unsigned)fread(buf, 1, sizeof buf, f);
    fclose(f);
    if (n > max)
        return -1;
    scr_put(region, off, buf, n);
    return (long)n;
}

int main(int argc, char **argv)
{
    for (int a = 1; a < argc; a++) {
        FILE *f = fopen(argv[a], "rb");
        unsigned n;
        if (!f) {
            printf("%s: cannot read\n", argv[a]);
            return 2;
        }
        scr_unmap();
        memset(mem, 0x55, (size_t)R_LIB * 65536);     /* (the library stays from one to the next) */
        n = (unsigned)fread(mem[0], 1, 65536, f);
        fclose(f);
        printf("FILE %s\n", argv[a]);
        if (n > TEXT_MAX) {
            printf("TOO LONG\n");
            continue;
        }
        tx_loaded(n);
        if (as_run()) {
            printf("OK %u %u %u %lu %lu\n", as_passes, as_entry, as_low, as_len, as_size);
            for (unsigned long k = 0; k < as_len; k++)
                printf("%02x", mem[R_CODE][as_low + k]);
            printf("\n");
        } else {
            printf("ERR %u\n", as_nerrors);
            for (unsigned k = 0; k < as_nerrors && k < AS_ERRORS; k++)
                printf("%s|%u|%s|%s\n", as_errors[k].file ? src_name(as_errors[k].file) : "",
                       (as_errors[k].file ? as_errors[k].file_line : as_errors[k].line) + 1,
                       as_errors[k].msg, as_errors[k].what);
        }
    }
    return 0;
}
