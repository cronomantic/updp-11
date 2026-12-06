/* game.h - Salvo: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The field: the screen's rows 1-28 in the ROM's sextants (codes C0-FF: six
   dots a cell, 2 across and 3 down: bit 0 top left, 1 top right, 2 middle
   left, 3 middle right, 4 bottom left, 5 bottom right), 80 x 84 dots; row 0
   the scoreboard, row 29 the bottom line */
#define FIELD_ROW 1
#define ROWS 28
#define COLS 40
#define W 80
#define H 84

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
void field_lost(int row);               /* a row written over (a banner): drawn again in full */
void stars_make(void);                  /* a few stars high in the sky */

/* The terrain (terrain.c) */
extern int pad_x[2], pad_y[2];          /* the tanks' flat places: left dot, top */
void terrain_make(unsigned seed);
int surface(int x);                     /* the top dot of the ground at column x (H: none) */

/* Angles in degrees (0 right, 90 up, 180 left); sines and cosines in 1/256 */
int sin256(int deg);
int cos256(int deg);

/* The tanks (tanks.c): 6 x 3 dots, a barrel of 4 from the turret */
#define TANK_W 6
#define TANK_H 3
struct tank {
    int x, y;                   /* the body's top left dot */
    int angle, power;           /* degrees; 0-100 */
    int ink;
    int health;                 /* 0-100 */
    int alive;
    int fall;                   /* dots fallen since it stood */
};
extern struct tank tanks[2];
void tanks_place(void);                 /* on their flat places */
void tanks_draw(void);                  /* (over the ground) */
int tanks_fall(void);                   /* a dot down where nothing holds them: 1 if any moved */
void tanks_landed(void);                /* the falls' damage, once they stand */
void tank_hurt(struct tank *t, int points);
enum { HURT_ENEMY, HURT_OWN, HURT_FALL, HURT_WRECK };
extern int hurt_by;                     /* who does the next damage */
extern unsigned hurt[4];                /* (with DEBUG) the damage done, by whom */
int tank_hit(const struct tank *t, int x, int y);   /* is the dot on the tank? */
void barrel_end(const struct tank *t, int *x, int *y);  /* where the shell leaves (1/256 dots) */

/* The shell (shell.c) */
#define GRAVITY 10              /* 1/256 dot a frame, each frame */
extern int wind;                /* 1/256 dot a frame, each frame (+ right) */
enum { FLYING, LANDED, LOST };
void shell_fire(const struct tank *t);
void shell_launch(long x, long y, int vx, int vy);   /* (1/256 dot, and a frame) */
int shell_frame(void);                  /* FLYING, LANDED (where: shell_x, shell_y) or LOST */
extern int shell_x, shell_y;            /* (dots) */
void shell_draw(void);

/* The explosion: a crater, a ring; then the ground that hangs falls */
#define BLAST 5                         /* its radius in dots */
void blast_start(int x, int y, int r);   /* r: its radius in dots */
int blast_damage(int x, int y, int r, int direct);  /* to the tanks; 1 if one was hit */
int blast_frame(void);                  /* 1 while it goes on */
void blast_draw(void);
int ground_settle(void);                /* a dot down where it hangs: 1 if any moved */

/* The gunners (gunner.c) */
void gunner_round(void);
void gunner_aim(int k, int *angle, int *power);
void gunner_saw(int k, int x, int y, int lost);

#endif
