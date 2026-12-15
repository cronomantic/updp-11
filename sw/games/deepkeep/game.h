/* game.h - Deepkeep: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "art.h"

/* The map: 40 x 27 cells on the screen's rows 1-27 (row 0 the status, rows
   28-29 the messages) */
#define MAP_W 40
#define MAP_H 27
#define MAP_ROW 1

enum { T_ROCK, T_WALL, T_FLOOR, T_CORR, T_DOOR, T_STAIRS };
extern unsigned char map[MAP_H][MAP_W];

/* What the hero sees: bit 0 seen once (remembered), bit 1 lit now */
#define SEEN 1
#define LIT 2
extern unsigned char sight[MAP_H][MAP_W];

#define ROOMS 9
struct room { int x0, y0, x1, y1; };    /* its walls */
extern struct room rooms[ROOMS];
extern int nrooms;
extern int start_x, start_y;

int walkable(int x, int y);
int room_of(int x, int y);              /* the room (walls too) at a cell, or -1 */
void floor_make(int depth, unsigned game);
void fog_update(int hx, int hy);        /* what the hero at hx, hy sees */
void fog_clear_all(int lit);            /* everything seen (and lit, if lit) */

/* What stands on a cell, drawn over it when lit: its screen word, or 0 */
uint16_t thing_at(int x, int y);
void map_draw(void);
void map_redraw(void);

/* The hero (hero.c) */
enum { UP, RIGHT, DOWN, LEFT, STILL };
extern const signed char dir_x[5], dir_y[5];
struct hero {
    int x, y;
    int hp, max_hp;
    int atk, def;
    int level, xp;
    unsigned gold;
    int depth;
    int alive;
    int step;                   /* (the drawing) its walking frame */
    int potions;
    int killer;                 /* what killed him (a monster's kind) */
};
extern struct hero hero;
void hero_start(void);
void hero_move(int dir);                /* a turn's move (or DRINK) */
#define DRINK 5
int xp_next(void);                      /* the experience for the next level */
void level_up(void);                    /* his experience may have reached it */
void floor_enter(void);                 /* the hero on a new floor (hero.depth) */
extern unsigned game_no;                /* the games played: each its own floors */
extern int deepest;                     /* (with DEBUG) the deepest floor reached */
extern unsigned depths;                 /* (with DEBUG) the floors the games ended on, summed */

/* Monsters and things (monsters.c) */
enum { M_RAT, M_BAT, M_GOBLIN, M_SKELETON, M_SLIME, M_OGRE, KINDS };
struct kind {
    const char *name;
    unsigned char ch, ink;
    unsigned char hp, atk, def, xp, depth;
};
extern const struct kind kinds[KINDS];
#define MONSTERS 14
struct monster { int x, y, kind, hp, awake, alive; };
extern struct monster monsters[MONSTERS];
enum { I_POTION, I_GOLD, I_SWORD, I_ARMOUR, I_SCROLL };
#define ITEMS 6
struct item { int x, y, kind, alive; };
extern struct item items[ITEMS];
void monsters_place(void);              /* on a new floor */
struct monster *monster_at(int x, int y);
struct item *item_at(int x, int y);
void hero_attacks(struct monster *m);
void hero_picks(struct item *it);
void monsters_turn(void);
int monster_atk(const struct monster *m);   /* as deep as it is */
int monster_def(const struct monster *m);

/* What happened in the turn, for the sound */
#define EV_MISS 01
#define EV_HIT 02
#define EV_HURT 04
#define EV_PICK 010
#define EV_DRINK 020
#define EV_KILL 040
#define EV_DOWN 0100
#define EV_LEVEL 0200
#define EV_DEATH 0400
extern unsigned events;

/* The messages (messages.c): the last two at the bottom */
void msg(const char *s);
void msg_num(const char *a, int n, const char *b);
void msg_clear(void);                   /* (none kept; the rows as they are) */

/* The autopilot (pilot.c) */
int pilot(void);

#endif
