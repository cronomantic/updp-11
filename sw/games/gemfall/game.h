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
#define GEMS_AFTER 020          /* (an explosion) it leaves gems */
#define DIR_SHIFT 5             /* an enemy's heading (0 up, 1 right, 2 down, 3 left) */
#define DIR(c) (((c) >> DIR_SHIFT) & 3)
#define STAGE(c) (((c) >> DIR_SHIFT) & 3)   /* an explosion's stage (0-2) */
#define TICKBIT 0200            /* the parity of the turn the cell last moved in: a
                                   thing moved down or right is not moved again */

/* Ways to go (an enemy's heading too) */
enum { UP, RIGHT, DOWN, LEFT, STILL };
extern const signed char dir_x[5], dir_y[5];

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

/* The game */
extern int level;
extern unsigned long score;
extern int lives;
extern int got;                 /* the gems collected in this cave */
extern int time_left;           /* seconds */
extern unsigned turn;           /* the cave's turns (TURN_FRAMES each) */
#define TURN_FRAMES 7

/* The miner (miner.c) */
struct miner {
    int x, y;
    int alive;
    int out;                    /* through the exit */
    int face;                   /* LEFT or RIGHT */
    int push;                   /* turns pushing the same rock */
};
extern struct miner miner;
void miner_start(void);
void miner_move(int dir);       /* one turn's move */
void miner_die(void);

/* The cave's things (physics.c) */
void physics_turn(void);
void physics_box(int x0, int y0, int x1, int y1);
void explode(int x, int y, int gems);
extern unsigned char turn_bit;
enum { DIE_ROCK, DIE_ENEMY, DIE_TIME };
/* What happened in the turn, for the sound */
#define EV_GEM 01               /* a gem collected */
#define EV_ROCK 02              /* a rock landed */
#define EV_CLINK 04             /* a gem landed */
#define EV_BOOM 010             /* an explosion */
#define EV_EXIT 020             /* the exit opened */
extern unsigned events;
extern int cause;               /* why the next explosion goes off */
extern unsigned deaths[3];      /* the miner's, by cause */

/* The autopilot (pilot.c): where the miner goes this turn */
int pilot(void);
void pilot_reset(void);

void cave_make(int level);
void cave_draw(unsigned tick);  /* the cells that changed (tick: the animations) */
void cave_redraw(void);         /* all of them, at the next cave_draw */

#endif
