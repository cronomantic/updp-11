/* game.h - Gemfall: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The cave: 40 x 28 cells, on the screen's rows 1-28 (row 0 the scoreboard,
   row 29 the bottom line) */
#define CAVE_W 40
#define CAVE_H 28
#define CAVE_ROW 1

/* A cell: its kind in bits 3-0, and what goes with it */
enum {
    K_EMPTY, K_DIRT, K_WALL, K_STEEL, K_ROCK, K_GEM, K_EXIT, K_MINER,
    K_BEETLE, K_WISP, K_BOOM
};
#define KIND(c) ((c) & 017)
#define FALLING 020             /* a rock or a gem on its way down */
#define DIR_SHIFT 5             /* an enemy's heading (0 up, 1 right, 2 down, 3 left) */
#define DIR(c) (((c) >> DIR_SHIFT) & 3)
#define STAGE(c) (((c) >> DIR_SHIFT) & 3)   /* an explosion's stage (0-2) */
#define GEMS_AFTER 0200         /* an explosion that leaves gems */

extern unsigned char cave[CAVE_H][CAVE_W];

/* What the generator made, for the game */
struct cave_info {
    int miner_x, miner_y;
    int exit_x, exit_y;
    int gems;                   /* in the cave */
    int need;                   /* to open the exit */
    int time;                   /* seconds */
};
extern struct cave_info info;

extern int exit_open;
extern uint16_t miner_look;     /* the miner's character (facing, walking) */

void cave_make(int level);
void cave_draw(unsigned tick);  /* the cells that changed (tick: the animations) */
void cave_redraw(void);         /* all of them, at the next cave_draw */

#endif
