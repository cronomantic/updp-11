/* salvo.c - Salvo: two tanks shell each other over hills that the shells
 * dig away (docs/salvo.md). A program for cc11 on the text screen every board
 * has, in the ROM's sextants (sw/games/common/textgame.h): the same executable
 * on the Xyloni and the Tang Nano 9K and 20K.
 */
#include <libsys.h>
#include "game.h"

#define WINS 3                  /* rounds to win a match */
#define WRECK 8                 /* a tank's explosion, its radius */
#define BANNER_ROW 4            /* (the screen's) */

enum { S_AIM, S_FLY, S_BOOM, S_SETTLE, S_ROUND, S_MATCH };
static int state, turn, first;
int shooter;                    /* (whose shell it is) */
static unsigned shots;
static int aim_to;
static unsigned wait;
static int wins[2], round_no;
static unsigned matches;
static const char *const names[2] = { "RED", "CYAN" };

/* ---------------------------------------------------------------- the scoreboard */

static int health_colour(int h)
{
    return h > 60 ? 10 : h > 30 ? 14 : 12;
}

static void board(void)
{
    const struct tank *a = &tanks[0], *b = &tanks[1], *t = &tanks[turn];
    tg_text(0, 0, "R", TG_COLOUR(a->ink, 0));
    tg_number(1, 0, (unsigned long)a->health, 3, TG_COLOUR(health_colour(a->health), 0));
    tg_text(39, 0, "C", TG_COLOUR(b->ink, 0));
    tg_number(35, 0, (unsigned long)b->health, 3, TG_COLOUR(health_colour(b->health), 0));
    for (int i = 0; i < WINS; i++) {
        tg_text(5 + i, 0, i < wins[0] ? "*" : ".", TG_COLOUR(a->ink, 0));
        tg_text(31 + i, 0, WINS - 1 - i < wins[1] ? "*" : ".", TG_COLOUR(b->ink, 0));
    }
    int on = state == S_AIM || state == S_FLY;
    tg_text(10, 0, on ? "A" : " ", TG_COLOUR(t->ink, 0));
    if (on)
        tg_number(11, 0, (unsigned long)t->angle, 3, TG_COLOUR(15, 0));
    else
        tg_text(11, 0, "   ", 0);
    tg_text(15, 0, on ? "P" : " ", TG_COLOUR(t->ink, 0));
    if (on)
        tg_number(16, 0, (unsigned long)t->power, 3, TG_COLOUR(15, 0));
    else
        tg_text(16, 0, "   ", 0);
    tg_text(20, 0, "WIND", TG_COLOUR(7, 0));
    char arrows[6];
    int n = wind < 0 ? -wind : wind;
    for (int i = 0; i < 5; i++)
        arrows[i] = i < n ? (wind < 0 ? '<' : '>') : ' ';
    arrows[5] = 0;
    if (!n)
        arrows[0] = '-';
    tg_text(25, 0, arrows, TG_COLOUR(15, 0));
}

static void banner(const char *s, int ink)
{
    tg_centre(BANNER_ROW, s, TG_COLOUR(ink, 0));
}

/* ---------------------------------------------------------------- the match */

static void next_turn(void)
{
    turn ^= 1;
    struct tank *t = &tanks[turn];
    wind = (int)(tg_rnd() % 9u) - 4;
    gunner_aim(turn, &aim_to, &t->power);
    state = S_AIM;
    wait = 20;
}

static void round_start(void)
{
    terrain_make(0x51A7u + matches * 0x3D1u + (unsigned)round_no * 0x95u);
    for (int k = 0; k < 2; k++) {
        tanks[k].alive = 1;
        tanks[k].health = 100;
        tanks[k].angle = k ? 135 : 45;
    }
    tanks_place();
    gunner_round();
    turn = first ^ 1;                   /* (next_turn turns it) */
    first ^= 1;
    next_turn();
}

static void match_start(void)
{
    wins[0] = wins[1] = 0;
    round_no = 0;
    first = (int)(matches & 1);
    round_start();
}

/* A tank at 0 goes up (one at a time: its blast may finish the other) */
static int wreck(void)
{
    for (int k = 0; k < 2; k++) {
        struct tank *t = &tanks[k];
        if (t->alive && t->health == 0) {
            int x = t->x + TANK_W / 2, y = t->y + 1;
            t->alive = 0;
            blast_start(x, y, WRECK);
            blast_damage(x, y, WRECK, 0);
            return 1;
        }
    }
    return 0;
}

static void round_end(void)
{
    int w = tanks[0].alive ? 0 : tanks[1].alive ? 1 : -1;
    static char text[24];
    if (w >= 0) {
        wins[w]++;
        const char *p = names[w], *q = wins[w] == WINS ? " WINS THE MATCH" : " WINS THE ROUND";
        int i = 0;
        while (*p)
            text[i++] = *p++;
        while (*q)
            text[i++] = *q++;
        text[i] = 0;
        banner(text, tanks[w].ink);
    } else
        banner("BOTH DOWN: NO ONE WINS", 15);
    state = w >= 0 && wins[w] == WINS ? S_MATCH : S_ROUND;
    wait = state == S_MATCH ? 300 : 180;
}

static void update(void)
{
    struct tank *t = &tanks[turn];
    switch (state) {
    case S_AIM:                         /* the barrel turns, a pause, then fire */
        if (t->angle != aim_to)
            t->angle += t->angle < aim_to ? 1 : -1;
        else if (--wait == 0) {
            shooter = turn;
            shots++;
            shell_fire(t);
            state = S_FLY;
        }
        break;
    case S_FLY: {
        int r = shell_frame();
        if (r != FLYING)
            gunner_saw(turn, shell_x, shell_y, r == LOST);
        if (r == LANDED) {
            blast_start(shell_x, shell_y, BLAST);
            blast_damage(shell_x, shell_y, BLAST, 1);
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
        if (ground_settle() | tanks_fall())
            break;
        tanks_landed();
        if (wreck())
            state = S_BOOM;
        else if (!tanks[0].alive || !tanks[1].alive)
            round_end();
        else
            next_turn();
        break;
    case S_ROUND:
    case S_MATCH:
        if (--wait == 0) {
            field_lost(BANNER_ROW - FIELD_ROW);
            if (state == S_MATCH) {
                matches++;
                match_start();
            } else {
                round_no++;
                round_start();
            }
        }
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
    if (state != S_ROUND && state != S_MATCH)
        field_draw();
    board();
}

int main(void)
{
    unsigned frame = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_end();                           /* the ROM's characters: the sextants */
    tanks[0].ink = 12;
    tanks[1].ink = 11;
    match_start();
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
        {                       /* the matches, the rounds, the frames dropped */
            int c = TG_COLOUR(14, 0);
            tg_text(0, 29, "M", c);
            tg_number(1, 29, matches, 2, c);
            tg_text(4, 29, "R", c);
            tg_number(5, 29, (unsigned long)round_no, 2, c);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(8, 29, "F", c);
            tg_number(9, 29, (unsigned long)(d < 0 ? 0 : d), 4, c);
            tg_text(14, 29, "S", c);
            tg_number(15, 29, shots, 4, c);
            for (int k = 0; k < 4; k++) {       /* damage: enemy, own, falls, wrecks */
                tg_text(20 + 5 * k, 29, k == 0 ? "E" : k == 1 ? "O" : k == 2 ? "P" : "W", c);
                tg_number(21 + 5 * k, 29, hurt[k], 4, c);
            }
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
