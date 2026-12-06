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

/* ---------------------------------------------------------------- fights */

/* Blows (in tenths: one in five misses) to bring hp down by dmg a blow */
static int blows(int hp, int dmg)
{
    if (dmg <= 0)
        return 9999;
    return (hp * 10 + dmg * 8 - 1) / (dmg * 8);
}

/* Would he win a fight with m from here? (his blows to kill it, against its
   blows to kill him: a level's worth of margin) */
static int winning(const struct monster *m)
{
    int mine = hero.atk + 1 - monster_def(m), its = monster_atk(m) - hero.def;
    if (mine < 1)
        mine = 1;
    return blows(m->hp, mine) < blows(hero.hp, its);
}

static int near_x, near_y;              /* the threat to flee */

static int dist_far(int x, int y)
{
    int dx = x - near_x, dy = y - near_y;
    return (dx < 0 ? -dx : dx) + (dy < 0 ? -dy : dy);
}

/* Away from the threat: to the stairs if their way does not go by it, else
   the step that takes him furthest; STILL if none */
static int flee(const struct monster *m)
{
    near_x = m->x;
    near_y = m->y;
    int s = towards(stairs);
    if (s != STILL) {
        int x = hero.x + dir_x[s], y = hero.y + dir_y[s];
        if (!monster_at(x, y) && dist_far(x, y) >= dist_far(hero.x, hero.y))
            return s;
    }
    int best = STILL, far = dist_far(hero.x, hero.y);
    for (int d = 0; d < 4; d++) {
        int x = hero.x + dir_x[d], y = hero.y + dir_y[d];
        if (walkable(x, y) && !monster_at(x, y) && dist_far(x, y) > far) {
            far = dist_far(x, y);
            best = d;
        }
    }
    return best;
}

/* The nearest monster he sees, awake (and how far) */
static struct monster *threat(int *far)
{
    struct monster *best = 0;
    *far = 1000;
    for (int i = 0; i < MONSTERS; i++) {
        struct monster *m = &monsters[i];
        if (!m->alive || !m->awake || !(sight[m->y][m->x] & LIT))
            continue;
        int d = (m->x > hero.x ? m->x - hero.x : hero.x - m->x) +
                (m->y > hero.y ? m->y - hero.y : hero.y - m->y);
        if (d < *far) {
            *far = d;
            best = m;
        }
    }
    return best;
}

/* ---------------------------------------------------------------- the choice */

#define REST 7                  /* he rests to 7/10 of his health */
#define FLIGHT 10               /* turns fleeing a monster, on a floor; then he fights it */
#define LINGER 600              /* turns on a floor; then to the stairs */

static unsigned char fled[MONSTERS];    /* the turns he has fled each, on this floor */
static int floor_seen;                  /* (the floor they count for) */
static unsigned on_floor;               /* the turns he has been on it */

int pilot(void)
{
    int far;
    if (floor_seen != hero.depth) {
        floor_seen = hero.depth;
        on_floor = 0;
        for (int i = 0; i < MONSTERS; i++)
            fled[i] = 0;
    }
    on_floor++;
    struct monster *t = threat(&far);
    for (int d = 0; d < 4; d++) {               /* a monster beside him */
        struct monster *m = monster_at(hero.x + dir_x[d], hero.y + dir_y[d]);
        if (!m)
            continue;
        unsigned char *n = &fled[m - monsters];
        if (winning(m) || *n >= FLIGHT)         /* (fled enough: he fights it out) */
            return hero.potions && hero.hp * 3 < hero.max_hp ? DRINK : d;
        if (hero.potions && hero.hp * 2 < hero.max_hp)
            return DRINK;
        int f = flee(m);
        (*n)++;
        return f == STILL ? d : f;              /* (cornered: he fights) */
    }
    if (t && far <= 4 && !winning(t) && fled[t - monsters] < FLIGHT) {
        if (hero.potions && hero.hp * 2 < hero.max_hp)      /* one coming he cannot beat */
            return DRINK;
        int f = flee(t);
        if (f != STILL) {
            fled[t - monsters]++;
            return f;
        }
    }
    if (hero.hp * 3 < hero.max_hp && hero.potions)
        return DRINK;
    if (!t && hero.hp * 10 < hero.max_hp * REST)
        return STILL;                           /* nothing about: he rests */
    if (on_floor > LINGER) {                    /* long enough here: down */
        int m = towards(stairs);
        if (m != STILL)
            return m;
    }
    int m = towards(thing);
    if (m == STILL)
        m = towards(frontier);
    if (m == STILL)
        m = towards(stairs);
    return m;
}
