/* pilot.c - Rebound's autopilot: the bat plays by itself.
 *
 * With the ball coming down, it works out where the ball will reach the bat's
 * row, bouncing off the side walls (the bricks are above), and puts the bat
 * there; not with its middle, but with the part that sends the ball towards
 * the bricks that are left (further out, flatter): the middle of what is
 * left, seen as the columns with the most bricks. Going up, the bat drifts
 * under the ball. It moves at most 1.6 dots a frame, and misjudges by up to
 * a dot, a new error each time the ball comes off it.
 *
 * Now and then it looks away: each second, with a chance of (level + 2) in
 * LAPSE, the bat stays still for a third of a second to a second.
 */
#include "game.h"

#ifndef LAPSE
#define LAPSE 128
#endif
#define MOVE 410                /* the most it moves a frame, 1/256 of a dot */

static int away;                /* frames still looking away */
static int err;                 /* its misjudgement, 1/256 of a dot */
static unsigned ticks;
static int last_vy;

void pilot_reset(void)
{
    away = 0;
    err = 0;
    ticks = 0;
    last_vy = 0;
}

/* the x (1/256 of a dot) where the ball will reach the bat's row */
static int landing(void)
{
    long t = ((long)(BAT_Y << 8) - ball_y) / ball_vy;     /* frames */
    long lo = (long)LEFT << 8, span = (long)(RIGHT - LEFT + 1) * 256 - 1;
    long p = ball_x + (long)ball_vx * t - lo;
    p %= 2 * span;
    if (p < 0)
        p += 2 * span;
    if (p > span)
        p = 2 * span - p;
    return (int)(p + lo);
}

/* the dot column the most bricks are in */
static int target_column(void)
{
    int best = W / 2, most = 0;
    for (int c = 0; c < BRICK_COLS; c++) {
        int n = 0;
        for (int r = 0; r < BRICK_ROWS; r++)
            n += bricks[r][c] != 0;
        if (n > most) {
            most = n;
            best = 4 * c + 4;
        }
    }
    return best;
}

int pilot(void)
{
    ticks++;
    if (ball_vy < 0 && last_vy > 0)     /* (off the bat: a new error) */
        err = (int)(tg_rnd() % 512) - 256;
    last_vy = ball_vy;
    if (away > 0) {
        away--;
        return 0;
    }
    if (ticks % 60 == 0 && (int)(tg_rnd() % LAPSE) < level + 2) {
        away = 20 + (int)(tg_rnd() % 41);
        return 0;
    }
    int aim;                            /* the ball's x on the bat, 1/256 of a dot */
    if (served && ball_vy > 0) {
        int x = landing() + err, to = target_column() << 8;
        int part = to < x - (8 << 8) ? 2 : to > x + (8 << 8) ? 7 : 4 + (int)(ticks / 64 % 2);
        aim = x - (part << 8) - 128;
    } else
        aim = ball_x - (BAT_W / 2 << 8);
    int d = aim - bat_x;
    if (d > MOVE)
        d = MOVE;
    if (d < -MOVE)
        d = -MOVE;
    return d;
}
