/* graphics.c - The GPU from C (cc11, docs/cc11.md): libsys's g_ entries,
 * on a board with a GPU (the Tang Nano 20K):
 *
 *   toolchain/build/cc11 --board tang20k --needs gpu -o graphics.px graphics.c
 */
#include <libsys.h>
#include <stdio.h>

int main(void)
{
    g_init();
    g_screen(1, -1);                    /* graphics with the text over them */
    g_cls(0);
    for (int i = 0; i < 16; i++)
        g_line(0, i * 12, 319, 239 - i * 12, i);
    for (int r = 10; r < 120; r += 10)
        g_circle(160, 120, r, r / 10 + 1);
    g_box(20, 20, 40, 30, 4);
    printf("Lines, circles and a box. Press Enter\n");
    g_fence();
    getchar();
    g_screen(0, -1);
    return 0;
}
