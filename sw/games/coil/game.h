/* game.h - Coil: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The arena: 40 x 28 cells, on the screen's rows 1-28 (row 0 the scoreboard,
   row 29 the bottom line), its edge a wall. A cell is an index, y * AW + x. */
#define AW 40
#define AH 28
#define AROW 1
#define CELLS (AW * AH)

enum { K_EMPTY, K_WALL, K_BODY, K_FOOD };
extern unsigned char arena[CELLS];

/* Ways to go */
enum { UP, RIGHT, DOWN, LEFT };
extern const short step[4];     /* a way's change of the index */

/* The snake: a ring of its cells, the tail first */
#define RING 1024
struct snake {
    short cell[RING];
    unsigned tail;              /* the ring's index of the tail */
    unsigned len;
    unsigned grow;              /* moves left in which the tail stays */
    int dir;                    /* the way it went last */
    int alive;
};
extern struct snake snake;
#define HEAD (snake.cell[(snake.tail + snake.len - 1) & (RING - 1)])
#define START_LEN 4
#define GROW 3                  /* cells a meal adds */

extern int food;                /* its cell, or -1 */

/* The game */
extern int level;
extern unsigned long score;
extern int lives;
extern int eaten;               /* the meals of this level */
#define MEALS 10                /* meals to clear a level */
extern unsigned turn;           /* the level's turns */
extern unsigned deaths;
extern unsigned games;          /* the games played */

/* arena.c */
void arena_make(int level);     /* the walls, the snake at its start, a meal */
void arena_draw(void);          /* all of it */
void food_place(void);
/* One move the way dir: 0 if it crashed, 2 if it ate, else 1 */
int snake_move(int dir);

/* The autopilot (pilot.c): the way to go this turn */
int pilot(void);
void pilot_reset(void);
void pilot_fed(void);           /* a meal eaten */

#endif
