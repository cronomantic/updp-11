/* game.h - Stardrift: what the parts share */
#ifndef GAME_H
#define GAME_H

#include "gpu.h"
#include "art.h"

/* The VRAM (2048 x 1024, docs/gpu.md section 1):
 *   (0, 0)     pages 0 and 1, 320 x 240 each, one under the other: one is
 *              drawn while the other is shown
 *   (320, 0)   the far stars, 640 x 240: twice the same 320 columns, so that
 *              any 320 of them are a whole screen
 *   (1024, 0)  the sheet of tiles and sprites (art.txt, ART_SHEET_X/Y)
 *   (1280, 0)  the terrain's map: 128 columns of 30 entries (TERR_COLS twice)
 *   rows 960-1023: the sounds' samples (docs/audio.md) */
#define SCR_W     320
#define SCR_H     240
#define STARS_X   320
#define MAP_X     1280
#define MAP_Y     0

/* The terrain: columns of 8 pixels, TERR_COLS in a ring; the ceiling and the
 * ground are 1 to TERR_MAX tiles high */
#define TERR_COLS 64
#define TERR_ROWS 30
#define TERR_MAX  7

void terrain_init(void);
void terrain_scroll(int px);
void terrain_draw(int py);
int terrain_ceil(int x);
int terrain_floor(int x);
int terrain_hit(int x0, int y0, int x1, int y1);
int terrain_align(int x);
int terrain_flat(int x, int w, int ceil);

/* What moves the ship: from the autopilot (pilot.c) or a player */
typedef struct {
    int dx, dy;                 /* -1, 0 or 1 */
    int fire;
} input_t;

/* The ship (player.c): its place is its sprite's top left corner */
#define SHIP_SPEED 2
#define SHOTS      6
#define SHOT_SPEED 6

typedef struct {
    int x, y;
    int cool;                   /* frames until it can fire again */
    int flash;                  /* frames it blinks, and nothing hurts it */
    int dead;                   /* frames until it comes back (0: it flies) */
    int lives;
    unsigned deaths;
    unsigned why[3];            /* deaths by cause (DIE_...) */
} player_t;

enum { DIE_ROCK, DIE_ENEMY, DIE_BULLET };

/* The part of the ship that counts for a hit, from its top left corner */
#define HIT_X0 2
#define HIT_Y0 3
#define HIT_X1 21
#define HIT_Y1 8

typedef struct {
    int x, y, on;
} shot_t;

extern player_t player;
extern shot_t shots[SHOTS];

void player_init(void);
void player_update(const input_t *in);
void player_draw(int py);
void player_die(int cause);
void pilot(input_t *in);

/* The enemies (enemy.c) */
#define ENEMIES 12
#define BULLETS 12
#define BOOMS   12

enum { E_DART, E_WAVER, E_SWOOP, E_TURRET };

typedef struct {
    int on, type;
    int x, y;                   /* the sprite's top left corner */
    int w, h;
    int base;                   /* the waver's middle */
    unsigned t;                 /* frames since it came */
    int hp, cool;
    int ceil;                   /* a turret on the ceiling */
} enemy_t;

typedef struct {
    int on;
    int x, y;                   /* in sixteenths of a pixel: its top left corner */
    int vx, vy;                 /* sixteenths of a pixel a frame */
} bullet_t;

extern const signed char sine[64];   /* amplitude 20 */
extern enemy_t enemies[ENEMIES];
extern bullet_t bullets[BULLETS];
extern unsigned long score;
extern int level;

void enemies_init(void);
void enemies_update(void);
void enemies_draw(int py);
void boom(int x, int y);

/* The sound (sfx.c): an effect, from x of the screen */
enum { SFX_LASER, SFX_EFIRE, SFX_TICK, SFX_BOOM, SFX_BLAST, SFX_LEVEL };

void sfx_init(void);
void sfx(int what, int x);
void sfx_stop(void);
void music_on(int on);
void music_tick(void);

extern unsigned frame;          /* the frame being made (stardrift.c) */
unsigned rnd(void);

#endif
