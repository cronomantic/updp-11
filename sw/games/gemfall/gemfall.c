/* gemfall.c - Gemfall: dig through caves for gems, under falling rocks
 * (docs/gemfall.md). A program for cc11 on the text screen every board has
 * (sw/games/common/textgame.h): the same executable on the Xyloni and the
 * Tang Nano 9K and 20K.
 */
#include <libsys.h>
#include "game.h"

#ifndef LIVES
#define LIVES 3
#endif

int level;
unsigned long score;
int lives;
int got;
int time_left;
unsigned turn;

enum { S_PLAY, S_DEAD, S_CLEAR };
static int state;
static unsigned wait;           /* frames left in S_DEAD */
static unsigned games;          /* (with DEBUG: the games played) */

static const unsigned char *gem_rows[4] = {
    art_chars + (CH_GEM - 0300) * 8, art_chars + (CH_GEM2 - 0300) * 8,
    art_chars + (CH_GEM3 - 0300) * 8, art_chars + (CH_GEM4 - 0300) * 8
};

/* ---------------------------------------------------------------- the scoreboard */

static void board(void)
{
    int left = info.need - got;
    tg_text(0, 0, "\304", TG_COLOUR(11, 0));            /* (the gem) */
    tg_number(1, 0, (unsigned long)(left > 0 ? left : 0), 2, TG_COLOUR(exit_open ? 14 : 15, 0));
    tg_text(5, 0, "CAVE", TG_COLOUR(7, 0));
    tg_number(10, 0, (unsigned long)level + 1, 2, TG_COLOUR(15, 0));
    tg_number(14, 0, score, 6, TG_COLOUR(15, 0));
    tg_text(22, 0, "TIME", TG_COLOUR(7, 0));
    tg_number(27, 0, (unsigned long)(time_left > 0 ? time_left : 0), 3,
              TG_COLOUR(time_left <= 10 ? 12 : 15, 0));
    tg_text(32, 0, "\312", TG_COLOUR(14, 0));           /* (the miner) */
    tg_number(33, 0, (unsigned long)lives, 1, TG_COLOUR(15, 0));
}

/* ---------------------------------------------------------------- the game */

static void cave_start(void)
{
    cave_make(level);
    miner_start();
    pilot_reset();
    got = 0;
    time_left = info.time;
    turn = 0;
    state = S_PLAY;
    tg_fill(0, 0, TG_COLS, 1, ' ');
}

static void game_start(void)
{
    level = 0;
    score = 0;
    lives = LIVES;
    cave_start();
}

/* One turn of the cave */
static void turn_once(void)
{
    turn++;
    physics_turn();
    if (state == S_PLAY)
        miner_move(pilot());
    if (state == S_PLAY && !miner.alive) {
        state = S_DEAD;
        wait = 120;
    }
    if (state == S_PLAY && miner.out)
        state = S_CLEAR;
}

/* One frame */
static void update(unsigned frame)
{
    if (frame % 8 == 0)
        tg_char(CH_GEM, gem_rows[frame / 8 % 4]);
    switch (state) {
    case S_PLAY:
        if (frame % 60 == 0 && --time_left <= 0)
            miner_die();
        break;
    case S_DEAD:
        if (--wait == 0) {
            if (--lives > 0)
                cave_start();
            else {
                games++;
                game_start();
            }
            return;
        }
        break;
    case S_CLEAR:                       /* the time left, to the score */
        if (time_left > 0) {
            time_left--;
            score += 1;
        } else {
            level++;
            cave_start();
            return;
        }
        break;
    }
    if (frame % TURN_FRAMES == 0) {
        turn_once();
        cave_draw(turn);
    }
    board();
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
    game_start();
    for (;;) {
        for (unsigned n = tg_frame(); n--; )    /* every frame, even one missed */
            update(++frame);
#ifdef DEBUG
        {                       /* the games, the deaths by cause (rock, enemy, time),
                                   the cave, the turns, the frames dropped */
            int c = TG_COLOUR(14, 0);
            tg_text(0, 29, "G", c);
            tg_number(1, 29, games, 2, c);
            tg_text(4, 29, "R", c);
            tg_number(5, 29, deaths[DIE_ROCK], 2, c);
            tg_text(8, 29, "E", c);
            tg_number(9, 29, deaths[DIE_ENEMY], 2, c);
            tg_text(12, 29, "T", c);
            tg_number(13, 29, deaths[DIE_TIME], 2, c);
            tg_text(16, 29, "L", c);
            tg_number(17, 29, (unsigned long)level, 2, c);
            tg_text(20, 29, "N", c);
            tg_number(21, 29, turn, 5, c);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(27, 29, "F", c);
            tg_number(28, 29, (unsigned long)(d < 0 ? 0 : d), 4, c);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {          /* the screen held as it is, until Esc */
            while (!kb_break)
                ;
            break;
        }
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    tg_end();
    return 0;
}
