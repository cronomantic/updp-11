/* rebound.c - Rebound: a bat, a ball and a wall of bricks, drawn in the ROM's
 * sextants (docs/rebound.md). A program for cc11 on the text screen every
 * board has (sw/games/common/textgame.h): the same executable on the Tang
 * Nano 9K and 20K and the Tang Primer 20K.
 */
#include <libsys.h>
#include "game.h"

#ifndef BALLS
#define BALLS 3
#endif

int level;
unsigned long score;
int balls;
unsigned games;
unsigned lost;
unsigned broken;
int speed;

#define TITLE_FRAMES 420        /* the title, 7 s */
#define OVER_FRAMES 300         /* GAME OVER, 5 s */
#define SERVE_FRAMES 60         /* the ball on the bat */
#define LOST_FRAMES 90
#define CLEAR_FRAMES 150

enum { S_TITLE, S_SERVE, S_PLAY, S_LOST, S_CLEAR, S_OVER };
static int state;
static unsigned wait;
static unsigned long hi;

/* ---------------------------------------------------------------- the scoreboard */

static void board(void)
{
    tg_text(0, 0, "SCORE", TG_COLOUR(7, 0));
    tg_number(6, 0, score, 6, TG_COLOUR(15, 0));
    tg_text(14, 0, "WALL", TG_COLOUR(7, 0));
    tg_number(19, 0, (unsigned long)level + 1, 2, TG_COLOUR(15, 0));
    tg_text(23, 0, "BRICKS", TG_COLOUR(7, 0));
    tg_number(30, 0, (unsigned long)bricks_left, 3, TG_COLOUR(15, 0));
    tg_text(35, 0, "\304", TG_COLOUR(15, 0));           /* (a sextant: the ball) */
    tg_number(37, 0, (unsigned long)balls, 1, TG_COLOUR(15, 0));
}

/* ---------------------------------------------------------------- the title */

/* REBOUND in letters of bricks: each letter 5 rows, each '#' a brick of two cells */
static const char *const logo[5] = {
    "##..###.##...#..#.#.#..#.##.",
    "#.#.#...#.#.#.#.#.#.##.#.#.#",
    "##..##..##..#.#.#.#.#.##.#.#",
    "#.#.#...#.#.#.#.#.#.#..#.#.#",
    "#.#.###.##...#...#..#..#.##.",
};
#define LOGO_ROW 4
#define LOGO_COL 6

static void title(void)
{
    static const unsigned char inks[5] = { 12, 13, 14, 10, 11 };
    tg_clear(' ');
    for (int r = 0; r < 5; r++)
        for (int c = 0; logo[r][c]; c++)
            if (logo[r][c] == '#')
                TG_CELL(LOGO_COL + c, LOGO_ROW + r) = (0300 + 017) | TG_COLOUR(inks[r], 0) << 8;
    tg_centre(11, "BREAK THE WALL, KEEP THE BALL", TG_COLOUR(15, 0));
    tg_centre(14, "A HARD BRICK TAKES TWO HITS", TG_COLOUR(7, 0));
    tg_centre(16, "THE BAT'S EDGES SEND IT FLATTER", TG_COLOUR(7, 0));
    tg_text(11, 20, "HIGH SCORE", TG_COLOUR(14, 0));
    tg_number(22, 20, hi, 6, TG_COLOUR(14, 0));
    tg_centre(23, "THE BAT PLAYS BY ITSELF", TG_COLOUR(7, 0));
    tg_centre(26, "ESC: BACK TO THE BASIC", TG_COLOUR(8, 0));
    tg_music(TONE_TITLE, 1);
    state = S_TITLE;
    wait = TITLE_FRAMES;
}

static void game_over(void)
{
    games++;
    if (score > hi)
        hi = score;
    tg_fill(12, 13, 16, 5, 0377 | TG_COLOUR(8, 0) << 8);
    tg_fill(13, 14, 14, 3, ' ');
    tg_centre(15, "GAME OVER", TG_COLOUR(12, 0));
    tg_music(TONE_OVER, 0);
    state = S_OVER;
    wait = OVER_FRAMES;
}

/* ---------------------------------------------------------------- the game */

static void ball_in(void)
{
    serve();
    ball_draw();
    bat_draw();
    state = S_SERVE;
    wait = SERVE_FRAMES;
    tg_sound(TONE_SERVE, 2);
}

static void wall_start(void)
{
    tg_seed(0x7E21u + (unsigned)level * 0x3A1u + games * 0x155u);
    speed = 256 + 24 * level;
    if (speed > 448)
        speed = 448;
    field_make(level);
    pilot_reset();
    tg_fill(0, 0, TG_COLS, 1, ' ');
    field_draw();
    ball_in();
}

static void game_start(void)
{
    tg_music(0, 0);
    tg_clear(' ');
    level = 0;
    score = 0;
    balls = BALLS;
    wall_start();
}

static void bat_move(void)
{
    int x = bat_x + pilot();
    if (x < LEFT << 8)
        x = LEFT << 8;
    if (x > (RIGHT - BAT_W + 1) << 8)
        x = (RIGHT - BAT_W + 1) << 8;
    if (x >> 8 != bat_x >> 8) {
        bat_x = x;
        bat_draw();
    } else
        bat_x = x;
}

static void update(unsigned frame)
{
    tg_sound_tick();
    switch (state) {
    case S_TITLE:
        if (--wait == 0)
            game_start();
        return;
    case S_OVER:
        if (--wait == 0)
            title();
        return;
    case S_SERVE:
        bat_move();
        serve();
        ball_draw();
        if (--wait == 0)
            launch(tg_rnd() & 1 ? 1 : -1);
        break;
    case S_PLAY: {
        bat_move();
        unsigned ev = ball_frame();
        ball_draw();
        if (ev & EV_LOST) {
            lost++;
            tg_sound(TONE_LOST, 4);
            state = S_LOST;
            wait = LOST_FRAMES;
        } else if (bricks_left == 0) {
            tg_sound(TONE_CLEAR, 4);
            state = S_CLEAR;
            wait = CLEAR_FRAMES;
        } else if (ev & EV_BRICK)
            tg_sound(TONE_BRICK, 3);
        else if (ev & EV_CLINK)
            tg_sound(TONE_CLINK, 3);
        else if (ev & EV_BAT)
            tg_sound(TONE_PADDLE, 2);
        else if (ev & EV_WALL)
            tg_sound(TONE_WALL, 1);
        break;
    }
    case S_LOST:
        if (--wait == 0) {
            if (--balls > 0)
                ball_in();
            else {
                board();
                game_over();
                return;
            }
        }
        break;
    case S_CLEAR:                       /* a bonus for each ball left */
        if (wait % 30 == 0)
            score += 50UL * (unsigned long)balls;
        if (--wait == 0) {
            level++;
            wall_start();
        }
        break;
    }
    if (state == S_SERVE && wait == 0)
        state = S_PLAY;
    board();
    tg_text(36, 29, frame & 32 ? "DEMO" : "    ", TG_COLOUR(14, 0));
}

int main(void)
{
    unsigned frame = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_clear(' ');
    title();
    for (;;) {
        for (unsigned n = tg_frame(); n--; ) {  /* every frame, even one missed */
            update(++frame);
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {                       /* the games, the wall, the balls lost, the bricks
                                   broken, the frames dropped */
            int c = TG_COLOUR(14, 0);
            tg_text(0, 29, "G", c);
            tg_number(1, 29, games, 2, c);
            tg_text(4, 29, "L", c);
            tg_number(5, 29, (unsigned long)level, 2, c);
            tg_text(8, 29, "M", c);
            tg_number(9, 29, lost, 3, c);
            tg_text(13, 29, "B", c);
            tg_number(14, 29, broken, 4, c);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(19, 29, "F", c);
            tg_number(20, 29, (unsigned long)(d < 0 ? 0 : d), 4, c);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {          /* the screen held as it is, until Esc */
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
