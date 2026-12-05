/* pilot.c - Gemfall: the autopilot. For now the shortest way (a breadth-
   first search) to the nearest gem, or to the exit once it is open. */
#include "game.h"

#define N (CAVE_W * CAVE_H)

static short queue[N];
static unsigned char first[N];          /* the first step there, +1 (0: not reached) */

static int passable(unsigned c)
{
    int k = KIND(c);
    return k == K_EMPTY || k == K_DIRT || k == K_GEM || (k == K_EXIT && exit_open);
}

static int wanted(unsigned c)
{
    int k = KIND(c);
    return exit_open ? k == K_EXIT : k == K_GEM;
}

int pilot(void)
{
    static const short step[4] = { -CAVE_W, 1, CAVE_W, -1 };
    const unsigned char *cells = &cave[0][0];
    int head = 0, tail = 0;
    int at = miner.y * CAVE_W + miner.x;

    for (int i = 0; i < N; i++)
        first[i] = 0;
    first[at] = STILL + 1;
    queue[tail++] = (short)at;
    while (head < tail) {
        int p = queue[head++];
        for (int d = 0; d < 4; d++) {
            int q = p + step[d];
            if (first[q] || !passable(cells[q]))
                continue;
            first[q] = (unsigned char)(p == at ? d + 1 : first[p]);
            if (wanted(cells[q]))
                return first[q] - 1;
            queue[tail++] = (short)q;
        }
    }
    return (int)(tg_rnd() % 5);         /* nowhere to go: anywhere */
}
