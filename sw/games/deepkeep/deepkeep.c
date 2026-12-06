/* deepkeep.c - Deepkeep: a hero goes down a keep, floor by floor, fighting
 * what lives there (docs/deepkeep.md). A program for cc11 on the text screen
 * every board has (sw/games/common/textgame.h): the same executable on the
 * Xyloni and the Tang Nano 9K and 20K.
 */
#include <libsys.h>
#include "game.h"

#define TURN_FRAMES 8           /* a turn: the hero's move, then the rest */
#define ROW_MSG 28              /* the two messages' rows */

static unsigned frame;

/* ---------------------------------------------------------------- the screen */

uint16_t thing_at(int x, int y)
{
    if (x == hero.x && y == hero.y)
        return hero.step ? CELL_HERO2 : CELL_HERO;
    return 0;
}

static void status(void)
{
    int c = TG_COLOUR(7, 0), v = TG_COLOUR(15, 0);
    tg_text(0, 0, "FL", c);
    tg_number(2, 0, (unsigned long)hero.depth, 2, v);
    tg_text(5, 0, "HP", c);
    int hc = hero.hp * 3 > hero.max_hp * 2 ? 10 : hero.hp * 3 > hero.max_hp ? 14 : 12;
    tg_number(7, 0, (unsigned long)hero.hp, 3, TG_COLOUR(hc, 0));
    tg_text(10, 0, "/", c);
    tg_number(11, 0, (unsigned long)hero.max_hp, 3, v);
    tg_text(15, 0, "LV", c);
    tg_number(17, 0, (unsigned long)hero.level, 2, v);
    tg_text(20, 0, "XP", c);
    tg_number(22, 0, (unsigned long)hero.xp, 4, v);
    tg_text(27, 0, "A", c);
    tg_number(28, 0, (unsigned long)hero.atk, 2, v);
    tg_text(31, 0, "D", c);
    tg_number(32, 0, (unsigned long)hero.def, 2, v);
    tg_text(35, 0, "$", TG_COLOUR(14, 0));
    tg_number(36, 0, hero.gold, 4, v);
}

/* The last two messages: the older on row 28 in grey, the newer on 29 */
static char lines[2][36];

static void msg_show(void)
{
    for (int k = 0; k < 2; k++) {
        tg_fill(0, ROW_MSG + k, 36, 1, ' ');
        tg_text(0, ROW_MSG + k, lines[k], TG_COLOUR(k ? 15 : 8, 0));
    }
}

void msg(const char *s)
{
    int i = 0;
    for (; i < 35 && lines[1][i]; i++)
        lines[0][i] = lines[1][i];
    lines[0][i] = 0;
    for (i = 0; i < 35 && s[i]; i++)
        lines[1][i] = s[i];
    lines[1][i] = 0;
    msg_show();
}

void msg_num(const char *a, int n, const char *b)
{
    char s[36];
    int i = 0;
    while (*a && i < 30)
        s[i++] = *a++;
    char d[6];
    int k = 0;
    do {
        d[k++] = (char)('0' + n % 10);
        n /= 10;
    } while (n && k < 5);
    while (k && i < 34)
        s[i++] = d[--k];
    while (*b && i < 35)
        s[i++] = *b++;
    s[i] = 0;
    msg(s);
}

/* ---------------------------------------------------------------- the game */

static void game_start(void)
{
    tg_clear(' ');
    lines[0][0] = lines[1][0] = 0;
    hero_start();
    floor_enter();
    msg("YOU ENTER THE KEEP");
}

static void update(void)
{
    frame++;
    tg_sound_tick();
    if (frame % TURN_FRAMES == 0)
        hero_move(pilot());
}

int main(void)
{
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_chars(art_chars, ART_CHARS_N);
    game_start();
    for (;;) {
        unsigned n = tg_frame();
        map_draw();
        status();
#ifndef DEBUG
        tg_text(36, 29, frame & 32 ? "DEMO" : "    ", TG_COLOUR(14, 0));
#endif
        while (n--) {
            update();
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {
            int c = TG_COLOUR(14, 0), d = (int)(VGA_FRM - frm0 - frame);
            tg_text(36, 28, "F", c);
            tg_number(37, 28, (unsigned long)(d < 0 ? 0 : d), 3, c);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
            map_draw();
            status();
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
