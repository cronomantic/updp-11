/* hero.c - Deepkeep: the hero, his levels, his moves and the stairs */
#include "game.h"

#ifndef START
#define START 1                 /* the floor a game begins on */
#endif

struct hero hero;
unsigned game_no;
int deepest;
unsigned depths;
const signed char dir_x[5] = { 0, 1, 0, -1, 0 };
const signed char dir_y[5] = { -1, 0, 1, 0, 0 };

void hero_start(void)
{
    hero.max_hp = hero.hp = 16;
    hero.atk = 2;
    hero.def = 1;
    hero.level = 1;
    hero.xp = 0;
    hero.gold = 0;
    hero.depth = START;
    hero.alive = 1;
    hero.step = 0;
    hero.potions = 0;
}

int xp_next(void)
{
    return 10 * hero.level * hero.level;            /* 10, 40, 90, 160... */
}

void level_up(void)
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

void floor_enter(void)
{
    floor_make(hero.depth, game_no);
    hero.x = start_x;
    hero.y = start_y;
    monsters_place();
    fog_update(hero.x, hero.y);
}

#define HEAL 8                  /* a potion: that, and 2 a floor */

void hero_move(int dir)
{
    if (dir == DRINK) {
        if (hero.potions) {
            hero.potions--;
            hero.hp += HEAL + 2 * hero.depth;
            if (hero.hp > hero.max_hp)
                hero.hp = hero.max_hp;
            msg("YOU DRINK A POTION");
            events |= EV_DRINK;
        }
        return;
    }
    if (dir == STILL)
        return;
    int x = hero.x + dir_x[dir], y = hero.y + dir_y[dir];
    struct monster *m = monster_at(x, y);
    if (m) {                                    /* into a monster: a blow */
        hero_attacks(m);
        return;
    }
    if (!walkable(x, y))
        return;
    hero.x = x;
    hero.y = y;
    hero.step ^= 1;
    struct item *it = item_at(x, y);
    if (it)
        hero_picks(it);
    if (map[y][x] == T_STAIRS) {
        hero.depth++;
        events |= EV_DOWN;
        if (hero.depth > deepest)
            deepest = hero.depth;
        floor_enter();
        msg_num("YOU GO DOWN TO FLOOR ", hero.depth, "");
        return;
    }
    fog_update(x, y);
}
