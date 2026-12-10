/* coil.c - Coil: a snake in an arena, after its meals (docs/coil.md). A
 * program for cc11 on the text screen every board has
 * (sw/games/common/textgame.h): the same executable on the Tang Nano 9K and
 * 20K and the Tang Primer 20K.
 */
#include <libsys.h>
#include "game.h"

#ifndef LIVES
#define LIVES 3
#endif

int level;
unsigned long score;
int lives;
int eaten;
unsigned turn;
unsigned deaths;
unsigned games;

#define TITLE_FRAMES 420        /* the title, 7 s */
#define OVER_FRAMES 300         /* GAME OVER, 5 s */
#define DEAD_FRAMES 120

enum { S_TITLE, S_PLAY, S_DEAD, S_CLEAR, S_OVER };
static int state;
static unsigned wait;           /* frames left in S_TITLE, S_DEAD, S_OVER */
static unsigned long hi;        /* the high score, while the program runs */
static int turn_frames;         /* frames a move, by level */
static int bonus;               /* the meal's worth, falling as it waits */
static unsigned longest;        /* the longest snake */

static const unsigned char *fruit_rows[2] = {
    art_chars + (CH_FRUIT - 0300) * 8, art_chars + (CH_FRUIT2 - 0300) * 8
};

/* ---------------------------------------------------------------- the scoreboard */

static void board(void)
{
    tg_text(0, 0, "SCORE", TG_COLOUR(7, 0));
    tg_number(6, 0, score, 6, TG_COLOUR(15, 0));
    tg_text(14, 0, "LEVEL", TG_COLOUR(7, 0));
    tg_number(20, 0, (unsigned long)level + 1, 2, TG_COLOUR(15, 0));
    TG_CELL(24, 0) = CELL_FRUIT;
    tg_number(25, 0, (unsigned long)eaten, 2, TG_COLOUR(15, 0));
    tg_text(27, 0, "/", TG_COLOUR(7, 0));
    tg_number(28, 0, MEALS, 2, TG_COLOUR(7, 0));
    TG_CELL(33, 0) = CELL_HEAD_R;
    tg_number(34, 0, (unsigned long)lives, 1, TG_COLOUR(15, 0));
}

/* ---------------------------------------------------------------- the title */

/* COIL in letters of snake: each letter 5 rows, its columns' cells */
static const char *const logo[5] = {
    ".###..###..###.#...",
    "#....#...#..#..#...",
    "#....#...#..#..#...",
    "#....#...#..#..#...",
    ".###..###..###.####",
};
#define LOGO_ROW 4
#define LOGO_COL 11

static void title(void)
{
    tg_clear(' ');
    tg_fill(0, 1, TG_COLS, 1, CH_WALL | 0x19 << 8);
    tg_fill(0, 28, TG_COLS, 1, CH_WALL | 0x19 << 8);
    tg_fill(0, 2, 1, 26, CH_WALL | 0x19 << 8);
    tg_fill(39, 2, 1, 26, CH_WALL | 0x19 << 8);
    for (int r = 0; r < 5; r++)
        for (int c = 0; logo[r][c]; c++)
            if (logo[r][c] == '#')
                TG_CELL(LOGO_COL + c, LOGO_ROW + r) = (r + c) & 2 ? CELL_BODY2 : CELL_BODY;
    TG_CELL(LOGO_COL + 18, LOGO_ROW + 4) = CELL_HEAD_R;
    tg_centre(11, "A SNAKE AFTER ITS MEALS", TG_COLOUR(15, 0));
    TG_CELL(10, 14) = CELL_FRUIT;
    tg_text(12, 14, "A MEAL: THE SNAKE GROWS", TG_COLOUR(7, 0));
    TG_CELL(10, 16) = CH_WALL | 0x19 << 8;
    tg_text(12, 16, "A WALL, OR ITSELF: IT DIES", TG_COLOUR(7, 0));
    tg_centre(18, "TEN MEALS CLEAR THE LEVEL", TG_COLOUR(7, 0));
    tg_text(11, 21, "HIGH SCORE", TG_COLOUR(14, 0));
    tg_number(22, 21, hi, 6, TG_COLOUR(14, 0));
    tg_centre(24, "THE SNAKE PLAYS BY ITSELF", TG_COLOUR(7, 0));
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
    tg_fill(12, 12, 16, 5, CH_WALL | 0x19 << 8);
    tg_fill(13, 13, 14, 3, ' ');
    tg_centre(14, "GAME OVER", TG_COLOUR(12, 0));
    tg_music(TONE_OVER, 0);
    state = S_OVER;
    wait = OVER_FRAMES;
}

/* ---------------------------------------------------------------- the game */

static void level_start(void)
{
    arena_make(level);
    pilot_reset();
    eaten = 0;
    turn = 0;
    bonus = 40;
    turn_frames = 6 - level / 2;
    if (turn_frames < 3)
        turn_frames = 3;
    tg_fill(0, 0, TG_COLS, 1, ' ');
    arena_draw();
    state = S_PLAY;
    tg_sound(TONE_START, 3);
}

static void game_start(void)
{
    tg_music(0, 0);
    tg_clear(' ');
    level = 0;
    score = 0;
    lives = LIVES;
    level_start();
}

static void turn_once(void)
{
    turn++;
    if (bonus > 0)
        bonus--;
    int r = snake_move(pilot());
    if (r == 0) {
        deaths++;
        tg_sound(TONE_CRASH, 4);
        state = S_DEAD;
        wait = DEAD_FRAMES;
        return;
    }
    if (snake.len + snake.grow > longest)
        longest = snake.len + snake.grow;
    if (r == 2) {
        score += (unsigned long)(level + 1) * 10 + (unsigned)bonus;
        bonus = 40;
        pilot_fed();
        if (++eaten >= MEALS) {
            tg_sound(TONE_CLEAR, 3);
            state = S_CLEAR;
            return;
        }
        tg_sound(TONE_EAT, 2);
        food_place();
    }
}

/* One frame */
static void update(unsigned frame)
{
    tg_sound_tick();
    if (frame % 10 == 0)
        tg_char(CH_FRUIT, fruit_rows[frame / 10 % 2]);
    switch (state) {
    case S_TITLE:
        if (--wait == 0)
            game_start();
        return;
    case S_OVER:
        if (--wait == 0)
            title();
        return;
    case S_PLAY:
        if (frame % (unsigned)turn_frames == 0)
            turn_once();
        break;
    case S_DEAD:
        if (--wait == 0) {
            if (--lives > 0)
                level_start();
            else {
                board();
                game_over();
            }
            return;
        }
        break;
    case S_CLEAR:                       /* the snake's length to the score */
        if (frame % 3 == 0) {
            if (snake.len > 1) {
                int t = snake.cell[snake.tail];
                arena[t] = K_EMPTY;
                TG_CELL(t % AW, AROW + t / AW) = ' ';
                snake.tail = (snake.tail + 1) & (RING - 1);
                snake.len--;
                score += 5;
                tg_sound(TONE_COUNT, 1);
            } else {
                level++;
                level_start();
                return;
            }
        }
        break;
    }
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
    tg_chars(art_chars, ART_CHARS_N);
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
        {                       /* the games, the deaths, the level, the turns, the
                                   longest snake, the frames dropped */
            int c = TG_COLOUR(14, 0);
            tg_text(0, 29, "G", c);
            tg_number(1, 29, games, 2, c);
            tg_text(4, 29, "D", c);
            tg_number(5, 29, deaths, 2, c);
            tg_text(8, 29, "L", c);
            tg_number(9, 29, (unsigned long)level, 2, c);
            tg_text(12, 29, "N", c);
            tg_number(13, 29, turn, 5, c);
            tg_text(19, 29, "S", c);
            tg_number(20, 29, longest, 3, c);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(24, 29, "F", c);
            tg_number(25, 29, (unsigned long)(d < 0 ? 0 : d), 4, c);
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
