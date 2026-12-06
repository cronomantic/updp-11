/* salvo.c - Salvo: two tanks shell each other over hills that the shells
 * dig away (docs/salvo.md). A program for cc11 on the text screen every board
 * has, in the ROM's sextants (sw/games/common/textgame.h): the same executable
 * on the Xyloni and the Tang Nano 9K and 20K.
 *
 * Step 2: the tanks fire in turn, at random; craters, the ground falling.
 */
#include <libsys.h>
#include "game.h"

enum { S_AIM, S_FLY, S_BOOM, S_SETTLE };
static int state, turn;
static int aim_to, power_to;
static unsigned wait;

static void next_turn(void)
{
    turn ^= 1;
    struct tank *t = &tanks[turn];
    aim_to = turn == 0 ? 20 + (int)(tg_rnd() % 60u) : 100 + (int)(tg_rnd() % 60u);
    power_to = 35 + (int)(tg_rnd() % 50u);
    t->power = power_to;
    wind = (int)(tg_rnd() % 9u) - 4;
    state = S_AIM;
    wait = 20;
}

static void update(void)
{
    struct tank *t = &tanks[turn];
    switch (state) {
    case S_AIM:                         /* the barrel turns, then a pause, then fire */
        if (t->angle != aim_to)
            t->angle += t->angle < aim_to ? 1 : -1;
        else if (--wait == 0) {
            shell_fire(t);
            state = S_FLY;
        }
        break;
    case S_FLY: {
        int r = shell_frame();
        if (r == LANDED) {
            blast_start(shell_x, shell_y);
            state = S_BOOM;
        } else if (r == LOST)
            state = S_SETTLE;
        break;
    }
    case S_BOOM:
        if (!blast_frame())
            state = S_SETTLE;
        break;
    case S_SETTLE:
        if (!(ground_settle() | tanks_fall()))
            next_turn();
        break;
    }
}

static void draw(void)
{
    over_clear();
    tanks_draw();
    if (state == S_FLY)
        shell_draw();
    if (state == S_BOOM)
        blast_draw();
    field_draw();
}

int main(void)
{
    unsigned frame = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_end();                           /* the ROM's characters: the sextants */
    tg_centre(0, "SALVO - FIRING", TG_COLOUR(14, 0));
    terrain_make(0x51A7u);
    tanks[0].ink = 12;
    tanks[1].ink = 11;
    for (int k = 0; k < 2; k++) {
        tanks[k].alive = 1;
        tanks[k].health = 100;
        tanks[k].angle = k ? 135 : 45;
    }
    tanks_place();
    turn = 1;
    next_turn();
    for (;;) {
        unsigned n = tg_frame();
        draw();
        while (n--) {
            update();
            ++frame;
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(34, 0, "F", TG_COLOUR(14, 0));
            tg_number(35, 0, (unsigned long)(d < 0 ? 0 : d), 4, TG_COLOUR(14, 0));
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
            draw();
            tg_quiet();
            while (!kb_break)
                ;
            break;
        }
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    tg_quiet();
    tg_end();
    return 0;
}
