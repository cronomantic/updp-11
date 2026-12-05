/* textgame.h - what the text-screen games share (sw/games/common)
 *
 * Games on the text screen every board has (40 x 30 cells, 16 colours, 64
 * user-defined characters C0-FF; docs/soc.md section 8.6) and its square-wave
 * voice (section 8.8): the same executable runs on the Xyloni and the Tang
 * Nano 9K and 20K. A colour here is ink | paper << 4, as the screen's high byte.
 */
#ifndef TEXTGAME_H
#define TEXTGAME_H

#include <stdint.h>
#include <updp11_soc.h>

#define TG_COLS 40
#define TG_ROWS 30

#define TG_CELL(col, row) ((&VGA_SCREEN)[(row) * TG_COLS + (col)])
#define TG_COLOUR(ink, paper) ((ink) | (paper) << 4)

/* the user-defined characters: n of them (8 bytes each) from code C0 on */
void tg_chars(const unsigned char *rows, int n);
/* character code's rows from those 8 bytes (to animate it) */
void tg_char(int code, const unsigned char *rows);
/* the ROM's characters back, the screen cleared */
void tg_end(void);

/* the next frame (60 a second): the frames that went by since the last call
   (1, or more if a frame was missed) */
unsigned tg_frame(void);

/* the screen */
void tg_clear(uint16_t cell);
void tg_fill(int col, int row, int w, int h, uint16_t cell);
void tg_text(int col, int row, const char *s, int colour);
void tg_centre(int row, const char *s, int colour);
void tg_number(int col, int row, unsigned long n, int digits, int colour);

/* The square-wave voice. A tone is steps of three words, FRQ, VOL (0-15) and
   frames, ending in a step of 0 frames (tools/pixart.py's "tone"). The music
   goes on under an effect, which covers it while it lasts; an effect cuts
   one of the same or lower priority short, not one of higher. */
void tg_music(const uint16_t *tune, int loop);  /* 0: none */
void tg_sound(const uint16_t *tone, int priority);
void tg_sound_tick(void);                       /* every frame */
void tg_quiet(void);                            /* silence, the music too */
int tg_music_on(void);                          /* the music still playing */

/* a 16-bit xorshift: never 0 (seed it with something else) */
unsigned tg_rnd(void);
void tg_seed(unsigned s);
unsigned tg_rnd_state(void);

#endif
