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

#define CHAR_HIKER (lanes[LANES - 1].base + 6)    /* its 4 characters, after the lanes' */

/* Where the hiker can be: 0 the pavement, 1-4 the road (up), 5 the bank,
   6-9 the river (up), 10 the docks */
#define SLOTS 11
#define SLOT_BANK 5
#define SLOT_DOCKS 10
int slot_row(int slot);                 /* its top row */
struct lane *slot_lane(int slot);       /* its lane (0: none) */
int lane_hits(const struct lane *l, unsigned t, int x0, int x1);  /* a thing in dots x0..x1-1 */
int lane_carries(const struct lane *l, unsigned t, int x);       /* something to stand on at x */
int lane_step(const struct lane *l, unsigned t);                  /* its dots from t - 1 to t */

#define BAYS 5
extern const unsigned char bay_x[BAYS];
extern unsigned char bay_full[BAYS];
void bays_draw(void);

void lanes_level(int level, unsigned game);  /* the lanes of that level (of that game) */
void lanes_draw(unsigned t);            /* as they are at the level's frame t */
int lane_x(const struct lane *l, unsigned t);   /* its dot (0-319) at frame t */
int lane_frame(const struct lane *l, unsigned t); /* (turtles) 0 up, 1 half under, 2 under */
void scene_draw(void);                  /* what does not move */

/* The hiker (hiker.c) */
#define HOP_FRAMES 8            /* between hops */
enum { UP, RIGHT, DOWN, LEFT, STILL };
enum { DIE_ROAD, DIE_WATER, DIE_EDGE, DIE_HEDGE, DIE_TIME };
struct hiker {
    int slot, x;                /* x: its left dot (0-312) */
    int alive;
    int wait;                   /* frames to the next hop */
    int best;                   /* the highest slot of this crossing */
    int home;                   /* it reached a bay */
    int step;                   /* (the drawing) its walking frame */
    int cause;                  /* how it died */
    int hidden;                 /* not drawn (the title, the game's end) */
};
/* What happened in the frame, for the sound */
#define EV_HOP 01
#define EV_SQUASH 02
#define EV_SPLASH 04
#define EV_HOME 010
extern unsigned events;
extern struct hiker hiker;
extern unsigned deaths[5];
extern unsigned long score;
extern int level;
void hiker_start(void);
void hiker_frame(unsigned t, int move);     /* a frame of it: a move when it can hop */
void hiker_die(int cause);
void hiker_undraw(void);                    /* the cells under it back */
void hiker_draw(void);

/* The driver (pilot.c) */
int pilot(unsigned t);
void pilot_reset(void);

#endif
