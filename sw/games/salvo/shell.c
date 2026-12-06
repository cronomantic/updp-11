/* shell.c - Salvo: the shell's flight (gravity and wind, in 1/256 of a
   dot), its trail; the explosion's crater and ring; the ground that hangs
   falling a dot a frame */
#include "game.h"

int wind;
int shell_x, shell_y;
static long sx, sy;             /* 1/256 dot */
static int vx, vy;

#define TRAIL 12
static signed char trail_x[TRAIL], trail_y[TRAIL];
static int trail_n;

void shell_fire(const struct tank *t)
{
    int x, y;
    barrel_end(t, &x, &y);
    sx = x;
    sy = y;
    int v = (int)((long)t->power * 768 / 100);  /* up to 3 dots a frame (16-bit int: in long) */
    vx = (int)((long)v * cos256(t->angle) / 256);
    vy = -(int)((long)v * sin256(t->angle) / 256);
    trail_n = 0;
}

void shell_launch(long x, long y, int ux, int uy)       /* (the title's) */
{
    sx = x;
    sy = y;
    vx = ux;
    vy = uy;
    trail_n = 0;
}

static int dot(long p)          /* (1/256 to dots, negative stays negative) */
{
    return p >= 0 ? (int)(p >> 8) : -1 - (int)((-p - 1) >> 8);
}

int shell_frame(void)
{
    vx += wind;
    vy += GRAVITY;
    int ax = vx < 0 ? -vx : vx, ay = vy < 0 ? -vy : vy;
    int n = 1 + ((ax > ay ? ax : ay) >> 8);    /* steps of a dot at most */
    for (int k = 0; k < n; k++) {
        sx += vx / n;
        sy += vy / n;
        int x = dot(sx), y = dot(sy);
        shell_x = x;
        shell_y = y;
        if (x < 0 || x >= W)
            return LOST;
        if (y >= H - 1) {
            shell_y = H - 1;
            return LANDED;
        }
        if (y >= 0 && (ground_at(x, y) || tank_hit(&tanks[0], x, y) || tank_hit(&tanks[1], x, y)))
            return LANDED;
    }
    if (trail_n < TRAIL)
        trail_n++;
    for (int i = trail_n - 1; i > 0; i--) {
        trail_x[i] = trail_x[i - 1];
        trail_y[i] = trail_y[i - 1];
    }
    trail_x[0] = (signed char)shell_x;
    trail_y[0] = (signed char)(shell_y < 0 ? -1 : shell_y);
    return FLYING;
}

void shell_draw(void)
{
    for (int i = trail_n - 1; i > 0; i -= 2)    /* every other: a dotted trail */
        if (trail_y[i] >= 0)
            over_dot(trail_x[i], trail_y[i], 8);
    if (shell_y >= 0)
        over_dot(shell_x, shell_y, 15);
}

/* ---------------------------------------------------------------- the blast */

static int fall_x0 = W, fall_x1 = -1;  /* the columns where ground may hang */

/* Is (dx, dy) inside radius r? A dot is 4 pixels wide and about 2.7 high:
   1.5 times as many dots across the height make a round crater */
static int inside(int dx, int dy, int r)
{
    return (long)(dx * 12) * (dx * 12) + (long)(dy * 8) * (dy * 8) <= (long)(r * 12) * (r * 12);
}

#define STAGES 16
static int bx, by, stage = STAGES;    /* (none at first) */

static int br;                  /* the blast's radius */

void blast_start(int x, int y, int r)
{
    bx = x;
    by = y;
    br = r;
    stage = 0;
    int ry = r * 3 / 2;
    for (int dy = -ry; dy <= ry; dy++)
        for (int dx = -r; dx <= r; dx++)
            if (inside(dx, dy, r))
                ground_set(x + dx, y + dy, 0);
    if (x - r < fall_x0)
        fall_x0 = x - r < 0 ? 0 : x - r;
    if (x + r > fall_x1)
        fall_x1 = x + r >= W ? W - 1 : x + r;
}

/* Up to 35 points to a tank whose middle is within twice the radius (less
   with the distance, as the screen measures it), 25 more for a direct hit */
int blast_damage(int x, int y, int r, int direct)
{
    int hit = 0;
    long reach = (long)(2 * r * 12) * (2 * r * 12);
    for (int k = 0; k < 2; k++) {
        struct tank *t = &tanks[k];
        if (!t->alive)
            continue;
        int dx = t->x + TANK_W / 2 - x, dy = t->y + 1 - y;
        long d = (long)(dx * 12) * (dx * 12) + (long)(dy * 8) * (dy * 8);
        int points = d < reach ? (int)(35 * (reach - d) / reach) : 0;
        if (direct && tank_hit(t, x, y))
            points += 25;
        extern int shooter;
        hurt_by = !direct ? HURT_WRECK : t == &tanks[shooter] ? HURT_OWN : HURT_ENEMY;
        if (points) {
            tank_hurt(t, points);
            hit = 1;
        }
    }
    return hit;
}

int blast_frame(void)
{
    if (stage >= STAGES)
        return 0;
    stage++;
    return 1;
}

void blast_draw(void)
{
    if (stage >= STAGES)
        return;
    int r = 1 + stage * br / (STAGES - 4);      /* a ring growing to the radius */
    if (r > br)
        r = br;
    int ry = r * 3 / 2;
    for (int dy = -ry; dy <= ry; dy++)
        for (int dx = -r; dx <= r; dx++)
            if (inside(dx, dy, r) && !inside(dx, dy, r - 2))
                over_dot(bx + dx, by + dy, (stage + dx + dy) & 2 ? 14 : 12);
}

int ground_settle(void)
{
    int moved = 0;
    for (int x = fall_x0; x <= fall_x1; x++)
        for (int y = H - 2; y >= 0; y--)        /* from the bottom: a whole chunk a dot */
            if (ground_at(x, y) && !ground_at(x, y + 1)) {
                ground_set(x, y + 1, 1);
                ground_set(x, y, 0);
                moved = 1;
            }
    if (!moved) {
        fall_x0 = W;
        fall_x1 = -1;
    }
    return moved;
}
