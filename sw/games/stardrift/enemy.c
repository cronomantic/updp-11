/* enemy.c - Stardrift: the enemies, their bullets, the explosions and the
 * waves they come in, and what hits what.
 *
 * Four kinds: the dart (fast, straight), the waver (up and down along a sine,
 * and later on it fires), the swooper (turns towards the ship) and the
 * turret (on a flat stretch of the ground or of the ceiling, moving with the
 * rock; it fires at the ship). They come in waves from a script that goes
 * round and round, a little faster each time (level).
 */
#include "game.h"

enemy_t enemies[ENEMIES];
bullet_t bullets[BULLETS];
unsigned long score;
int level;

typedef struct {
    int on, x, y;
    unsigned t;
} boom_t;

static boom_t booms[BOOMS];

const signed char sine[64] = {
    0, 2, 4, 6, 8, 9, 11, 13, 14, 15, 17, 18, 18, 19, 20, 20,
    20, 20, 20, 19, 18, 18, 17, 15, 14, 13, 11, 9, 8, 6, 4, 2,
    0, -2, -4, -6, -8, -9, -11, -13, -14, -15, -17, -18, -18, -19, -20, -20,
    -20, -20, -20, -19, -18, -18, -17, -15, -14, -13, -11, -9, -8, -6, -4, -2
};

/* Each kind: its sprite (the first frame), hit points and points */
static const struct kind {
    int sx, sy, w, h, hp, points;
} kinds[4] = {
    { SPR_DART_X, SPR_DART_Y, SPR_DART_W, SPR_DART_H, 1, 100 },
    { SPR_WAVER1_X, SPR_WAVER1_Y, SPR_WAVER1_W, SPR_WAVER1_H, 1, 150 },
    { SPR_SWOOP_X, SPR_SWOOP_Y, SPR_SWOOP_W, SPR_SWOOP_H, 2, 200 },
    { SPR_TURRET_X, SPR_TURRET_Y, SPR_TURRET_W, SPR_TURRET_H, 3, 250 },
};

/* The script: each wave, its kind, how many and the frames between them */
static const struct wave {
    uint8_t type, count, gap;
} script[] = {
    { E_DART, 5, 10 }, { E_WAVER, 4, 24 }, { E_TURRET, 2, 80 }, { E_SWOOP, 3, 30 },
    { E_DART, 6, 8 }, { E_WAVER, 5, 20 }, { E_SWOOP, 4, 24 }, { E_TURRET, 3, 60 },
};
#define SCRIPT_N (int)(sizeof script / sizeof script[0])
#define WAVE_GAP 90             /* frames between two waves */

static int wave_i, wave_left, wave_timer, wave_y, wave_ceil;

void enemies_init(void)
{
    for (int i = 0; i < ENEMIES; i++)
        enemies[i].on = 0;
    for (int i = 0; i < BULLETS; i++)
        bullets[i].on = 0;
    for (int i = 0; i < BOOMS; i++)
        booms[i].on = 0;
    score = 0;
    level = -1;
    wave_i = SCRIPT_N - 1;
    wave_left = 0;
    wave_timer = 120;
}

/* An explosion centred on (x, y) */
void boom(int x, int y)
{
    for (int i = 0; i < BOOMS; i++)
        if (!booms[i].on) {
            booms[i].on = 1;
            booms[i].x = x - SPR_BOOM1_W / 2;
            booms[i].y = y - SPR_BOOM1_H / 2;
            booms[i].t = 0;
            return;
        }
}

/* The free room at x of the screen for something h high: its top from *lo
 * to *hi (lo > hi: none) */
static void room(int x, int h, int *lo, int *hi)
{
    *lo = terrain_ceil(x) + 4;
    *hi = terrain_floor(x) - h - 4;
}

static enemy_t *new_enemy(int type)
{
    for (int i = 0; i < ENEMIES; i++)
        if (!enemies[i].on) {
            enemy_t *e = &enemies[i];
            e->on = 1;
            e->type = type;
            e->w = kinds[type].w;
            e->h = kinds[type].h;
            e->hp = kinds[type].hp;
            e->t = 0;
            e->cool = 60 + rnd() % 60;
            e->x = SCR_W;
            return e;
        }
    return 0;
}

/* One enemy of the wave in; 0 if it cannot come now (no room) */
static int spawn(int type)
{
    int lo, hi, h = kinds[type].h;
    if (type == E_TURRET) {
        int x = SCR_W + terrain_align(SCR_W);
        int y = terrain_flat(x, kinds[type].w, wave_ceil);
        if (y < 0)
            return 0;
        enemy_t *e = new_enemy(type);
        if (!e)
            return 0;
        e->x = x;
        e->ceil = wave_ceil;
        e->y = wave_ceil ? y : y - h;
        return 1;
    }
    room(SCR_W - 1, h, &lo, &hi);
    if (lo > hi)
        return 0;
    enemy_t *e = new_enemy(type);
    if (!e)
        return 0;
    if (type == E_DART) {           /* a line of darts: one height for all */
        if (wave_y < lo || wave_y > hi)
            wave_y = lo + rnd() % (hi - lo + 1);
        e->y = wave_y;
    } else
        e->y = lo + rnd() % (hi - lo + 1);
    if (type == E_WAVER) {
        int m = 20;                 /* the sine's reach */
        if (hi - lo > 2 * m)
            e->y = lo + m + rnd() % (hi - lo - 2 * m + 1);
        e->base = e->y;
    }
    return 1;
}

static void waves(void)
{
    if (wave_timer) {
        wave_timer--;
        return;
    }
    if (!wave_left) {
        if (++wave_i == SCRIPT_N) {
            wave_i = 0;
            if (++level > 0)
                sfx(SFX_LEVEL, SCR_W / 2);
        }
        if (level < 0)
            level = 0;
        wave_left = script[wave_i].count;
        wave_y = -1;
        wave_ceil = rnd() & 1;
    }
    if (spawn(script[wave_i].type)) {
        wave_left--;
        wave_timer = wave_left ? script[wave_i].gap : WAVE_GAP;
    } else
        wave_timer = 4;             /* again soon */
}

/* A bullet from (x, y) towards the ship's middle, 1.5 pixels a frame along
 * its longer axis */
static void aim(int x, int y)
{
    int dx = player.x + SPR_SHIP_W / 2 - x, dy = player.y + SPR_SHIP_H / 2 - y;
    int m = dx < 0 ? -dx : dx, ay = dy < 0 ? -dy : dy;
    if (ay > m)
        m = ay;
    if (m == 0)
        return;
    for (int i = 0; i < BULLETS; i++)
        if (!bullets[i].on) {
            bullet_t *b = &bullets[i];
            b->on = 1;
            b->x = (x - SPR_BULLET1_W / 2) * 16;
            b->y = (y - SPR_BULLET1_H / 2) * 16;
            b->vx = dx * 24 / m;
            b->vy = dy * 24 / m;
            sfx(SFX_EFIRE, x);
            return;
        }
}

static int overlap(int ax0, int ay0, int ax1, int ay1, int bx0, int by0, int bx1, int by1)
{
    return ax0 <= bx1 && bx0 <= ax1 && ay0 <= by1 && by0 <= ay1;
}

static void kill(enemy_t *e)
{
    e->on = 0;
    boom(e->x + e->w / 2, e->y + e->h / 2);
    sfx(SFX_BOOM, e->x + e->w / 2);
    score += kinds[e->type].points;
}

static void move(enemy_t *e)
{
    int speed = level < 6 ? level / 2 : 3;
    e->t++;
    switch (e->type) {
    case E_DART:
        e->x -= 3 + speed;
        break;
    case E_WAVER:
        e->x -= 2;
        e->y = e->base + sine[(e->t * 2) & 63];
        if (level >= 1 && --e->cool <= 0) {
            e->cool = 150;
            if (e->x > player.x + 48)
                aim(e->x, e->y + e->h / 2);
        }
        break;
    case E_SWOOP:
        e->x -= 2 + (speed > 1);
        if (e->x > player.x + 24) {
            int ty = player.y + SPR_SHIP_H / 2 - e->h / 2;
            e->y += ty > e->y ? 1 : ty < e->y ? -1 : 0;
        }
        break;
    case E_TURRET:
        e->x -= 1;                  /* with the rock */
        if (--e->cool <= 0) {
            e->cool = level < 5 ? 110 - level * 12 : 50;
            if (!player.dead && e->x < SCR_W - 8 && e->x > player.x + 64)
                aim(e->x + e->w / 2, e->ceil ? e->y + e->h : e->y);
        }
        return;
    }
    int lo, hi;                     /* the flying ones keep off the rock */
    room(e->x + e->w / 2, e->h, &lo, &hi);
    if (lo <= hi) {
        if (e->y < lo)
            e->y = lo;
        if (e->y > hi)
            e->y = hi;
    }
}

void enemies_update(void)
{
    waves();
    for (int i = 0; i < ENEMIES; i++) {
        enemy_t *e = &enemies[i];
        if (!e->on)
            continue;
        move(e);
        if (e->x <= -e->w)
            e->on = 0;
    }
    for (int i = 0; i < BULLETS; i++) {
        bullet_t *b = &bullets[i];
        if (!b->on)
            continue;
        b->x += b->vx;
        b->y += b->vy;
        int x = b->x >> 4, y = b->y >> 4;
        if (x < -SPR_BULLET1_W || x >= SCR_W || y < -SPR_BULLET1_H || y >= SCR_H ||
            terrain_hit(x + 2, y + 2, x + 3, y + 3))
            b->on = 0;
    }
    for (int i = 0; i < BOOMS; i++)
        if (booms[i].on && ++booms[i].t == 16)
            booms[i].on = 0;

    /* the ship's shots against the enemies */
    for (int s = 0; s < SHOTS; s++) {
        shot_t *sh = &shots[s];
        if (!sh->on)
            continue;
        for (int i = 0; i < ENEMIES; i++) {
            enemy_t *e = &enemies[i];
            if (e->on && overlap(sh->x + 2, sh->y, sh->x + SPR_SHOT_W - 1,
                                 sh->y + SPR_SHOT_H - 1, e->x + 1, e->y + 1,
                                 e->x + e->w - 2, e->y + e->h - 2)) {
                sh->on = 0;
                if (--e->hp == 0)
                    kill(e);
                else
                    sfx(SFX_TICK, e->x);
                break;
            }
        }
    }

    /* the enemies and their bullets against the ship */
    if (player.dead || player.flash)
        return;
    int x0 = player.x + HIT_X0, y0 = player.y + HIT_Y0;
    int x1 = player.x + HIT_X1, y1 = player.y + HIT_Y1;
    for (int i = 0; i < ENEMIES; i++) {
        enemy_t *e = &enemies[i];
        if (e->on && overlap(x0, y0, x1, y1, e->x + 2, e->y + 2, e->x + e->w - 3,
                             e->y + e->h - 3)) {
            kill(e);
            player_die(DIE_ENEMY);
            return;
        }
    }
    for (int i = 0; i < BULLETS; i++) {
        bullet_t *b = &bullets[i];
        int x = b->x >> 4, y = b->y >> 4;
        if (b->on && overlap(x0, y0, x1, y1, x + 1, y + 1, x + 4, y + 4)) {
            b->on = 0;
            player_die(DIE_BULLET);
            return;
        }
    }
}

void enemies_draw(int py)
{
    for (int i = 0; i < ENEMIES; i++) {
        enemy_t *e = &enemies[i];
        if (!e->on)
            continue;
        const struct kind *k = &kinds[e->type];
        int sx = k->sx, sy = k->sy, opt = BL_TRANS;
        if (e->type == E_WAVER && (e->t & 8)) {
            sx = SPR_WAVER2_X;
            sy = SPR_WAVER2_Y;
        }
        if (e->type == E_TURRET && e->ceil)
            opt |= BL_VFLIP;
        gpu_blit(sx, sy, e->x, py + e->y, e->w, e->h, opt);
    }
    for (int i = 0; i < BOOMS; i++) {
        boom_t *b = &booms[i];
        if (!b->on)
            continue;
        static const int bx[4] = { SPR_BOOM1_X, SPR_BOOM2_X, SPR_BOOM3_X, SPR_BOOM4_X };
        static const int by[4] = { SPR_BOOM1_Y, SPR_BOOM2_Y, SPR_BOOM3_Y, SPR_BOOM4_Y };
        int f = b->t >> 2;
        gpu_blit(bx[f], by[f], b->x, py + b->y, SPR_BOOM1_W, SPR_BOOM1_H, BL_TRANS);
    }
    for (int i = 0; i < BULLETS; i++) {
        bullet_t *b = &bullets[i];
        if (!b->on)
            continue;
        if (frame & 4)
            gpu_blit(SPR_BULLET2_X, SPR_BULLET2_Y, b->x >> 4, py + (b->y >> 4),
                     SPR_BULLET2_W, SPR_BULLET2_H, BL_TRANS);
        else
            gpu_blit(SPR_BULLET1_X, SPR_BULLET1_Y, b->x >> 4, py + (b->y >> 4),
                     SPR_BULLET1_W, SPR_BULLET1_H, BL_TRANS);
    }
}
