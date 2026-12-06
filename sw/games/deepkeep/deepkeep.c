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
static unsigned wait;           /* frames left in S_TITLE, S_DYING, S_OVER */

enum { S_TITLE, S_PLAY, S_DYING, S_OVER };
static int state;
static int best_floor;          /* while the program runs */
static unsigned long best_score;
#define TITLE_FRAMES 420
#define DYING_FRAMES 60
#define OVER_FRAMES 300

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

/* ---------------------------------------------------------------- the title */

/* DEEPKEEP in wall: each letter 3 cells, 5 rows */
static const char *const logo[5] = {
    "##. ### ### ##. #.# ### ### ##.",
    "#.# #.. #.. #.# #.# #.. #.. #.#",
    "#.# ##. ##. ##. ##. ##. ##. ##.",
    "#.# #.. #.. #.. #.# #.. #.. #..",
    "##. ### ### #.. #.# ### ### #..",
};

static void legend(int col, int row, int k)
{
    TG_CELL(col, row) = (uint16_t)(kinds[k].ch | kinds[k].ink << 8);
    tg_text(col + 2, row, kinds[k].name, TG_COLOUR(7, 0));
}

static void torches(void)
{
    uint16_t t = (uint16_t)((frame & 8 ? CH_TORCH2 : CH_TORCH1) | (frame & 16 ? 14 : 12) << 8);
    TG_CELL(1, 5) = TG_CELL(38, 5) = t;
}

static void title(void)
{
    state = S_TITLE;
    wait = TITLE_FRAMES;
    tg_clear(' ');
    for (int r = 0; r < 5; r++)
        for (int c = 0; logo[r][c]; c++)
            if (logo[r][c] == '#')
                TG_CELL(4 + c, 3 + r) = CELL_WALL;
    tg_centre(10, "HOW DEEP CAN A HERO GO?", TG_COLOUR(15, 0));
    legend(6, 13, M_RAT);
    legend(14, 13, M_BAT);
    legend(22, 13, M_GOBLIN);
    legend(6, 15, M_SKELETON);
    legend(19, 15, M_SLIME);
    legend(28, 15, M_OGRE);
    tg_text(6, 18, "BEST: FLOOR", TG_COLOUR(14, 0));
    tg_number(18, 18, (unsigned long)best_floor, 2, TG_COLOUR(14, 0));
    tg_text(22, 18, "SCORE", TG_COLOUR(14, 0));
    tg_number(28, 18, best_score, 6, TG_COLOUR(14, 0));
    tg_centre(21, "THE HERO PLAYS ALONE", TG_COLOUR(7, 0));
    tg_centre(24, "ESC: BACK TO THE BASIC", TG_COLOUR(8, 0));
    tg_music(TONE_TITLE, 1);
}

/* The end: who killed him, on which floor, the score */
static void game_over(void)
{
    static const char *const by[KINDS] = {
        "BY A RAT", "BY A BAT", "BY A GOBLIN", "BY A SKELETON", "BY A SLIME", "BY AN OGRE"
    };
    unsigned long score = hero.gold + 100UL * (unsigned long)hero.depth + (unsigned long)hero.xp;
    if (hero.depth > best_floor)
        best_floor = hero.depth;
    if (score > best_score)
        best_score = score;
    for (int r = 10; r <= 17; r++)              /* a box over the map */
        for (int c = 8; c <= 31; c++)
            TG_CELL(c, r) = r == 10 || r == 17 || c == 8 || c == 31 ? CELL_WALL : ' ';
    tg_text(12, 12, "SLAIN ON FLOOR", TG_COLOUR(12, 0));
    tg_number(27, 12, (unsigned long)hero.depth, 2, TG_COLOUR(12, 0));
    tg_centre(13, by[hero.killer], TG_COLOUR(12, 0));
    tg_text(14, 15, "SCORE", TG_COLOUR(15, 0));
    tg_number(20, 15, score, 6, TG_COLOUR(15, 0));
    state = S_OVER;
    wait = OVER_FRAMES;
}

/* ---------------------------------------------------------------- the game */

static void game_start(void)
{
    tg_music(0, 0);
    tg_clear(' ');
    lines[0][0] = lines[1][0] = 0;
    hero_start();
    floor_enter();
    msg("YOU ENTER THE KEEP");
    state = S_PLAY;
}

/* The turn's loudest */
static void sounds(void)
{
    static const unsigned short ev[9] = {
        EV_DEATH, EV_LEVEL, EV_DOWN, EV_KILL, EV_HURT, EV_DRINK, EV_PICK, EV_HIT, EV_MISS
    };
    static const unsigned short *const tone[9] = {
        TONE_DEATH, TONE_LEVEL, TONE_DOWN, TONE_KILL, TONE_HURT, TONE_DRINK, TONE_PICK,
        TONE_HIT, TONE_MISS
    };
    for (int i = 0; i < 9; i++)
        if (events & ev[i]) {
            tg_sound(tone[i], 9 - i);
            break;
        }
    events = 0;
}

static void update(void)
{
    frame++;
    tg_sound_tick();
    switch (state) {
    case S_TITLE:
        torches();
        if (--wait == 0)
            game_start();
        return;
    case S_DYING:
        if (--wait == 0)
            game_over();
        return;
    case S_OVER:
        if (--wait == 0) {
            game_no++;
            title();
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
        sounds();
        if (!hero.alive) {
            msg_num("SLAIN ON FLOOR ", hero.depth, "");
            depths += (unsigned)hero.depth;
            state = S_DYING;
            wait = DYING_FRAMES;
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
    title();
    for (;;) {
        unsigned n = tg_frame();
        if (state == S_PLAY || state == S_DYING) {
            map_draw();
            status();
        }
#ifndef DEBUG
        if (state != S_TITLE)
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
            tg_text(36, 29, "F", c);       /* (row 29: each board its own) */
            tg_number(37, 29, (unsigned long)(d < 0 ? 0 : d), 3, c);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
            if (state == S_PLAY || state == S_DYING) {
                map_draw();
                status();
            }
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
