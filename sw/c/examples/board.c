/* board.c - Test of the peripherals every board has
 *
 *   python tools/cc.py board sw/c/examples/board.c --soc sw/socs/tang9k
 *
 * (socs/tang9k.toml; the same on the other boards, with their --soc). With
 * timer and GPIO interrupts:
 *  1. LEDs: the program takes over the 4 LEDs (DIR) and sweeps them at 10 Hz
 *     with the timer; then gives them back to the status display.
 *  2. The button of GPIO bit 4 (S2: always on the Tang Nano 20K; on the 9K,
 *     with the bitstream built with --s2): waits up to 10 s for it (change
 *     interrupt).
 *  3. microSD: initializes it, reads block 0 and, at block 2048 (1 MB from the
 *     start), saves the contents, writes a pattern, reads it back and leaves
 *     the block as it was.
 * The timer output (an LED: LED 5 on the Tang Nano 9K) gives a 5 Hz square
 * wave during the sweep.
 */
#include <stdio.h>
#include <string.h>
#include <updp11.h>
#include <sd.h>

#define BLOCK 2048UL

static volatile unsigned ticks, changes;
static uint8_t orig[512], buf[512];

void tick(void)
{
    ticks++;
    TIM0_CSR &= ~TIM_DONE;
}
INTERRUPT(int_tim, tick)

void button(void)
{
    changes++;
    GPIO0_CSR = GPIO_IE;                /* clears CHG */
}
INTERRUPT(int_gpio, button)

static int sd_test(void)
{
    int t, r, i;

    t = sd_init(&SPI0_CSR, SPI_CS0);
    if (t < 0) {
        printf("SD: init failed (%d)\n", t);
        return 1;
    }
    printf("SD: %s\n", t == SD_SDHC ? "SDHC/SDXC" : "SDSC");
    if ((r = sd_read(0, buf)) != 0) {
        printf("SD: cannot read block 0 (%d)\n", r);
        return 1;
    }
    printf("SD: block 0:");
    for (i = 0; i < 8; i++)
        printf(" %02x", buf[i]);
    printf(" ... signature %02x%02x\n", buf[510], buf[511]);

    if ((r = sd_read(BLOCK, orig)) != 0) {
        printf("SD: cannot read block %lu (%d)\n", BLOCK, r);
        return 1;
    }
    for (i = 0; i < 512; i++)
        buf[i] = (uint8_t)(i * 13 + 5);
    if ((r = sd_write(BLOCK, buf)) != 0) {
        printf("SD: cannot write block %lu (%d)\n", BLOCK, r);
        return 1;
    }
    memset(buf, 0, sizeof buf);
    r = sd_read(BLOCK, buf);
    for (i = 0; r == 0 && i < 512; i++)
        if (buf[i] != (uint8_t)(i * 13 + 5))
            r = -100 - i;
    if (sd_write(BLOCK, orig) != 0)
        printf("SD: could not restore block %lu\n", BLOCK);
    if (r != 0) {
        printf("SD: block read back does not match (%d)\n", r);
        return 1;
    }
    printf("SD: block %lu written, read back and restored\n", BLOCK);
    return 0;
}

int main(void)
{
    unsigned n, errors = 0;

    set_vector(VEC_TIM0, int_tim, 0340);
    set_vector(VEC_GPIO0, int_gpio, 0340);

    /* 1. LEDs with the timer: 10 Hz */
    printf("LEDs: 2 s sweep\n");
    GPIO0_OUT = 1;
    GPIO0_DIR = 017;
    TIM0_CSB = UPDP11_CLK_HZ / 1024 / 10;
    TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024 | TIM_IE;
    spl(0);
    for (n = 0; n < 20; ) {
        cpu_wait();
        if (ticks != n) {
            n = ticks;
            GPIO0_OUT = 1 << (n & 3);
        }
    }
    TIM0_CSR = 0;
    GPIO0_DIR = 0;                      /* the LEDs show the status again */
    printf("LEDs: %u ticks\n", ticks);

    /* 2. The button */
    printf("Press the button (10 s)...\n");
    GPIO0_CSR = 0;
    GPIO0_CSR = GPIO_IE;
    ticks = 0;
    TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024 | TIM_IE;
    while (changes == 0 && ticks < 100)
        cpu_wait();
    TIM0_CSR = 0;
    if (changes != 0)
        printf("Button: pressed (%u changes)\n", changes);
    else {
        printf("Button: not pressed\n");
        errors++;
    }
    GPIO0_CSR = 0;

    /* 3. microSD */
    spl(7);
    errors += sd_test();

    printf(errors ? "%u errors\n" : "ok\n", errors);
    return errors;
}
