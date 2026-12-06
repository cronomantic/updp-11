/* pilot.c - Deepkeep: the autopilot. For now: a blow at a monster beside
   him; a potion when he is under a third of his health; to the nearest thing
   he sees; else exploring (knowing only what he has seen, the shortest way
   over seen cells to the nearest one with something unknown beside it);
   nothing left, the stairs. */
#include "game.h"

#define N (MAP_W * MAP_H)

static short queue[N];
static unsigned char first[N];          /* the first step there, + 1 (0: not reached) */

static int known_way(int p)             /* seen, and can be walked (a monster in the
                                           way is fought: walking into it is a blow) */
{
    int x = p % MAP_W, y = p / MAP_W;
    return (sight[y][x] & SEEN) && walkable(x, y);
}

static int frontier(int p)              /* something unknown beside it */
{
    int x = p % MAP_W, y = p / MAP_W;
    for (int d = 0; d < 4; d++) {
        int nx = x + dir_x[d], ny = y + dir_y[d];
        if (nx >= 0 && ny >= 0 && nx < MAP_W && ny < MAP_H && !(sight[ny][nx] & SEEN))
            return 1;
    }
    return 0;
}

static int stairs(int p)
{
    return map[p / MAP_W][p % MAP_W] == T_STAIRS;
}

static int thing(int p)                 /* a thing he sees */
{
    int x = p % MAP_W, y = p / MAP_W;
    return (sight[y][x] & LIT) && item_at(x, y);
}

/* The first step towards the nearest cell that want() takes, or STILL */
static int towards(int (*want)(int))
{
    static const short step[4] = { -MAP_W, 1, MAP_W, -1 };
    int at = hero.y * MAP_W + hero.x, head = 0, tail = 0;
    for (int i = 0; i < N; i++)
        first[i] = 0;
    first[at] = STILL + 1;
    queue[tail++] = (short)at;
    while (head < tail) {
        int p = queue[head++];
        for (int d = 0; d < 4; d++) {
            int q = p + step[d];
            if (q < 0 || q >= N || first[q] || !known_way(q))
                continue;
            if ((d == 1 || d == 3) && q / MAP_W != p / MAP_W)
                continue;                       /* (not round a row's end) */
            first[q] = (unsigned char)(p == at ? d + 1 : first[p]);
            if (want(q))
                return first[q] - 1;
            queue[tail++] = (short)q;
        }
    }
    return STILL;
}

int pilot(void)
{
    if (hero.hp * 3 < hero.max_hp && hero.potions)
        return DRINK;
    for (int d = 0; d < 4; d++)                 /* a monster beside him */
        if (monster_at(hero.x + dir_x[d], hero.y + dir_y[d]))
            return d;
    int m = towards(thing);
    if (m == STILL)
        m = towards(frontier);
    if (m == STILL)
        m = towards(stairs);
    return m;
}
