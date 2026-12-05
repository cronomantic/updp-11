/* game.h - Crosstide: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The screen's rows */
#define ROW_BOARD 0             /* the scoreboard */
#define ROW_TIME 1              /* the time bar */
#define ROW_DOCKS 2             /* the hedge and its bays (2 rows) */
#define ROW_RIVER 4             /* 4 lanes of 2 rows */
#define ROW_BANK 12             /* 2 rows */
#define ROW_ROAD 14             /* 4 lanes of 2 rows */
#define ROW_PAVE 22             /* where the hiker starts (2 rows) */
#define ROW_GROUND 24           /* to the bottom */

#define RING 320                /* a lane goes round in 320 dots (40 cells) */
#define LANES 8

/* A lane: its things all alike, all moving together */
struct lane {
    int row;                    /* the top of its two rows */
    int paper, ink;
    const unsigned char *bits;  /* the thing (16 rows of w bytes) */
    int w;                      /* its bytes a row */
    int length;                 /* a long thing (its middle unshifted): its cells; 0: not */
    int n;
    unsigned char at[8];        /* where its things are, in cells of the ring */
    long speed;                 /* 1/256 dot a frame: + to the right, - to the left */
    long start;                 /* 1/256 dot, at the level's frame 0 */
    int dives;                  /* (turtles) they go under now and then */
    int base;                   /* its first character */
    int shown_c, shown_s, shown_frame;  /* what the screen and its characters have */
};
extern struct lane lanes[LANES];

void lanes_level(int level);            /* the lanes of that level */
void lanes_draw(unsigned t);            /* as they are at the level's frame t */
int lane_x(const struct lane *l, unsigned t);   /* its dot (0-319) at frame t */
int lane_frame(const struct lane *l, unsigned t); /* (turtles) 0 up, 1-2 going under, 3 under */
void scene_draw(void);                  /* what does not move */

#endif
