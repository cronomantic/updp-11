/* player.c - Stardrift: the ship and its shots */
#include "game.h"

player_t player;
shot_t shots[SHOTS];

/* The part of the ship that counts for a hit, from its top left corner */
#define HIT_X0 2
#define HIT_Y0 3
#define HIT_X1 21
#define HIT_Y1 8

void player_init(void)
{
    player.x = 40;
    player.y = SCR_H / 2 - SPR_SHIP_H / 2;
    player.cool = player.flash = 0;
    player.hits = 0;
    for (int i = 0; i < SHOTS; i++)
        shots[i].on = 0;
}

static void fire(void)
{
    for (int i = 0; i < SHOTS; i++)
        if (!shots[i].on) {
            shots[i].on = 1;
            shots[i].x = player.x + SPR_SHIP_W - 4;
            shots[i].y = player.y + SPR_SHIP_H / 2 - SPR_SHOT_H / 2;
            player.cool = 8;
            return;
        }
}

void player_update(const input_t *in)
{
    player.x += in->dx * SHIP_SPEED;
    player.y += in->dy * SHIP_SPEED;
    if (player.x < 8)
        player.x = 8;
    if (player.x > SCR_W / 2)
        player.x = SCR_W / 2;
    if (player.y < 0)
        player.y = 0;
    if (player.y > SCR_H - SPR_SHIP_H)
        player.y = SCR_H - SPR_SHIP_H;

    if (player.cool)
        player.cool--;
    else if (in->fire)
        fire();

    for (int i = 0; i < SHOTS; i++) {
        shot_t *s = &shots[i];
        if (!s->on)
            continue;
        s->x += SHOT_SPEED;
        if (s->x >= SCR_W ||
            terrain_hit(s->x + 2, s->y, s->x + SPR_SHOT_W - 1, s->y + SPR_SHOT_H - 1))
            s->on = 0;
    }

    if (player.flash)
        player.flash--;
    else if (terrain_hit(player.x + HIT_X0, player.y + HIT_Y0,
                         player.x + HIT_X1, player.y + HIT_Y1)) {
        player.hits++;
        player.flash = 60;
    }
}

void player_draw(int py)
{
    for (int i = 0; i < SHOTS; i++)
        if (shots[i].on)
            gpu_blit(SPR_SHOT_X, SPR_SHOT_Y, shots[i].x, py + shots[i].y,
                     SPR_SHOT_W, SPR_SHOT_H, BL_TRANS);
    if (player.flash & 4)
        return;                         /* blinking: not drawn every other 4 frames */
    if (frame & 2)
        gpu_blit(SPR_FLAME1_X, SPR_FLAME1_Y, player.x - SPR_FLAME1_W + 1,
                 py + player.y + 4, SPR_FLAME1_W, SPR_FLAME1_H, BL_TRANS);
    else
        gpu_blit(SPR_FLAME2_X, SPR_FLAME2_Y, player.x - SPR_FLAME2_W + 1,
                 py + player.y + 4, SPR_FLAME2_W, SPR_FLAME2_H, BL_TRANS);
    gpu_blit(SPR_SHIP_X, SPR_SHIP_Y, player.x, py + player.y, SPR_SHIP_W, SPR_SHIP_H, BL_TRANS);
}
