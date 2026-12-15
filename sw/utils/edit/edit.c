/* edit.c - Edit: a text editor on the machine itself (docs/utils.md section 5)
 *
 * It opens a BASIC program or a text (data) of the flash, the SD card or the
 * RAM disk, of up to 65024 characters, in the extra memory (text.c). Row 0
 * says the file, the line and the column (* if it has changes); the text has
 * rows 1-28, and goes sideways for the lines longer than 40 characters.
 */
#include <errno.h>
#include <string.h>
#include "disk.h"
#include "text.h"
#include "ui.h"

#define ROWS 28                 /* of text, from row 1 */
#define TOP_ROW 1
#define LIST_ROW 2
#define LIST_ROWS 24
#define MSG_ROW 29
#define TAB_W 8

/* keys.s: the keys libsys does not give */
void keys_on(void);
int keys_extra(void);
int keys_down(void);
#define K_END  0401
#define K_PGUP 0402
#define K_PGDN 0403
#define K_SAVE (01000 | 0x1b)   /* Ctrl+S */
#define K_MENU 0404             /* Esc: not K_ESC, which is also the code of a letter */

static struct file doc;         /* the file being edited (no name: a new one) */
static int doc_dev;
static int have;                /* there is a text, new or not */
static int dirty;               /* it has changes not saved */

static unsigned cur;            /* the cursor: a position of the text, */
static unsigned cur_bol;        /* the start of its line, */
static unsigned cur_line;       /* the line's number (from 0) */
static int cur_col;             /* and its column on the screen (tabs counted) */
static int want;                /* the column up and down try to keep */
static unsigned top, top_line;  /* the first line shown: its start, its number */
static int left;                /* the first column shown */

static char line[48];

static void message(const char *s, int colour)
{
    ui_fill(0, MSG_ROW, UI_COLS, colour);
    ui_text(0, MSG_ROW, s, colour);
}

static void failed(const char *what)
{
    strcpy(line, what);
    strcat(line, ": ");
    strcat(line, dk_error());
    message(line, UI_WARN);
}

static int key(void)
{
    int c;
    for (;;) {
        if (kb_break) {
            kb_break = 0;
            return K_MENU;
        }
        if ((c = keys_extra()) || (c = k_key()) >= 0)
            return c;
        cpu_wait();             /* (the keyboard interrupts) */
    }
}

/* ------------------------------------------------------------- columns */
static int char_w(int c, int col)
{
    return c == '\t' ? TAB_W - col % TAB_W : 1;
}

/* the column of pos on the line from bol */
static int col_of(unsigned bol, unsigned pos)
{
    int col = 0;
    while (bol < pos)
        col += char_w(tx_get(bol++), col);
    return col;
}

/* the position on the line from bol nearest to col, not past it */
static unsigned at_col(unsigned bol, int col)
{
    unsigned end = tx_len();
    int c = 0, ch;
    while (bol < end && (ch = tx_get(bol)) != '\n') {
        c += char_w(ch, c);
        if (c > col)
            break;
        bol++;
    }
    return bol;
}

/* ------------------------------------------------------------ the screen */

/* the line from pos on row (from column left) -> the next line's start, or
   0xffff after the last one */
static unsigned draw_line(int row, unsigned pos)
{
    volatile uint16_t *p = &UI_CELL(0, row);
    unsigned end = tx_len();
    int col = 0, c = 0;
    ui_fill(0, row, UI_COLS, UI_TEXT);
    while (pos < end && (c = tx_get(pos)) != '\n' && col < left + UI_COLS) {
        if (c != '\t' && col >= left)
            p[col - left] = (c < 020 ? '.' : c) | (c < 020 ? UI_DIM : UI_TEXT) << 8;
        col += char_w(c, col);
        pos++;
    }
    if (pos < end && c != '\n') {               /* (it goes on to the right) */
        p[UI_COLS - 1] = (p[UI_COLS - 1] & 0377) | UI_WARN << 8;
        pos = tx_eol(pos);
    }
    return pos < end ? pos + 1 : 0xffff;
}

static void draw_text(void)
{
    unsigned pos = top;
    for (int r = 0; r < ROWS; r++) {
        if (pos == 0xffff)
            ui_fill(0, TOP_ROW + r, UI_COLS, UI_TEXT);
        else
            pos = draw_line(TOP_ROW + r, pos);
    }
}

static uint16_t under;          /* the cell under the cursor */

static void cursor(int on)
{
    volatile uint16_t *p = &UI_CELL(cur_col - left, TOP_ROW + (int)(cur_line - top_line));
    if (on) {
        under = *p;
        *p = (under & 0377) | UI_SEL << 8;
    } else
        *p = under;
}

static void status(void)
{
    char n[8];
    ui_bar(0, " EDIT");
    ui_text(7, 0, doc.name[0] ? dk_path(doc_dev, doc.name) : "(NEW)", UI_BAR);
    strcpy(line, "L");
    strcat(line, ui_dec(n, (unsigned long)cur_line + 1, 1));
    strcat(line, " C");
    strcat(line, ui_dec(n, cur_col + 1, 1));
    ui_text(29, 0, line, UI_BAR);
    if (dirty)
        ui_text(27, 0, "*", UI_BAR);
}

static void help(void)
{
    char n[8];
    ui_bar(MSG_ROW, " ESC MENU");
    if (doc.name[0])
        ui_text(14, MSG_ROW, dk_kinds[doc.kind], UI_BAR);
    ui_text(26, MSG_ROW, ui_dec(n, tx_len(), 5), UI_BAR);
    ui_text(32, MSG_ROW, "BYTES", UI_BAR);
}

/* the cursor's line at most n lines below the first one shown */
static void set_top(unsigned n)
{
    top = cur_bol;
    top_line = cur_line;
    while (n-- && top) {
        top = tx_bol(top - 1);
        top_line--;
    }
}

/* the text shown so that the cursor is seen: drawn again if it moves, or as
   redraw says */
#define LINE 1                          /* the cursor's line */
#define ALL 2
static void show(int redraw)
{
    if (cur_line < top_line || cur_line - top_line >= ROWS) {
        if (cur_line + 1 == top_line)
            set_top(0);
        else if (cur_line - top_line == ROWS)
            set_top(ROWS - 1);
        else
            set_top(ROWS / 2);
        redraw = ALL;
    }
    if (cur_col < left || cur_col >= left + UI_COLS) {
        left = cur_col < UI_COLS ? 0 : (cur_col - UI_COLS + TAB_W) / TAB_W * TAB_W;
        redraw = ALL;
    }
    if (redraw == ALL)
        draw_text();
    else if (redraw)
        draw_line(TOP_ROW + (int)(cur_line - top_line), cur_bol);
    status();
    cursor(1);
    scr_unmap();
}

/* ------------------------------------------------------------- movement */
static void go(unsigned pos)            /* (on the cursor's line) */
{
    cur = pos;
    want = cur_col = col_of(cur_bol, cur);
}

static int line_up(void)
{
    if (!cur_bol)
        return 0;
    cur_bol = tx_bol(cur_bol - 1);
    cur_line--;
    return 1;
}

static int line_down(void)
{
    unsigned e = tx_eol(cur_bol);
    if (e >= tx_len())
        return 0;
    cur_bol = e + 1;
    cur_line++;
    return 1;
}

static void keep_col(void)
{
    cur = at_col(cur_bol, want);
    cur_col = col_of(cur_bol, cur);
}

/* the cursor moved by c -> what to draw again (show) */
static int move(int c)
{
    int n = 1;
    unsigned row = cur_line - top_line, was = cur_line;
    switch (c) {
    case K_LEFT:
        if (cur > cur_bol)
            go(cur - 1);
        else if (line_up())
            go(tx_eol(cur_bol));
        break;
    case K_RIGHT:
        if (cur < tx_eol(cur))
            go(cur + 1);
        else if (line_down())
            go(cur_bol);
        break;
    case K_HOME:                        /* the line's start; there, the text's */
        if (cur == cur_bol)
            cur_bol = cur_line = 0;
        go(cur_bol);
        break;
    case K_END:                         /* the line's end; there, the text's */
        if (cur == tx_eol(cur))
            while (line_down())
                ;
        go(tx_eol(cur_bol));
        break;
    case K_PGUP:
        n = ROWS - 1;
        /* fall through */
    case K_UP:
        while (n-- && line_up())
            ;
        keep_col();
        break;
    case K_PGDN:
        n = ROWS - 1;
        /* fall through */
    case K_DOWN:
        while (n-- && line_down())
            ;
        keep_col();
        break;
    }
    if ((c == K_PGUP || c == K_PGDN) && cur_line != was) {
        set_top(row);                   /* (the cursor on the same row) */
        return ALL;
    }
    return 0;
}

/* -------------------------------------------------------------- editing */
static int full;                        /* (its message is shown) */

/* a character at the cursor -> what to draw again */
static int type(int c)
{
    if (tx_insert(cur, c) < 0) {
        message("THE TEXT IS FULL: 65024 CHARACTERS", UI_WARN);
        full = 1;
        return 0;
    }
    dirty = 1;
    cur++;
    if (c != '\n') {
        go(cur);
        return LINE;
    }
    cur_bol = cur;
    cur_line++;
    go(cur);
    return ALL;
}

/* the character at the cursor goes -> what to draw again */
static int erase(void)
{
    if (cur == tx_len())
        return 0;
    int lf = tx_get(cur) == '\n';
    tx_delete(cur);
    dirty = 1;
    return lf ? ALL : LINE;
}

/* a key -> what to draw again */
static int press(int c)
{
    if (c == K_ENTER)
        return type('\n');
    if (c == K_TAB || (c >= 020 && c < 0400))   /* (020-037: the Spanish letters) */
        return type(c);
    if (c == K_DEL)
        return erase();
    if (c == K_BS) {
        if (!cur)
            return 0;
        move(K_LEFT);
        return erase();
    }
    return move(c);
}

/* the cursor to pos, anywhere */
static void go_to(unsigned pos)
{
    cur_line = 0;
    for (unsigned k = 0; k < pos; k++)
        if (tx_get(k) == '\n')
            cur_line++;
    cur_bol = tx_bol(pos);
    go(pos);
}

/* are the changes to be lost, if any? */
static int lose(void)
{
    return !dirty || ui_yes(MSG_ROW, "LOSE THE CHANGES? (Y/N)");
}

/* a text of len characters in the scratch, from its start */
static void start(unsigned len)
{
    tx_loaded(len);
    cur = cur_bol = cur_line = top = top_line = 0;
    cur_col = want = left = 0;
    dirty = full = 0;
    have = 1;
}

static void start_new(void)
{
    memset(&doc, 0, sizeof doc);
    doc.kind = 1;
    start(0);
}

/* --------------------------------------------------------------- saving */

/* The first line LOAD would not take as it is, for a BASIC program: longer
   than 80 characters (it refuses the file) or without a number (it forgets
   the line; a blank one does not matter) -> 0 none, 1 long, 2 no number; its
   start in *pos. *lines: how many are not blank */
#define BASIC_LINE 80
static int not_basic(unsigned *pos, unsigned *lines)
{
    unsigned end = tx_len(), p = 0;
    *lines = 0;
    while (p < end) {
        unsigned e = tx_eol(p), k = p;
        while (k < e && tx_get(k) == ' ')
            k++;
        *pos = p;
        if (e - p > BASIC_LINE)
            return 1;
        if (k < e) {
            int c = tx_get(k);
            if (c < '0' || c > '9')
                return 2;
            ++*lines;
        }
        p = e + 1;
        if (!p)                         /* (cannot be: 65024 at most) */
            break;
    }
    return 0;
}

/* is there room on device d for the text as name? -> 0, or -1 (errno) */
static int fits(int d, const char *name)
{
    unsigned old = 0, need = 1 + dk_blocks(tx_len());
    if (dk_list(d) < 0)
        return -1;
    for (int k = 0; k < nfiles; k++)
        if (!strcmp(files[k].name, name)) {
            if (d != 2)                 /* (its own slot) */
                return 0;
            old = 1 + dk_blocks(files[k].len);
        }
    if (d != 2 ? nfree > 0 : scr_room(need > old ? need - old : 0) == 0)
        return 0;
    errno = ENOSPC;
    return -1;
}

/* the text to device d as name -> 1 if it was */
static int write_to(int d, const char *name)
{
    message("SAVING...", UI_TEXT);
    tx_together();
    struct file f = doc;
    f.len = tx_len();
    if (fits(d, name) < 0 || scr_save(d, &f, name) < 0) {
        failed("NOT SAVED");
        return 0;
    }
    if (doc.name != name)
        strcpy(doc.name, name);
    doc_dev = d;
    dirty = 0;
    message("SAVED", UI_GOOD);
    return 1;
}

/* a program as LOAD takes it, or saved anyway? (else the cursor goes there) */
static int good_basic(void)
{
    unsigned pos, lines;
    int bad = not_basic(&pos, &lines);
    if (!bad)
        return 1;
    go_to(pos);
    show(ALL);
    int yes = ui_yes(MSG_ROW, bad == 1 ? "LOAD TAKES 80 A LINE. SAVE ANYWAY? (Y/N)"
                                       : "LOAD FORGETS THIS LINE. SAVE? (Y/N)");
    cursor(0);
    return yes;
}

static int ask_device(void)
{
    message("TO WHICH? F FLASH  S SD  R RAM  ESC NO", UI_WARN);
    for (;;) {
        int c = key();
        if (c == K_MENU) return -1;
        c = ui_upper(c);
        if (c == 'F') return 0;
        if (c == 'S') return 1;
        if (c == 'R') return 2;
    }
}

/* the text saved, where it was or (as, or if it is new) where one says; the
   bottom row keeps how it went */
static void save(int as)
{
    char name[17];
    int d = doc_dev;
    as |= !doc.name[0];
    strcpy(name, doc.name);
    if (as) {
        if ((d = ask_device()) < 0) {
            help();
            return;
        }
        message("AS:", UI_WARN);
        if (ui_input(4, MSG_ROW, UI_COLS - 4, name, 16, 1) <= 0) {
            help();
            return;
        }
        if (d != doc_dev || strcmp(name, doc.name)) {
            int e = dk_exists(d, name);
            if (e < 0) {
                failed("NOT SAVED");
                return;
            }
            if (e && !ui_yes(MSG_ROW, "IT IS THERE: REPLACE IT? (Y/N)")) {
                help();
                return;
            }
        }
        if (!doc.name[0]) {             /* (a new one: of which kind?) */
            unsigned pos, lines;
            doc.kind = !not_basic(&pos, &lines) && lines &&
                       ui_yes(MSG_ROW, "AS A BASIC PROGRAM? (Y/N)") ? 0 : 1;
        }
    }
    if (doc.kind == 0 && !good_basic()) {
        help();
        return;
    }
    write_to(d, name);
}

/* The editing, until the menu says -> 'O' open another, 'N' a new one, 'Q' */
static int edit(void)
{
    ui_clear(UI_TEXT);
    help();
    show(ALL);
    for (;;) {
        int c = key();
        cursor(0);
        int redraw = 0, said = 0;       /* (said: the bottom row has a message) */
        if (c == K_MENU) {
            ui_bar(MSG_ROW, " S SAVE  A AS  O OPEN  N NEW  Q QUIT");
            c = key();
            c = c == K_MENU ? 0 : ui_upper(c);
            if (c == 'O' || ((c == 'N' || c == 'Q') && lose())) {
                scr_unmap();
                return c;
            }
            if (c == 'S' || c == 'A') {
                save(c == 'A');
                said = 1;
            }
        } else if (c == K_SAVE) {
            save(0);
            said = 1;
        } else {
            full = 0;
            redraw = press(c);
            said = full;
        }
        show(redraw);
        if (!said)
            help();
        scr_unmap();
    }
}

/* ------------------------------------------------------------- the files */
static int dev, sel, first;

static void draw_files(int ok)
{
    char n[8];
    ui_clear(UI_TEXT);
    ui_bar(0, " EDIT: OPEN");
    for (int d = 0; d < 3; d++) {
        int colour = d == dev ? UI_SEL : UI_BAR;
        ui_fill(16 + 8 * d, 0, 7, colour);
        ui_text(17 + 8 * d, 0, dk_devs[d], colour);
    }
    for (int k = first; k < nfiles && k < first + LIST_ROWS; k++) {
        int row = LIST_ROW + k - first;
        int colour = k == sel ? UI_SEL : files[k].kind == 2 ? UI_DIM : UI_TEXT;
        ui_fill(0, row, UI_COLS, colour);
        ui_text(1, row, files[k].name, colour);
        ui_text(19, row, dk_kinds[files[k].kind], colour);
        ui_text(26, row, files[k].lenh ? " >64K" : ui_dec(n, files[k].len, 6), colour);
    }
    if (ok && !nfiles)
        ui_text(1, LIST_ROW, "(NO FILES)", UI_DIM);
    ui_bar(28, " ENTER EDIT  TAB DEVICE  N NEW  ESC BACK");
}

/* a file chosen from the lists -> its number, -1 with Esc, -2 a new one */
static int choose(void)
{
    int again = 1, ok = 0;
    for (;;) {
        if (again) {
            message("READING...", UI_TEXT);
            ok = dk_list(dev) == 0;
            if (sel >= nfiles)
                sel = first = 0;
        }
        draw_files(ok);
        if (again && !ok)
            failed(dk_devs[dev]);
        again = 0;
        int c = key();
        if (c == K_MENU)
            return -1;
        if (ui_upper(c) == 'N')
            return -2;
        if (c == K_TAB || c == K_RIGHT || c == K_LEFT) {
            dev = (dev + (c == K_LEFT ? 2 : 1)) % 3;
            sel = first = 0;
            again = 1;
        } else if (c == K_DOWN && sel + 1 < nfiles)
            sel++;
        else if (c == K_UP && sel)
            sel--;
        else if (c == K_HOME)
            sel = 0;
        else if (c == K_ENTER && ok && nfiles)
            return sel;
        if (sel < first)
            first = sel;
        if (sel >= first + LIST_ROWS)
            first = sel - LIST_ROWS + 1;
    }
}

/* a file instead of the text (with its message if it could not be; the text
   stays if it was not begun) */
static void open_file(struct file *f)
{
    if (f->kind == 2) {
        message("A PROGRAM FOR THE CPU: NOT A TEXT", UI_WARN);
        key();
        return;
    }
    if (f->lenh || f->len > TEXT_MAX) {
        errno = EFBIG;
        failed("OPEN");
        key();
        return;
    }
    if (!lose())
        return;
    message("READING...", UI_TEXT);
    doc = *f;
    doc_dev = dev;
    if (scr_load(dev, f) == 0) {
        start(f->len);
        return;
    }
    failed("OPEN");
    key();
    start_new();
    have = 0;
}

int main(void)
{
    keys_on();
    ui_clear(UI_TEXT);
    if (scr_room(0) < 0) {              /* (where the text goes, from the first one) */
        failed("EDIT");
        key();
        return 1;
    }
    dev = 1;                            /* (the card first) */
    for (;;) {
        int c = have ? edit() : 'O';
        if (c == 'Q')
            break;
        if (c == 'N') {
            start_new();
            continue;
        }
        int k = choose();
        if (k >= 0)
            open_file(&files[k]);
        else if (k == -2) {
            if (lose())
                start_new();
        } else if (!have)
            break;
    }
    ui_clear(UI_TEXT);
    /* the key let go before leaving: the BASIC would take the end of its
       release (its code, without what went before) for another key */
    unsigned t = VGA_FRM;
    while (keys_down() && VGA_FRM - t < 120)
        ;
    return 0;
}
