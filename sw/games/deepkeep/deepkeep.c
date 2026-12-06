/* deepkeep.c - Deepkeep: a hero goes down a keep, floor by floor, fighting
 * what lives there (docs/deepkeep.md). A program for cc11 on the text screen
 * every board has (sw/games/common/textgame.h): the same executable on the
 * Xyloni and the Tang Nano 9K and 20K.
 */
#include <libsys.h>
#include "game.h"

#define TURN_FRAMES 8           /* a turn: the hero's move, then the rest */
#define ROW_MSG 28              /* the two messages' rows */
#define REGEN 12                /* turns for a point of health */

static unsigned frame;
static unsigned wait;           /* frames after the hero's death */

/* ---------------------------------------------------------------- the screen */

static const unsigned char item_char[5] = { CH_POTION, CH_GOLD, CH_SWORD, CH_ARMOUR, CH_SCROLL };
static const unsigned char item_ink[5] = { 13, 14, 15, 11, 15 };

uint16_t thing_at(int x, int y)
{
    if (x == hero.x && y == hero.y)
        return (uint16_t)((hero.step ? CH_HERO2 : CH_HERO) | (hero.alive ? 15 : 4) << 8);
    struct monster *m = monster_at(x, y);
    if (m) {
        const struct kind *k = &kinds[m->kind];
        int ch = m->kind == M_BAT && (frame & 8) ? CH_BAT2 : k->ch;
        return (uint16_t)(ch | k->ink << 8);
    }
    struct item *it = item_at(x, y);
    if (it)
        return (uint16_t)(item_char[it->kind] | item_ink[it->kind] << 8);
    return 0;
}

/* FL01 HP012/012 L01 X000 A02 D01 !0 $0000 */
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
    tg_text(15, 0, "L", c);
    tg_number(16, 0, (unsigned long)hero.level, 2, v);
    tg_text(19, 0, "X", c);
    tg_number(20, 0, (unsigned long)hero.xp, 3, v);
    tg_text(24, 0, "A", c);
    tg_number(25, 0, (unsigned long)hero.atk, 2, v);
    tg_text(28, 0, "D", c);
    tg_number(29, 0, (unsigned long)hero.def, 2, v);
    tg_text(32, 0, "!", TG_COLOUR(13, 0));
    tg_number(33, 0, (unsigned long)hero.potions, 1, v);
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
    if (!hero.alive) {                  /* (for now) a while, then another game */
        if (--wait == 0) {
            game_no++;
            game_start();
        }
        return;
    }
    if (frame % TURN_FRAMES == 0) {
        static unsigned turns;
        if (++turns % REGEN == 0 && hero.hp < hero.max_hp)
            hero.hp++;                          /* (slowly, he heals) */
        hero_move(pilot());
        monsters_turn();
        fog_update(hero.x, hero.y);
        if (!hero.alive) {
            msg_num("SLAIN ON FLOOR ", hero.depth, "");
            depths += (unsigned)hero.depth;
            wait = 180;
        }
    }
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
            tg_text(20, 28, "S", c);
            tg_number(21, 28, depths, 3, c);
            tg_text(26, 28, "B", c);
            tg_number(27, 28, (unsigned long)deepest, 2, c);
            tg_text(30, 28, "G", c);
            tg_number(31, 28, game_no, 2, c);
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
