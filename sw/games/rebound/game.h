/* game.h - Rebound: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The field: the screen's rows 1-28 in sextants, 80 x 84 dots (row 0 the
   scoreboard, row 29 the bottom line). A dot (x, y) is in the cell
   (x / 2, y / 3). Its edges: the cells of row 0 and of columns 0 and 39 are
   the wall. */
#define FIELD_ROW 1
#define ROWS 28
#define COLS 40
#define W 80
#define H 84
#define LEFT 2                  /* the dots the ball may be in: LEFT-RIGHT, */
#define RIGHT 77                /* from TOP down */
#define TOP 3

/* The bricks: 19 a row, each two cells, in 8 rows from the field's row 3 */
#define BRICK_COLS 19
#define BRICK_ROWS 8
#define BRICK_ROW 3             /* the field's row of the first */
extern unsigned char bricks[BRICK_ROWS][BRICK_COLS];   /* 0 none, 1, 2 hits left */
extern int bricks_left;

/* The bat: BAT_W dots on the dot row BAT_Y, from bat_x (in 1/256 of a dot) */
#define BAT_W 10
#define BAT_Y 81
extern int bat_x;               /* its left dot, x 256 */

/* The ball, in 1/256 of a dot */
extern int ball_x, ball_y, ball_vx, ball_vy;
extern int served;              /* in play (else on the bat) */

/* The game */
extern int level;
extern unsigned long score;
extern int balls;
extern unsigned games;
extern unsigned lost;           /* balls lost */
extern unsigned broken;         /* bricks broken */
extern int speed;               /* the ball's, 256ths of the first level's */

/* field.c */
void field_make(int level);     /* the wall, the bricks of the level */
void field_draw(void);          /* all of it */
void bat_draw(void);            /* the bat's row */
void ball_draw(void);           /* where it was, where it is */
void serve(void);               /* the ball on the bat */
void launch(int dir);           /* the ball off the bat: -1 left, 1 right */
/* A frame of the ball: what happened, for the sound */
#define EV_BAT 01
#define EV_WALL 02
#define EV_BRICK 04
#define EV_CLINK 010
#define EV_LOST 020
unsigned ball_frame(void);
int brick_at(int x, int y);     /* the dot (x, y) is in a brick's cell */

/* pilot.c: the bat's move this frame, in 1/256 of a dot */
int pilot(void);
void pilot_reset(void);

#endif
