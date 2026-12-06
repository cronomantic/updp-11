/* tanks.c - Salvo: the two tanks, their barrels, their fall */
#include "game.h"

struct tank tanks[2];

static const unsigned char sines[91] = {
    0, 4, 9, 13, 18, 22, 27, 31, 36, 40, 44, 49, 53, 58, 62, 66, 71, 75, 79, 83, 88,
    92, 96, 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 139, 143, 147, 150, 154,
    158, 161, 165, 168, 171, 175, 178, 181, 184, 187, 190, 193, 196, 199, 202, 204, 207,
    210, 212, 215, 217, 219, 222, 224, 226, 228, 230, 232, 234, 236, 237, 239, 241, 242,
    243, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 254, 255, 255, 255, 255, 255,
    255, 255
};

int sin256(int deg)             /* 0-180 */
{
    return deg <= 90 ? sines[deg] + (deg >= 87) : sines[180 - deg] + (deg <= 93);
}

int cos256(int deg)
{
    return deg <= 90 ? sin256(90 - deg) : -sin256(deg - 90);
}

/* The body, top to bottom */
static const char *const body[TANK_H] = { "..##..", "######", "#.##.#" };

void tanks_place(void)
{
    for (int t = 0; t < 2; t++) {
        tanks[t].x = pad_x[t];
        tanks[t].y = pad_y[t] - TANK_H;
        tanks[t].fall = 0;
    }
}

int tank_hit(const struct tank *t, int x, int y)
{
    return t->alive && x >= t->x && x < t->x + TANK_W && y >= t->y && y < t->y + TANK_H;
}

void barrel_end(const struct tank *t, int *x, int *y)
{
    *x = (t->x + 3) * 256 + 5 * cos256(t->angle);
    *y = t->y * 256 - 5 * sin256(t->angle);
}

void tanks_draw(void)
{
    for (int k = 0; k < 2; k++) {
        const struct tank *t = &tanks[k];
        if (!t->alive)
            continue;
        for (int r = 0; r < TANK_H; r++)
            for (int c = 0; c < TANK_W; c++)
                if (body[r][c] == '#')
                    over_dot(t->x + c, t->y + r, t->ink);
        for (int i = 1; i <= 4; i++)            /* the barrel, from the turret's top */
            over_dot(t->x + 3 + (i * cos256(t->angle) + 128 * (cos256(t->angle) >= 0 ? 1 : -1)) / 256,
                     t->y - (i * sin256(t->angle) + 128) / 256, t->ink);
    }
}

int hurt_by;
unsigned hurt[4];

void tank_hurt(struct tank *t, int points)
{
    hurt[hurt_by] += (unsigned)(points < t->health ? points : t->health);
    t->health -= points;
    if (t->health < 0)
        t->health = 0;
}

void tanks_landed(void)
{
    for (int k = 0; k < 2; k++) {
        struct tank *t = &tanks[k];
        hurt_by = HURT_FALL;
        if (t->alive && t->fall > 2)
            tank_hurt(t, 2 * (t->fall - 2));
        t->fall = 0;
    }
}

int tanks_fall(void)
{
    int moved = 0;
    for (int k = 0; k < 2; k++) {
        struct tank *t = &tanks[k];
        if (!t->alive)
            continue;
        int held = 0;
        for (int c = 0; c < TANK_W; c++)
            held |= ground_at(t->x + c, t->y + TANK_H);
        if (!held && t->y + TANK_H < H) {
            t->y++;
            t->fall++;
            moved = 1;
        }
    }
    return moved;
}
