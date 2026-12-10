/* ui.h - what the native utilities share (sw/utils/common, docs/utils.md)
 *
 * The text screen every board has (40 x 30 cells, the colour in the high
 * byte: ink | paper << 4), the keys of libsys's keyboard (Esc through
 * kb_break), a line editor, numbers in decimal, octal and hexadecimal, and
 * a window on the physical memory through page 5 (120000-137777).
 */
#ifndef UI_H
#define UI_H

#include <stdint.h>
#include <updp11.h>

#define UI_COLS 40
#define UI_ROWS 30
#define UI_CELL(col, row) ((&VGA_SCREEN)[(row) * UI_COLS + (col)])
#define UI_COLOUR(ink, paper) ((ink) | (paper) << 4)

/* the colours of every utility: the BASIC's white on blue, the bars, the
   selected line, warnings */
#define UI_TEXT  UI_COLOUR(15, 1)
#define UI_BAR   UI_COLOUR(0, 3)
#define UI_SEL   UI_COLOUR(1, 15)
#define UI_DIM   UI_COLOUR(11, 1)
#define UI_WARN  UI_COLOUR(14, 4)
#define UI_GOOD  UI_COLOUR(10, 1)

/* the keys (libsys's codes, docs/firmware.md section 2) */
#define K_UP     1
#define K_DOWN   2
#define K_LEFT   3
#define K_RIGHT  4
#define K_HOME   5
#define K_BS     8
#define K_TAB    9
#define K_DEL    013
#define K_CLR    014
#define K_ENTER  015
#define K_ESC    033             /* (Esc or Ctrl+C: kb_break) */

void ui_clear(int colour);
void ui_fill(int col, int row, int w, int colour);      /* w spaces */
void ui_text(int col, int row, const char *s, int colour);
void ui_bar(int row, const char *s);                    /* a whole row, UI_BAR */
void ui_char(int col, int row, int c, int colour);

/* numbers into s (returns s): unsigned in decimal (at least digits, with
   spaces), octal and hexadecimal (exactly digits, with zeros) */
char *ui_dec(char *s, unsigned long n, int digits);
char *ui_oct(char *s, unsigned long n, int digits);
char *ui_hex(char *s, unsigned long n, int digits);

int ui_key(void);                /* waits for a key; Esc is K_ESC */
int ui_poll(void);               /* a key, K_ESC, or -1 if there is none */
int ui_upper(int c);

/* edits buf (up to max characters, shown in w cells from col, row; it
   starts with buf's text) until Enter -> its length, or -1 with Esc. upper:
   letters in upper case. */
int ui_input(int col, int row, int w, char *buf, int max, int upper);

/* a question on row: Y or N (Esc is N) -> 1 for yes */
int ui_yes(int row, const char *question);

/* physical memory: frame (8 KB, 0 up to MAP_NFR - 1) on page 5, and back to
   the program's own frame (libsys's xm_off: its file calls do it too) */
#define UI_WIN ((volatile unsigned char *)0120000)
void ui_map(unsigned frame);
void ui_unmap(void);
unsigned ui_frames(void);        /* the RAM's frames (MAP_NFR) */
unsigned ui_own_frame(void);     /* the program's frame 0 (its page 0) */

#endif
