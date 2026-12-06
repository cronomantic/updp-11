/* hero.c - Deepkeep: the hero, his moves and the stairs */
#include "game.h"

struct hero hero;
unsigned game_no;
const signed char dir_x[5] = { 0, 1, 0, -1, 0 };
const signed char dir_y[5] = { -1, 0, 1, 0, 0 };

void hero_start(void)
{
    hero.max_hp = hero.hp = 12;
    hero.atk = 2;
    hero.def = 1;
    hero.level = 1;
    hero.xp = 0;
    hero.gold = 0;
    hero.depth = 1;
    hero.alive = 1;
    hero.step = 0;
}

void floor_enter(void)
{
    floor_make(hero.depth, game_no);
    hero.x = start_x;
    hero.y = start_y;
    fog_update(hero.x, hero.y);
}

void hero_move(int dir)
{
    if (dir == STILL)
        return;
    int x = hero.x + dir_x[dir], y = hero.y + dir_y[dir];
    if (!walkable(x, y))
        return;
    hero.x = x;
    hero.y = y;
    hero.step ^= 1;
    if (map[y][x] == T_STAIRS) {
        hero.depth++;
        floor_enter();
        msg_num("YOU GO DOWN TO FLOOR ", hero.depth, "");
        return;
    }
    fog_update(x, y);
}
