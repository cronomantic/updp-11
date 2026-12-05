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

unsigned long score;
int level;
static int lives;
static unsigned t;              /* the level's frame */
static int time_left;           /* frames */
static unsigned games;

enum { S_PLAY, S_DEAD };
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
    tg_clear(' ');
    score = 0;
    level = 0;
    lives = LIVES;
    level_start();
}

/* One frame */
static void update(void)
{
    t++;
    switch (state) {
    case S_PLAY:
        hiker_frame(t, hiker.wait ? STILL : pilot(t));
        if (--time_left <= 0)
            hiker_die(DIE_TIME);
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
                games++;
                game_start();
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
    game_start();
    for (;;) {
        unsigned n = tg_frame();
        hiker_undraw();                 /* the drawing first, early in the frame */
        lanes_draw(t);
        hiker_draw();
        board();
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
