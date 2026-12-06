/* monsters.c - Deepkeep: what lives on a floor and what lies about it; the
   fights; experience and levels */
#include "game.h"

const struct kind kinds[KINDS] = {
    /* name        char         ink  hp atk def xp depth */
    { "RAT",      CH_RAT,      7,   3,  1,  0,  1, 1 },
    { "BAT",      CH_BAT,      13,  4,  2,  0,  2, 1 },
    { "GOBLIN",   CH_GOBLIN,   10,  7,  3,  1,  4, 2 },
    { "SKELETON", CH_SKELETON, 15, 12,  4,  2,  7, 4 },
    { "SLIME",    CH_SLIME,    2,  16,  6,  1,  9, 5 },
    { "OGRE",     CH_OGRE,     12, 26,  8,  3, 15, 7 },
};

struct monster monsters[MONSTERS];
unsigned events;
struct item items[ITEMS];

static int rnd_in(int lo, int hi)
{
    return lo + (int)(tg_rnd() % (unsigned)(hi - lo + 1));
}

struct monster *monster_at(int x, int y)
{
    for (int i = 0; i < MONSTERS; i++)
        if (monsters[i].alive && monsters[i].x == x && monsters[i].y == y)
            return &monsters[i];
    return 0;
}

struct item *item_at(int x, int y)
{
    for (int i = 0; i < ITEMS; i++)
        if (items[i].alive && items[i].x == x && items[i].y == y)
            return &items[i];
    return 0;
}

/* A free floor cell in a room other than the first */
static void spot(int *x, int *y)
{
    for (;;) {
        const struct room *r = &rooms[rnd_in(1, nrooms - 1)];
        *x = rnd_in(r->x0 + 1, r->x1 - 1);
        *y = rnd_in(r->y0 + 1, r->y1 - 1);
        if (map[*y][*x] == T_FLOOR && !monster_at(*x, *y) && !item_at(*x, *y))
            return;
    }
}

void monsters_place(void)
{
    int d = hero.depth;
    int n = 3 + d < MONSTERS ? 3 + d : MONSTERS;
    for (int i = 0; i < MONSTERS; i++)
        monsters[i].alive = 0;
    for (int i = 0; i < ITEMS; i++)
        items[i].alive = 0;
    for (int i = 0; i < n; i++) {
        int k;
        do                                          /* the deeper, the worse */
            k = rnd_in(0, KINDS - 1);
        while (kinds[k].depth > d || (kinds[k].depth + 4 < d && tg_rnd() % 3u));
        struct monster *m = &monsters[i];
        spot(&m->x, &m->y);
        m->kind = k;
        m->hp = kinds[k].hp + kinds[k].hp * (d - 1) / 6;   /* (they grow with the depth) */
        m->awake = 0;
        m->alive = 1;
    }
    for (int i = 0, n = rnd_in(3, 5); i < n; i++) {
        struct item *it = &items[i];
        int r = rnd_in(0, 9);
        it->kind = r < 4 ? I_POTION : r < 7 ? I_GOLD : r == 7 ? I_SWORD : r == 8 ? I_ARMOUR : I_SCROLL;
        spot(&it->x, &it->y);
        it->alive = 1;
    }
}

/* ---------------------------------------------------------------- fights */

int monster_atk(const struct monster *m)
{
    return kinds[m->kind].atk + (hero.depth - 1) / 4;
}

int monster_def(const struct monster *m)
{
    return kinds[m->kind].def + (hero.depth - 1) / 4;
}

int xp_next(void)
{
    return 10 * hero.level * hero.level;            /* 10, 40, 90, 160... */
}

static void level_up(void)
{
    while (hero.xp >= xp_next()) {
        hero.level++;
        hero.max_hp += 3;
        hero.hp += 3;
        hero.atk++;
        if (hero.level % 3 == 0)
            hero.def++;
        msg_num("YOU REACH LEVEL ", hero.level, "");
        events |= EV_LEVEL;
    }
}

static void say(const char *a, const char *name, const char *b)
{
    char s[36];
    int i = 0;
    while (*a)
        s[i++] = *a++;
    while (*name)
        s[i++] = *name++;
    while (*b && i < 35)
        s[i++] = *b++;
    s[i] = 0;
    msg(s);
}

void hero_attacks(struct monster *m)
{
    const struct kind *k = &kinds[m->kind];
    m->awake = 1;
    if (tg_rnd() % 5u == 0) {
        say("YOU MISS THE ", k->name, "");
        events |= EV_MISS;
        return;
    }
    int dmg = hero.atk + rnd_in(0, 2) - monster_def(m);
    m->hp -= dmg < 1 ? 1 : dmg;
    if (m->hp <= 0) {
        m->alive = 0;
        hero.xp += k->xp;
        say("YOU KILL THE ", k->name, "");
        events |= EV_KILL;
        level_up();
    } else {
        say("YOU HIT THE ", k->name, "");
        events |= EV_HIT;
    }
}

static void attacks_hero(struct monster *m)
{
    const struct kind *k = &kinds[m->kind];
    int dmg = tg_rnd() % 5u == 0 ? 0 : monster_atk(m) + rnd_in(0, 1) - hero.def;
    if (dmg <= 0) {
        say("THE ", k->name, " MISSES");
        events |= EV_MISS;
        return;
    }
    hero.hp -= dmg;
    say("THE ", k->name, " HITS YOU");
    events |= EV_HURT;
    if (hero.hp <= 0) {
        hero.hp = 0;
        hero.alive = 0;
        hero.killer = m->kind;
        events |= EV_DEATH;
    }
}

void hero_picks(struct item *it)
{
    it->alive = 0;
    events |= EV_PICK;
    switch (it->kind) {
    case I_POTION:
        hero.potions++;
        msg("YOU FIND A POTION");
        break;
    case I_GOLD: {
        int g = rnd_in(5, 15) * hero.depth;
        hero.gold += (unsigned)g;
        msg_num("YOU FIND ", g, " GOLD");
        break;
    }
    case I_SWORD:
        hero.atk++;
        msg("A BETTER SWORD: ATTACK UP");
        break;
    case I_ARMOUR:
        hero.def++;
        msg("BETTER ARMOUR: DEFENCE UP");
        break;
    case I_SCROLL:
        for (int y = 0; y < MAP_H; y++)
            for (int x = 0; x < MAP_W; x++)
                if (map[y][x] != T_ROCK)
                    sight[y][x] |= SEEN;
        msg("A SCROLL: THE FLOOR'S MAP");
        break;
    }
}

/* ---------------------------------------------------------------- their turn */

static int free_cell(int x, int y)
{
    return walkable(x, y) && !monster_at(x, y) && !(x == hero.x && y == hero.y);
}

void monsters_turn(void)
{
    static unsigned turn;
    turn++;
    for (int i = 0; i < MONSTERS && hero.alive; i++) {
        struct monster *m = &monsters[i];
        if (!m->alive)
            continue;
        if (sight[m->y][m->x] & LIT)
            m->awake = 1;
        if (!m->awake || (m->kind == M_SLIME && (turn & 1)))
            continue;
        int dx = hero.x - m->x, dy = hero.y - m->y;
        if ((dx == 0 && (dy == 1 || dy == -1)) || (dy == 0 && (dx == 1 || dx == -1))) {
            attacks_hero(m);
            continue;
        }
        int d;
        if (m->kind == M_BAT && (tg_rnd() & 1))
            d = (int)(tg_rnd() % 4u);                   /* its zigzag */
        else {                                          /* the way that shortens it most */
            int adx = dx < 0 ? -dx : dx, ady = dy < 0 ? -dy : dy;
            int first = adx >= ady ? (dx > 0 ? RIGHT : LEFT) : (dy > 0 ? DOWN : UP);
            int second = adx >= ady ? (dy > 0 ? DOWN : UP) : (dx > 0 ? RIGHT : LEFT);
            d = free_cell(m->x + dir_x[first], m->y + dir_y[first]) ? first : second;
            if ((d == second && (adx == 0 || ady == 0)))
                d = first;
        }
        int nx = m->x + dir_x[d], ny = m->y + dir_y[d];
        if (free_cell(nx, ny)) {
            m->x = nx;
            m->y = ny;
        }
    }
}
