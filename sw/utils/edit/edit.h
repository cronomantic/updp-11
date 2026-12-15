/* edit.h - Edit: what edit.c gives to the assembler joined to it (../asm/build.c),
 * when it is built as Asm (-D ASM: the order B of the menu)
 */
#ifndef EDIT_H
#define EDIT_H

/* the keys (keys.s), besides ui.h's */
#define K_END  0401
#define K_PGUP 0402
#define K_PGDN 0403
#define K_CTRL 01000            /* + a key's code: with Ctrl */
#define K_MENU 0404             /* Esc: not K_ESC, which is also the code of a letter */

#define MSG_ROW 29              /* the bottom row */

void keys_on(void);                             /* keys.s: from the start, after k_init */
extern int doc_dev;             /* the device of the file being edited */

int key(void);                                  /* waits for one */
void let_go(void);                              /* waits for the keys to be up (2 s at most) */
void message(const char *s, int colour);        /* on the bottom row */
void failed(const char *what);                  /* the same, with errno's text */
int yes(const char *question);
int ask(const char *what, char *buf, int max, int upper);   /* a line -> its length, or -1 */
int which_device(const char *question);         /* -> 0 F, 1 S, 2 R, or -1 */
int fits(int d, const char *name, unsigned long len);       /* room for a file -> 0, or -1 (errno) */
void to_line(unsigned n);                       /* the cursor to the line n (from 0) */
int is_text(int d, const char *name);           /* is it the file being edited? */
int save_first(void);                           /* asks, if it has changes -> 0 if it could not be */

/* build.c: assembles the text, and writes the program or goes to an error; the
   bottom row keeps how it went */
void build(void);
void run_it(void);              /* assembles it, runs the program and comes back */

#endif
