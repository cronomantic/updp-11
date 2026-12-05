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
    text_clear();
    text_at(15, 0, "STARDRIFT", 15);
}

unsigned frame = 1;

int main(void)
{
    input_t in;

    setup();
    player_init();
    enemies_init();
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif
    gpu_fence(0);
    while (GPU_FENCE != 0)
        ;
    music_on(1);
    for (;;) {
        int py = (frame & 1) * SCR_H;

        stars_move();
        terrain_scroll(1);
        pilot(&in);
        player_update(&in);
        enemies_update();
        music_tick();

        gpu_wait(frame - 1);
        gpu_clip(0, py, SCR_W - 1, py + SCR_H - 1);
        stars_draw(py);
        terrain_draw(py);
        enemies_draw(py);
        player_draw(py);
        gpu_show(0, py);
        gpu_waitvbl();
        gpu_fence(frame);
        frame++;
#ifdef DEBUG
        {                       /* the score, the deaths and the level, at the bottom */
            static char b[] = "000000 D000 L00";
            unsigned long s = score;
            unsigned v = player.deaths;
            for (int k = 5; k >= 0; k--, s /= 10)
                b[k] = '0' + (int)(s % 10);
            for (int k = 10; k > 7; k--, v /= 10)
                b[k] = '0' + v % 10;
            b[13] = '0' + level / 10 % 10;
            b[14] = '0' + level % 10;
            text_at(0, 29, b, 14);
            static char w[] = "R00 E00 B00";
            for (int k = 0; k < 3; k++) {
                w[k * 4 + 1] = '0' + player.why[k] / 10 % 10;
                w[k * 4 + 2] = '0' + player.why[k] % 10;
            }
            text_at(20, 29, w, 14);
            static char f[] = "F0000";              /* frames dropped */
            int d2 = (int)(VGA_FRM - frm0 - frame);
            unsigned v2 = d2 < 0 ? 0 : d2;
            for (int k = 4; k > 0; k--, v2 /= 10)
                f[k] = '0' + v2 % 10;
            text_at(34, 29, f, 14);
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
