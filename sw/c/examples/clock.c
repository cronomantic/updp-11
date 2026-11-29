/* clock.c - Line clock interrupt in C (50 ticks per second)
 *
 *   python tools/cc.py board sw/c/examples/clock.c
 *
 * The handler counts ticks; main sleeps with WAIT between interrupts and
 * prints a line every second, for 5 seconds.
 */
#include <stdio.h>
#include <updp11.h>

volatile unsigned ticks;

void tick(void)                         /* not static: only the assembly calls it */
{
    ticks++;
}

INTERRUPT(clock_isr, tick)

int main(void)
{
    set_vector(VEC_CLOCK, clock_isr, 0340);
    LKS = CSR_IE;
    spl(0);
    for (unsigned s = 1; s <= 5; s++) {
        while (ticks < 50 * s)
            cpu_wait();
        printf("%u s\n", s);
    }
    spl(7);
    LKS = 0;
    printf("%u ticks\n", ticks);
    return 0;
}
