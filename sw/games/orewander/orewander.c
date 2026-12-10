/* orewander.c - Orewander: a rover on a world of 512 x 512 tiles, after its
 * ore, on the fuel it finds (docs/orewander.md). For the boards with a GPU:
 * the Tang Nano 20K and the Tang Primer 20K.
 *
 * The world's map (512 KB) lives in the extra memory (world.c); each frame
 * the GPU takes the part in view by DMA and draws it with TILEMAP on the page
 * not shown, the rover over it, then SHOW, WAITVBL and a FENCE with the
 * frame's number: the CPU waits for the last frame's FENCE before it queues
 * a new one. The text (the scoreboard) is the VGA's, over the picture.
 */
#include <updp11.h>
#include "game.h"

#ifndef FUEL
#define FUEL 400
#endif
#ifndef REFILL
#define REFILL 100              /* a can's fuel, less 4 for each can before it */
#endif

const signed char dir_x[4] = { 0, 1, 0, -1 }, dir_y[4] = { -1, 0, 1, 0 };
struct rover rover;
unsigned long score;
int ore;
int cans;
unsigned games;

#define TITLE_FRAMES 480        /* the title, 8 s */
#define OVER_FRAMES 300         /* OUT OF FUEL, 5 s */
#define LOW_FUEL 40

enum { S_TITLE, S_PLAY, S_OVER };
static int state;
static unsigned wait;
static unsigned long hi;
static unsigned tiles;          /* driven, all games */
static int cam_x, cam_y;
static int title_dx = 1, title_dy = 1;

/* ---------------------------------------------------------------- the text */

static void hex(int col, int row, long n, int digits, int colour)
{
    char s[9];
    s[digits] = 0;
    while (digits--) {
        s[digits] = "0123456789ABCDEF"[n & 15];
        n >>= 4;
    }
    tg_text(col, row, s, colour);
}

static void board(void)
{
    tg_text(0, 0, "SCORE", 7);
    tg_number(6, 0, score, 6, 15);
    tg_text(14, 0, "ORE", 7);
    tg_number(18, 0, (unsigned long)ore, 3, 11);
    tg_text(23, 0, "FUEL", 7);
    tg_number(28, 0, (unsigned long)(rover.fuel > 0 ? rover.fuel : 0), 3,
              rover.fuel < LOW_FUEL ? 12 : 14);
    tg_number(33, 0, (unsigned long)rover.x, 3, 15);       /* where it is */
    tg_text(36, 0, ",", 7);
    tg_number(37, 0, (unsigned long)rover.y, 3, 15);
}

/* ---------------------------------------------------------------- the moments */

static void title(void)
{
    tg_clear(' ');
    tg_centre(4, "O R E W A N D E R", 14);
    tg_centre(7, "A ROVER ON A WORLD OF 512 X 512", 15);
    tg_centre(9, "ITS MAP, 512 KB, LIVES IN THE", 7);
    tg_text(5, 10, "EXTRA MEMORY FROM", 7);
    hex(23, 10, world_base, 6, 15);
    tg_text(30, 10, "ON", 7);
    tg_centre(13, "ORE: POINTS    FUEL: 100 TILES", 15);
    tg_text(12, 21, "HIGH SCORE", 14);
    tg_number(23, 21, hi, 6, 14);
    tg_centre(24, "THE ROVER DRIVES ITSELF", 7);
    tg_centre(27, "ESC: BACK TO THE BASIC", 7);
    tg_music(TONE_TITLE, 1);
    state = S_TITLE;
    wait = TITLE_FRAMES;
    cam_x = WORLD * TILE / 2 - SCR_W;
    cam_y = WORLD * TILE / 2 - VIEW_H;
}

static void game_start(void)
{
    tg_music(0, 0);
    tg_clear(' ');
    rover.x = rover.y = WORLD / 2;
    rover.dir = UP;
    rover.step = 0;
    rover.moving = 0;
    rover.fuel = FUEL;
    score = 0;
    ore = cans = 0;
    pilot_reset();
    state = S_PLAY;
}

static void game_over(void)
{
    games++;
    if (score > hi)
        hi = score;
    tg_centre(14, "OUT OF FUEL", 12);
    tg_sound(TONE_EMPTY, 4);
    state = S_OVER;
    wait = OVER_FRAMES;
}

/* ---------------------------------------------------------------- the rover */

static int sandy(int t)
{
    return t == TILE_SAND || t == TILE_SAND2 || t == TILE_DUNE;
}

/* on a tile: what is there, and the next move */
static void arrive(void)
{
    int t = map_get(rover.x, rover.y);
    if (t == TILE_ORE) {
        ore++;
        score += 25;
        map_set(rover.x, rover.y, rover.dir & 1 ? TILE_TRACKH : TILE_TRACKV);
        tg_sound(TONE_ORE, 2);
    } else if (t == TILE_FUEL) {
        int refill = REFILL - 4 * cans;         /* (less in each: the end comes) */
        cans++;
        rover.fuel += refill < REFILL / 3 ? REFILL / 3 : refill;
        score += 5;
        map_set(rover.x, rover.y, rover.dir & 1 ? TILE_TRACKH : TILE_TRACKV);
        tg_sound(TONE_FUEL, 3);
    }
    if (rover.fuel <= 0) {
        game_over();
        return;
    }
    int d = pilot();
    if (d < 0)
        return;
    rover.dir = d;
    if (!passable(map_get(rover.x + dir_x[d], rover.y + dir_y[d]))) {
        tg_sound(TONE_BUMP, 1);
        return;
    }
    rover.moving = 1;
}

static void rover_frame(unsigned frame)
{
    if (!rover.moving) {
        arrive();
        return;
    }
    if (++rover.step < TILE)
        return;
    int t = map_get(rover.x, rover.y);          /* the tracks left behind */
    if (sandy(t))
        map_set(rover.x, rover.y, rover.dir & 1 ? TILE_TRACKH : TILE_TRACKV);
    rover.x += dir_x[rover.dir];
    rover.y += dir_y[rover.dir];
    rover.step = 0;
    rover.moving = 0;
    rover.fuel--;
    tiles++;
    if (rover.fuel < LOW_FUEL && frame % 4 == 0)
        tg_sound(TONE_LOW, 1);
    arrive();
}

static void camera(void)
{
    int px = rover.x * TILE + dir_x[rover.dir] * rover.step;
    int py = rover.y * TILE + dir_y[rover.dir] * rover.step;
    cam_x = px - SCR_W / 2 + TILE / 2;
    cam_y = py - VIEW_H / 2 + TILE / 2;
}

static void clamp_camera(void)
{
    if (cam_x < 0)
        cam_x = 0;
    if (cam_y < 0)
        cam_y = 0;
    if (cam_x > WORLD * TILE - SCR_W)
        cam_x = WORLD * TILE - SCR_W;
    if (cam_y > WORLD * TILE - VIEW_H)
        cam_y = WORLD * TILE - VIEW_H;
}

/* ---------------------------------------------------------------- a frame */

static void update(unsigned frame)
{
    tg_sound_tick();
    switch (state) {
    case S_TITLE:               /* the camera wanders over the world */
        cam_x += title_dx;
        cam_y += title_dy;
        if (frame % 240 == 0)
            title_dx = -title_dx;
        if (--wait == 0)
            game_start();
        break;
    case S_PLAY:
        rover_frame(frame);
        if (state == S_PLAY)
            camera();
        board();
        break;
    case S_OVER:
        if (--wait == 0) {
            tg_clear(' ');
            tg_centre(14, "LANDING ON A NEW WORLD", 15);
            world_make(0x2B1Fu + games * 0x3D7u);
            title();
        }
        break;
    }
    clamp_camera();
}

static void draw(int page_x)
{
    world_draw(page_x, cam_x, cam_y);
    if (state == S_TITLE) {             /* dark under the texts; the legend's tiles */
        gpu_fill(page_x + 16, 24, SCR_W - 32, 96, 0);
        gpu_fill(page_x + 16, 160, SCR_W - 32, 64, 0);
        gpu_blit(ART_SHEET_X + TILE_ORE * TILE, ART_SHEET_Y, page_x + 5 * 8 - 12, 13 * 8, 8, 8, 0);
        gpu_blit(ART_SHEET_X + TILE_FUEL * TILE, ART_SHEET_Y, page_x + 20 * 8 - 12, 13 * 8, 8, 8, 0);
        return;
    }
    static const short spr_x[4] = { SPR_ROVER_U_X, SPR_ROVER_R_X, SPR_ROVER_D_X, SPR_ROVER_L_X };
    static const short spr_y[4] = { SPR_ROVER_U_Y, SPR_ROVER_R_Y, SPR_ROVER_D_Y, SPR_ROVER_L_Y };
    int px = rover.x * TILE + dir_x[rover.dir] * rover.step - cam_x;
    int py = rover.y * TILE + dir_y[rover.dir] * rover.step - cam_y + VIEW_Y;
    gpu_blit(spr_x[rover.dir], spr_y[rover.dir], page_x + px, py, TILE, TILE, BL_TRANS);
    if (state == S_OVER)                /* dark under OUT OF FUEL */
        gpu_fill(page_x + 88, 13 * 8 - 4, 144, 32, 0);
}

int main(void)
{
    unsigned frame = 0, label = 0;
    int page = 1;
#ifdef DEBUG
    unsigned frm0;
#endif
    kb_break = 0;
    tg_clear(' ');
    gpu_palette(ART_PAL_FIRST, art_pal, ART_PAL_N);
    gpu_clip(0, 0, 2047, 1023);
    gpu_write(ART_SHEET_X, ART_SHEET_Y, ART_SHEET_W, ART_SHEET_H, art_sheet);
    gpu_fill(0, 0, 2 * SCR_W, SCR_H, 0);
    gpu_show(0, 0);
    GPU_DCTL = GPU_BMP | GPU_TXT | GPU_TRN;     /* the text over the picture */
    tg_centre(14, "LANDING", 15);
    int made = world_make(0x2B1Fu);
    if (made <= 0) {
        tg_centre(14, made ? "THE PROGRAM REACHES PAGE 5" : "NOT ENOUGH EXTRA MEMORY", 12);
        while (!kb_break)
            ;
        kb_break = 0;
        GPU_DCTL = GPU_TXT | GPU_TRN;
        tg_end();
        return 1;
    }
    title();
#ifdef DEBUG
    frm0 = VGA_FRM;
#endif
    for (;;) {
        for (unsigned n = tg_frame(); n--; ) {  /* every frame, even one missed */
            update(++frame);
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
        gpu_wait(label);                        /* the last frame drawn */
        draw(page * SCR_W);
        gpu_show(page * SCR_W, 0);
        gpu_waitvbl();
        gpu_fence(++label);
        page ^= 1;
        if (state != S_TITLE)
            tg_text(36, 29, frame & 32 ? "DEMO" : "    ", 14);
#ifdef DEBUG
        {                       /* the games, the ore and cans, the tiles driven,
                                   the frames dropped */
            tg_text(0, 29, "G", 14);
            tg_number(1, 29, games, 2, 14);
            tg_text(4, 29, "O", 14);
            tg_number(5, 29, (unsigned long)ore, 3, 14);
            tg_text(9, 29, "C", 14);
            tg_number(10, 29, (unsigned long)cans, 2, 14);
            tg_text(13, 29, "T", 14);
            tg_number(14, 29, tiles, 5, 14);
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(20, 29, "F", 14);
            tg_number(21, 29, (unsigned long)(d < 0 ? 0 : d), 4, 14);
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {          /* the screen held as it is, until Esc */
            tg_quiet();
            while (!kb_break)
                ;
            break;
        }
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    tg_quiet();
    GPU_DCTL = GPU_TXT | GPU_TRN;
    tg_end();
    return 0;
}
