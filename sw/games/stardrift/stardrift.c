/* stardrift.c - Stardrift, a side-scrolling shooter for the uPDP-11's GPU and
 * sound by samples (the Tang Nano 20K): the main loop.
 *
 * Each frame is drawn on the page not shown, by commands to the GPU's queue,
 * and ends with SHOW (that page from the next frame), WAITVBL and a FENCE
 * with the frame's number: the queue holds the next frame's drawing until
 * the old page is no longer on the screen, and the CPU waits for the last
 * frame's FENCE before it queues a new one.
 *
 * Built with -DFRAMES=n, it ends after n frames (the tests).
 */
#include "game.h"

static unsigned rng = 0xACE1;

/* A 16-bit xorshift (7, 9, 8): every value but 0, then again */
unsigned rnd(void)
{
    rng ^= rng << 7;
    rng ^= rng >> 9;
    rng ^= rng << 8;
    return rng;
}

/* ---------------------------------------------------------------- stars */

#define NEAR 24                 /* the near stars, drawn one by one */

static int near_x[NEAR], near_y[NEAR], near_v[NEAR];
static unsigned far_x;          /* the far stars' column (0-319) */
static unsigned far_step;

static void stars_init(void)
{
    gpu_clip(0, 0, 2047, 1023);
    gpu_fill(STARS_X, 0, 2 * SCR_W, SCR_H, 0);
    for (int i = 0; i < 160; i++) {
        int x = rnd() % SCR_W, y = rnd() % SCR_H;
        int c = rnd() % 4 ? COL_STAR1 : COL_STAR2;
        gpu_pset(STARS_X + x, y, c);
        gpu_pset(STARS_X + SCR_W + x, y, c);
    }
    for (int i = 0; i < NEAR; i++) {
        near_x[i] = rnd() % SCR_W;
        near_y[i] = rnd() % SCR_H;
        near_v[i] = 2 + rnd() % 3;
    }
}

static void stars_move(void)
{
    if (++far_step == 4) {          /* a pixel every 4 frames */
        far_step = 0;
        if (++far_x == SCR_W)
            far_x = 0;
    }
    for (int i = 0; i < NEAR; i++) {
        near_x[i] -= near_v[i];
        if (near_x[i] < 0) {
            near_x[i] += SCR_W;
            near_y[i] = rnd() % SCR_H;
        }
    }
}

/* The far stars are the page's background: they cover all of it */
static void stars_draw(int py)
{
    gpu_blit(STARS_X + far_x, 0, 0, py, SCR_W, SCR_H, 0);
    for (int i = 0; i < NEAR; i++)
        gpu_pset(near_x[i], py + near_y[i], near_v[i] == 4 ? COL_STAR4 : COL_STAR3);
}

/* ------------------------------------------------------------- the text */

/* n in d digits, with leading zeros */
static void number(int col, int row, unsigned long n, int d, int colour)
{
    char b[8];
    b[d] = 0;
    while (d--) {
        b[d] = '0' + (int)(n % 10);
        n /= 10;
    }
    text_at(col, row, b, colour);
}

static void centre(int row, const char *s, int colour)
{
    int n = 0;
    while (s[n])
        n++;
    text_at((VGA_COLS - n) / 2, row, s, colour);
}

static unsigned long hi_score;

/* The scoreboard, on the top row */
static void board(void)
{
    text_at(0, 0, "SCORE", 11);
    number(6, 0, score, 6, 15);
    text_at(16, 0, "HI", 11);
    number(19, 0, hi_score, 6, 15);
    text_at(31, 0, "SHIPS", 11);
    number(37, 0, player.lives, 1, 15);
}

/* ------------------------------------------------------------ the title */

static const char logo[] = "STARDRIFT";
#define LOGO_W  24                  /* a letter and the room after it */
#define LOGO_Y  56

static void logo_draw(int py)
{
    int x = (SCR_W - (int)(sizeof logo - 1) * LOGO_W) / 2;
    for (const char *p = logo; *p; p++, x += LOGO_W) {
        int sx, sy;
        switch (*p) {
        case 'S': sx = SPR_LOGO_S_X; sy = SPR_LOGO_S_Y; break;
        case 'T': sx = SPR_LOGO_T_X; sy = SPR_LOGO_T_Y; break;
        case 'A': sx = SPR_LOGO_A_X; sy = SPR_LOGO_A_Y; break;
        case 'R': sx = SPR_LOGO_R_X; sy = SPR_LOGO_R_Y; break;
        case 'D': sx = SPR_LOGO_D_X; sy = SPR_LOGO_D_Y; break;
        case 'I': sx = SPR_LOGO_I_X; sy = SPR_LOGO_I_Y; break;
        default:  sx = SPR_LOGO_F_X; sy = SPR_LOGO_F_Y; break;
        }
        gpu_blit(sx, sy, x, py + LOGO_Y, SPR_LOGO_S_W, SPR_LOGO_S_H, BL_TRANS);
    }
}

/* ------------------------------------------------------------- the game */

/* The demonstration goes round: the title, a game played by the autopilot,
 * its end, the title again */
enum { S_TITLE, S_PLAY, S_OVER };

#define TITLE_FRAMES 420
#define OVER_FRAMES  300

static int state, timer;
unsigned games;                     /* games played (the tests) */

static void to_title(void)
{
    state = S_TITLE;
    timer = TITLE_FRAMES;
    enemies_init();
    text_clear();
    centre(14, "A SIDE-SCROLLING SHOOTER", 11);
    centre(16, "FOR THE uPDP-11", 11);
    text_at(13, 20, "HIGH SCORE", 14);
    number(24, 20, hi_score, 6, 15);
    centre(27, "ESC: BACK TO THE BASIC", 7);
    music_on(1);
}

static void to_play(void)
{
    state = S_PLAY;
    player_init();
    enemies_init();
    text_clear();
}

static void to_over(void)
{
    static const char jingle[] = "T100 O3 L4 V3 MN E D C < B2 >";
    state = S_OVER;
    timer = OVER_FRAMES;
    games++;
    if (score > hi_score)
        hi_score = score;
    music_on(0);
    snd_play(jingle, sizeof jingle - 1);
    centre(14, "GAME OVER", 12);
    board();
}

/* One frame of the state's logic */
static void update(void)
{
    input_t in;
    switch (state) {
    case S_TITLE:
        if (--timer == 0)
            to_play();
        break;
    case S_PLAY:
        pilot(&in);
        player_update(&in);
        enemies_update();
        if (player.lives == 0 && player.dead == 1)
            to_over();
        break;
    case S_OVER:
        enemies_update();
        if (--timer == 0)
            to_title();
        break;
    }
    music_tick();
}

static void draw(int py)
{
    stars_draw(py);
    terrain_draw(py);
    if (state == S_TITLE) {
        logo_draw(py);
        return;
    }
    enemies_draw(py);
    player_draw(py);
}

/* The text that changes from frame to frame */
static void texts(void)
{
    if (state == S_PLAY) {
        board();
        text_at(18, 29, frame & 32 ? "DEMO" : "    ", 14);
    }
}

/* ----------------------------------------------------------------- main */

static void setup(void)
{
    kb_break = 0;
    gpu_palette(ART_PAL_FIRST, art_pal, ART_PAL_N);
    gpu_clip(0, 0, 2047, 1023);
    gpu_write(ART_SHEET_X, ART_SHEET_Y, ART_SHEET_W, ART_SHEET_H, art_sheet);
    gpu_fill(0, 0, SCR_W, 2 * SCR_H, 0);
    stars_init();
    terrain_init();
    sfx_init();
    gpu_show(0, 0);
    GPU_DCTL = GPU_BMP | GPU_TXT | GPU_TRN;     /* the text over the picture, its
                                                   background 0 transparent */
}

unsigned frame = 1;

int main(void)
{
    setup();
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif
    gpu_fence(0);
    while (GPU_FENCE != 0)
        ;
    to_title();
    for (;;) {
        int py = (frame & 1) * SCR_H;

        stars_move();
        terrain_scroll(1);
        update();

        gpu_wait(frame - 1);
        gpu_clip(0, py, SCR_W - 1, py + SCR_H - 1);
        draw(py);
        gpu_show(0, py);
        gpu_waitvbl();
        gpu_fence(frame);
        frame++;
        texts();
#ifdef DEBUG
        {                       /* the games, the deaths by cause, the level, the frames dropped */
            text_at(0, 28, "G", 14);
            number(1, 28, games, 2, 14);
            text_at(5, 28, "R", 14);
            number(6, 28, player.why[DIE_ROCK], 2, 14);
            text_at(9, 28, "E", 14);
            number(10, 28, player.why[DIE_ENEMY], 2, 14);
            text_at(13, 28, "B", 14);
            number(14, 28, player.why[DIE_BULLET], 2, 14);
            text_at(17, 28, "L", 14);
            number(18, 28, level < 0 ? 0 : level, 2, 14);
            int d2 = (int)(VGA_FRM - frm0 - frame);
            text_at(22, 28, "F", 14);
            number(23, 28, d2 < 0 ? 0 : d2, 4, 14);
        }
#endif
#ifdef FRAMES
        if (frame > FRAMES)
            break;
#endif
        if (kb_break)
            break;
    }
    gpu_wait(frame - 1);
    sfx_stop();
    kb_break = 0;
    GPU_DCTL = GPU_TXT | GPU_TRN;               /* the screen as after a reset */
    text_clear();
    return 0;
}
