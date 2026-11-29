/* sd.c - Test of the SD card over SPI (sd.h) on a generated SoC with SPI0
 *
 * Tests "sd_hc" and "sd_sc" (sim/sd_check.py), against sim/tb/sdcard_model.v:
 * initialises, reads a block that was never written (E5), writes two blocks
 * with different patterns, reads them back and compares. Prints "type N" and
 * "ok" or "bad N", and ends with exit(0) or exit(N).
 */
#include <stdio.h>
#include <string.h>
#include <sd.h>

static uint8_t a[512], b[512];

static int fail(int n, int r)
{
    printf("bad %d (%d)\n", n, r);
    return n;
}

int main(void)
{
    int i, r;

    r = sd_init(&SPI0_CSR, SPI_CS0);
    if (r < 0)
        return fail(1, r);
    printf("type %d\n", r);

    if ((r = sd_read(3, a)) != 0)
        return fail(2, r);
    for (i = 0; i < 512; i++)
        if (a[i] != 0xE5)
            return fail(3, i);

    for (i = 0; i < 512; i++) {
        a[i] = (uint8_t)(i * 7 + 1);
        b[i] = (uint8_t)(255 - i);
    }
    if ((r = sd_write(5, a)) != 0)
        return fail(4, r);
    if ((r = sd_write(6, b)) != 0)
        return fail(5, r);
    memset(a, 0, sizeof a);
    if ((r = sd_read(5, a)) != 0)
        return fail(6, r);
    for (i = 0; i < 512; i++)
        if (a[i] != (uint8_t)(i * 7 + 1))
            return fail(7, i);
    if ((r = sd_read(6, a)) != 0)
        return fail(8, r);
    if (memcmp(a, b, 512) != 0)
        return fail(9, 0);

    printf("ok\n");
    return 0;
}
