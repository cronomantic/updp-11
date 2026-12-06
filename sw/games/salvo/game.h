/* game.h - Salvo: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The field: the screen's rows 1-29 in the ROM's sextants (codes C0-FF: six
   dots a cell, 2 across and 3 down: bit 0 top left, 1 top right, 2 middle
   left, 3 middle right, 4 bottom left, 5 bottom right), 80 x 87 dots */
#define FIELD_ROW 1
#define ROWS 29
#define COLS 40
#define W 80
#define H 87

#define SKY 0                   /* the sky's colour */
#define GRASS 2                 /* the ground's top cells */
#define EARTH 6                 /* the ground's cells under them */

/* The ground (a cell's dots), what is drawn over it (its dots and ink), the stars */
extern unsigned char ground[ROWS][COLS];
int ground_at(int x, int y);            /* a dot of ground? (0 outside) */
void ground_set(int x, int y, int on);
void over_dot(int x, int y, int ink);   /* a dot over everything, this frame */
void over_clear(void);                  /* the dots over it gone */
void field_dirty(int row);              /* a row to draw again */
void field_draw(void);                  /* the rows that changed */
void field_redraw(void);                /* all of them, next field_draw */

/* The terrain (terrain.c) */
extern int pad_x[2], pad_y[2];          /* the tanks' flat places: left dot, top */
void terrain_make(unsigned seed);
int surface(int x);                     /* the top dot of the ground at column x (H: none) */

#endif
