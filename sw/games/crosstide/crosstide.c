/* crosstide.c - Crosstide: a hiker crosses a road and a river, lane by lane,
 * to five bays (docs/crosstide.md). A program for cc11 on the text screen
 * every board has (sw/games/common/textgame.h): the same executable on the
 * Xyloni and the Tang Nano 9K and 20K.
 */
#include <libsys.h>
#include "game.h"

#ifndef LIVES
#define LIVES 3
#endif
#define TIME_FRAMES 1800        /* a crossing, 30 s */
#define DEAD_FRAMES 60
#define TITLE_FRAMES 420        /* the title, 7 s */
#define OVER_FRAMES 300         /* GAME OVER, 5 s */

unsigned long score;
int level;
static int lives;
static unsigned t;              /* the level's frame */
static int time_left;           /* frames */
static unsigned games;
static unsigned long hi;        /* the high score, while the program runs */

enum { S_TITLE, S_PLAY, S_DEAD, S_OVER };
static int state;
static unsigned wait;

/* ---------------------------------------------------------------- the scoreboard */

static void board(void)
{
    tg_text(0, ROW_BOARD, "SCORE", TG_COLOUR(7, 0));
    tg_number(6, ROW_BOARD, score, 6, TG_COLOUR(15, 0));
    tg_text(15, ROW_BOARD, "LEVEL", TG_COLOUR(7, 0));
    tg_number(21, ROW_BOARD, (unsigned long)level + 1, 2, TG_COLOUR(15, 0));
    tg_text(27, ROW_BOARD, "HIKERS", TG_COLOUR(7, 0));
    tg_number(34, ROW_BOARD, (unsigned long)lives, 1, TG_COLOUR(15, 0));
    int n = (time_left * TG_COLS + TIME_FRAMES - 1) / TIME_FRAMES;
    int c = TG_COLOUR(time_left < TIME_FRAMES / 4 ? 12 : 10, 0);
    for (int x = 0; x < TG_COLS; x++)
        TG_CELL(x, ROW_TIME) = (uint16_t)((x < n ? 0177 : ' ') | c << 8);
}

/* ---------------------------------------------------------------- the title */

/* CROSSTIDE in blocks on the ground: each letter 3 columns, 5 rows */
static const char *const logo[5] = {
    "### ##  ### ### ### ### ### ##  ###",
    "#   # # # # #   #    #   #  # # #  ",
    "#   ##  # # ### ###  #   #  # # ## ",
    "#   # # # #   #   #  #   #  # # #  ",
    "### # # ### ### ###  #  ### ##  ###",
};

static void title(void)
{
    games += state != S_TITLE;          /* (not at the start) */
    lanes_level(0, games);
    for (int i = 0; i < BAYS; i++)
        bay_full[i] = 0;
    t = 0;
    hiker_undraw();
    hiker.hidden = 1;
    tg_clear(' ');
    scene_draw();
    for (int r = 0; r < 5; r++)
        for (int c = 0; logo[r][c]; c++)
            if (logo[r][c] == '#')
                TG_CELL(2 + c, ROW_GROUND + r) = 0177 | TG_COLOUR(14, 2) << 8;
    tg_centre(ROW_BOARD, "CROSS THE ROAD AND THE RIVER", TG_COLOUR(15, 0));
    tg_text(1, ROW_TIME, "HI", TG_COLOUR(14, 0));
    tg_number(4, ROW_TIME, hi, 6, TG_COLOUR(14, 0));
    tg_text(17, ROW_TIME, "ESC: BACK TO THE BASIC", TG_COLOUR(8, 0));
    tg_centre(29, "THE HIKER CROSSES BY ITSELF", TG_COLOUR(15, 2));
    tg_music(TONE_TITLE, 1);
    state = S_TITLE;
    wait = TITLE_FRAMES;
}

static void game_over(void)
{
    if (score > hi)
        hi = score;
    hiker_undraw();
    hiker.hidden = 1;
    tg_centre(ROW_BANK, "           ", TG_COLOUR(12, 0));
    tg_centre(ROW_BANK + 1, " GAME OVER ", TG_COLOUR(12, 0));
    tg_music(TONE_OVER, 0);
    state = S_OVER;
    wait = OVER_FRAMES;
}

/* ---------------------------------------------------------------- the game */

static void crossing(void)
{
    hiker_start();
    pilot_reset();
    time_left = TIME_FRAMES;
    state = S_PLAY;
}

static void level_start(void)
{
    lanes_level(level, games);
    for (int i = 0; i < BAYS; i++)
        bay_full[i] = 0;
    t = 0;
    scene_draw();
    crossing();
}

static void game_start(void)
{
    tg_music(0, 0);
    tg_clear(' ');
    score = 0;
    level = 0;
    lives = LIVES;
    level_start();
}

/* The frame's loudest */
static void sounds(void)
{
    if (events & (EV_SQUASH | EV_SPLASH))
        tg_sound(events & EV_SQUASH ? TONE_SQUASH : TONE_SPLASH, 4);
    else if (events & EV_HOME)
        tg_sound(TONE_HOME, 3);
    else if (events & EV_HOP)
        tg_sound(TONE_HOP, 1);
    events = 0;
}

/* One frame */
static void update(void)
{
    t++;
    tg_sound_tick();
    switch (state) {
    case S_TITLE:
        if (--wait == 0)
            game_start();
        break;
    case S_OVER:
        if (--wait == 0)
            title();
        break;
    case S_PLAY:
        hiker_frame(t, hiker.wait ? STILL : pilot(t));
        if (--time_left <= 0)
            hiker_die(DIE_TIME);
        else if (time_left < 300 && time_left % 60 == 0)
            tg_sound(TONE_TICK, 1);
        sounds();
        if (!hiker.alive) {
            state = S_DEAD;
            wait = DEAD_FRAMES;
        } else if (hiker.home) {
            score += 50 + (unsigned long)(time_left / 60);
            bays_draw();
            int full = 1;
            for (int i = 0; i < BAYS; i++)
                full &= bay_full[i];
            if (full) {
                tg_sound(TONE_LEVEL, 3);
                score += 1000;
                level++;
                level_start();
            } else
                crossing();
        }
        break;
    case S_DEAD:
        if (--wait == 0) {
            if (--lives > 0)
                crossing();
            else {
                board();
                game_over();
            }
        }
        break;
    }
}

int main(void)
{
    unsigned frame = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_chars(art_chars, ART_CHARS_N);
    title();
    for (;;) {
        unsigned n = tg_frame();
        hiker_undraw();                 /* the drawing first, early in the frame */
        lanes_draw(t);
        hiker_draw();
        if (state == S_PLAY || state == S_DEAD) {
            board();
            tg_text(18, ROW_GROUND + 2, t & 32 ? "DEMO" : "    ", TG_COLOUR(14, 2));
        }
        while (n--) {                   /* then every frame gone by, even one missed */
            update();
            ++frame;
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {                       /* the games, the deaths (road, water, edge, hedge,
                                   time), the level, the frames dropped */
            int c = TG_COLOUR(14, 2);
            tg_text(0, 29, "G", c);
            tg_number(1, 29, games, 2, c);
            for (int k = 0; k < 5; k++) {
                tg_text(4 + 4 * k, 29, k == 0 ? "R" : k == 1 ? "W" : k == 2 ? "E" : k == 3 ? "H" : "T", c);
                tg_number(5 + 4 * k, 29, deaths[k], 2, c);
            }
            tg_text(24, 29, "L", c);
            tg_number(25, 29, (unsigned long)level, 2, c);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(28, 29, "F", c);
            tg_number(29, 29, (unsigned long)(d < 0 ? 0 : d), 4, c);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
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
