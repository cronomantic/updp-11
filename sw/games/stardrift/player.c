/* player.c - Stardrift: the ship and its shots */
#include "game.h"

player_t player;
shot_t shots[SHOTS];

#ifndef LIVES
#define LIVES   3
#endif
#define RESPAWN 90              /* frames from an explosion to the next ship */
#define SAFE    120             /* frames a new ship blinks, and nothing hurts it */

/* The new ship: at the left, in the middle of the cave there */
static void place(void)
{
    player.x = 40;
    player.y = (terrain_ceil(player.x + 12) + terrain_floor(player.x + 12) - SPR_SHIP_H) / 2;
    player.cool = 0;
}

void player_init(void)
{
    place();
    player.flash = player.dead = 0;
    player.lives = LIVES;
    player.deaths = player.why[DIE_ROCK] = player.why[DIE_ENEMY] = player.why[DIE_BULLET] = 0;
    for (int i = 0; i < SHOTS; i++)
        shots[i].on = 0;
}

void player_die(int cause)
{
    player.why[cause]++;
    int cx = player.x + SPR_SHIP_W / 2, cy = player.y + SPR_SHIP_H / 2;
    boom(cx, cy);
    boom(cx - 8, cy - 4);
    boom(cx + 8, cy + 4);
    sfx(SFX_BLAST, cx);
    player.dead = RESPAWN;
    player.deaths++;
    if (player.lives)
        player.lives--;
}

static void fire(void)
{
    for (int i = 0; i < SHOTS; i++)
        if (!shots[i].on) {
            shots[i].on = 1;
            shots[i].x = player.x + SPR_SHIP_W - 4;
            shots[i].y = player.y + SPR_SHIP_H / 2 - SPR_SHOT_H / 2;
            player.cool = 8;
            sfx(SFX_LASER, player.x);
            return;
        }
}

static void move_shots(void)
{
    for (int i = 0; i < SHOTS; i++) {
        shot_t *s = &shots[i];
        if (!s->on)
            continue;
        s->x += SHOT_SPEED;
        if (s->x >= SCR_W ||
            terrain_hit(s->x + 2, s->y, s->x + SPR_SHOT_W - 1, s->y + SPR_SHOT_H - 1))
            s->on = 0;
    }
}

void player_update(const input_t *in)
{
    move_shots();
    if (player.dead) {
        if (--player.dead == 0) {
            if (!player.lives) {    /* the game is over: it stays gone */
                player.dead = 1;
                return;
            }
            place();
            player.flash = SAFE;
        }
        return;
    }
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

    if (player.flash)
        player.flash--;
    else if (terrain_hit(player.x + HIT_X0, player.y + HIT_Y0,
                         player.x + HIT_X1, player.y + HIT_Y1))
        player_die(DIE_ROCK);
}

void player_draw(int py)
{
    for (int i = 0; i < SHOTS; i++)
        if (shots[i].on)
            gpu_blit(SPR_SHOT_X, SPR_SHOT_Y, shots[i].x, py + shots[i].y,
                     SPR_SHOT_W, SPR_SHOT_H, BL_TRANS);
    if (player.dead || (player.flash & 4))
        return;                         /* blinking: not drawn every other 4 frames */
    if (frame & 2)
        gpu_blit(SPR_FLAME1_X, SPR_FLAME1_Y, player.x - SPR_FLAME1_W + 1,
                 py + player.y + 4, SPR_FLAME1_W, SPR_FLAME1_H, BL_TRANS);
    else
        gpu_blit(SPR_FLAME2_X, SPR_FLAME2_Y, player.x - SPR_FLAME2_W + 1,
                 py + player.y + 4, SPR_FLAME2_W, SPR_FLAME2_H, BL_TRANS);
    gpu_blit(SPR_SHIP_X, SPR_SHIP_Y, player.x, py + player.y, SPR_SHIP_W, SPR_SHIP_H, BL_TRANS);
}
