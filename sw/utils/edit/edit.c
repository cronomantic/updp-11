/* edit.c - Edit: a text editor on the machine itself (docs/utils.md section 5)
 *
 * It opens a BASIC program or a text (data) of the flash, the SD card or the
 * RAM disk, of up to 65024 characters, in the extra memory (text.c). Row 0
 * says the file, the line and the column (* if it has changes); the text has
 * rows 1-28, and goes sideways for the lines longer than 40 characters.
 *
 * With -D ASM it is Asm, the editor and the assembler (../asm) in one.
 */
#include <errno.h>
#include <string.h>
#include "disk.h"
#include "edit.h"
#include "text.h"
#include "ui.h"
#include "undo.h"

#define ROWS 28                 /* of text, from row 1 */
#define TOP_ROW 1
#define LIST_ROW 2
#define LIST_ROWS 24
#define TAB_W 8
#define MARKED UI_COLOUR(15, 4)  /* white on red */

/* keys.s: the keys libsys does not give */
int keys_extra(void);
int keys_down(void);

#ifdef ASM
#define NAME "ASM"
#define REGIONS 5               /* (../asm/asm.h) */
#else
#define NAME "EDIT"
#define REGIONS 3               /* the text, its changes and what is copied */
#endif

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
static unsigned mark = TX_NONE; /* the other end of what is marked, if any */

static char line[48];

void message(const char *s, int colour)
{
    ui_fill(0, MSG_ROW, UI_COLS, colour);
    ui_text(0, MSG_ROW, s, colour);
}

void failed(const char *what)
{
    strcpy(line, what);
    strcat(line, ": ");
    strcat(line, dk_error());
    message(line, UI_WARN);
}

int key(void)
{
    int c;
    for (;;) {
        if ((c = keys_extra())) {
            if (c == K_MENU)
                kb_break = 0;
            return c;
        }
        if ((c = k_key()) >= 0)
            return c;
        if (kb_break) {         /* (set by a debugger: tools/typein.py) */
            kb_break = 0;
            return K_MENU;
        }
        cpu_wait();             /* (the keyboard interrupts) */
    }
}

int yes(const char *question)
{
    message(question, UI_WARN);
    for (;;) {
        int c = key();
        if (c == K_MENU || c == 'N' || c == 'n')
            return 0;
        if (c == 'Y' || c == 'y')
            return 1;
    }
}

/* A line asked for on the bottom row, after what: into buf (up to max
   characters), which has the last answer; a first character typed instead of
   Enter or Backspace writes over it -> its length, or -1 with Esc */
int ask(const char *what, char *buf, int max, int upper)
{
    int col = strlen(what) + 2, w = UI_COLS - col, len = strlen(buf), fresh = 1;
    for (;;) {
        message(what, UI_WARN);
        int from = len >= w ? len - w + 1 : 0;
        ui_fill(col - 1, MSG_ROW, w + 1, UI_SEL);
        ui_text(col, MSG_ROW, buf + from, UI_SEL);
        ui_char(col + len - from, MSG_ROW, ' ', UI_TEXT);       /* the cursor */
        int c = key();
        if (c == K_MENU)
            return -1;
        if (c == K_ENTER)
            return len;
        if (c == K_BS || c == K_DEL || c == K_LEFT) {
            if (len)
                buf[--len] = 0;
        } else if (c >= 020 && c < 0400) {
            if (fresh)
                len = 0;
            if (len < max)
                buf[len++] = (char)(upper ? ui_upper(c) : c);
            buf[len] = 0;
        }
        fresh = 0;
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
    unsigned a = mark < cur ? mark : cur, b = mark == TX_NONE ? 0 : mark < cur ? cur : mark;
    volatile uint16_t *p = &UI_CELL(0, row);
    unsigned end = tx_len();
    int col = 0, c = 0;
    ui_fill(0, row, UI_COLS, UI_TEXT);
    while (pos < end && (c = tx_get(pos)) != '\n' && col < left + UI_COLS) {
        int colour = pos >= a && pos < b ? MARKED : c < 020 && c != '\t' ? UI_DIM : UI_TEXT;
        int to = col + char_w(c, col);
        for (; col < to; col++)
            if (col >= left && col < left + UI_COLS)
                p[col - left] = (c == '\t' ? ' ' : c < 020 ? '.' : c) | colour << 8;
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
    scr_unmap();                /* (a file may come next: disk.h) */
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
    ui_bar(0, " " NAME);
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
    if (mark != TX_NONE) {
        ui_text(14, MSG_ROW, "MARKED", UI_BAR);
        ui_text(21, MSG_ROW, ui_dec(n, mark < cur ? cur - mark : mark - cur, 1), UI_BAR);
        return;
    }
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
    if (c == K_PGDN && cur_line - was < ROWS - 1) {     /* (the last line: at the bottom) */
        if (cur_line - top_line < ROWS)
            return 0;
        row = ROWS - 1;
    }
    if ((c == K_PGUP || c == K_PGDN) && cur_line != was) {
        set_top(row);                   /* (the cursor on the same row) */
        return ALL;
    }
    return 0;
}

/* -------------------------------------------------------------- editing */
static int full;                        /* (its message is shown) */

/* What the last keys did, to undo them together: a word typed, characters
   erased one after the other */
enum { NOTHING, TYPED, ERASED, ERASED_BACK };
static int run;
static int last;                        /* (the last character typed) */

static void too_long(void)
{
    message("THE TEXT IS FULL: 65024 CHARACTERS", UI_WARN);
    full = 1;
}

/* a character at the cursor -> what to draw again */
static int type(int c)
{
    char ch = (char)c;
    if (run != TYPED || c == '\n' || (c != ' ' && last == ' '))
        ud_group();
    if (ud_insert(cur, &ch, 1) < 0) {
        too_long();
        return 0;
    }
    run = c == '\n' ? NOTHING : TYPED;
    last = c;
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

/* the character at the cursor goes (as: ERASED; or ERASED_BACK, the cursor was
   past it) -> what to draw again */
static int erase(int as)
{
    if (cur == tx_len())
        return 0;
    if (run != as)
        ud_group();
    run = as;
    int lf = tx_get(cur) == '\n';
    ud_delete(cur, 1, as == ERASED_BACK);
    dirty = 1;
    return lf ? ALL : LINE;
}

/* the cursor to pos, anywhere */
static void go_to(unsigned pos)
{
    unsigned k = cur_bol;               /* (its line counted from the cursor's) */
    if (pos < cur_bol)
        k = cur_line = 0;
    for (; k < pos; k++)
        if (tx_get(k) == '\n')
            cur_line++;
    cur_bol = tx_bol(pos);
    go(pos);
}

/* --------------------------------------------------------------- blocks */
#define CLIP 2                          /* the region of what is copied */
static unsigned clip_len;

/* what is marked, or the cursor's line with its LF -> its length, from *a */
static unsigned block(unsigned *a)
{
    unsigned b;
    if (mark != TX_NONE) {
        *a = mark < cur ? mark : cur;
        return (mark < cur ? cur : mark) - *a;
    }
    *a = cur_bol;
    b = tx_eol(cur);
    return (b < tx_len() ? b + 1 : b) - *a;
}

static void unmark(void)
{
    mark = TX_NONE;
}

/* the marked text goes */
static void drop(unsigned a, unsigned n)
{
    ud_group();
    ud_delete(a, n, cur > a);
    dirty = 1;
    unmark();
    go_to(a);
}

static void said(unsigned n, const char *what)
{
    char s[8];
    strcpy(line, ui_dec(s, n, 1));
    strcat(line, what);
    message(line, n ? UI_GOOD : UI_WARN);
}

static void copy(int cut)
{
    static char buf[256];
    unsigned a, n = block(&a);
    if (!n) {
        unmark();
        message("NOTHING TO COPY", UI_WARN);
        return;
    }
    for (unsigned k = 0, m; k < n; k += m) {
        m = n - k < sizeof buf ? n - k : sizeof buf;
        tx_read(a + k, buf, m);
        scr_put(CLIP, k, buf, m);
    }
    clip_len = n;
    if (cut)
        drop(a, n);
    else
        unmark();
    said(n, cut ? " CUT" : " COPIED");
}

static void paste(void)
{
    static char buf[256];
    unmark();
    if (!clip_len) {
        message("NOTHING TO PASTE", UI_WARN);
        return;
    }
    if (clip_len > TEXT_MAX - tx_len()) {
        message("IT DOES NOT FIT: 65024 CHARACTERS", UI_WARN);
        return;
    }
    ud_group();
    unsigned p = cur;
    for (unsigned k = 0, m; k < clip_len; k += m) {
        m = clip_len - k < sizeof buf ? clip_len - k : sizeof buf;
        scr_get(CLIP, k, buf, m);
        ud_insert(p, buf, m);
        p += m;
    }
    dirty = 1;
    go_to(p);
    said(clip_len, " PASTED");
}

static void undo(void)
{
    unsigned p, t = top_line;
    unmark();
    if (!ud_undo(&p)) {
        message("NOTHING TO UNDO", UI_WARN);
        return;
    }
    dirty = 1;
    cur_bol = cur_line = 0;             /* (the text may have changed anywhere) */
    go_to(p);
    set_top(cur_line >= t && cur_line - t < ROWS ? cur_line - t : ROWS / 2);
    help();
}

/* a key -> what to draw again */
static int press(int c)
{
    if (c == K_BS || c == K_DEL) {
        unsigned a;
        if (mark != TX_NONE && mark != cur) {
            unsigned n = block(&a);
            drop(a, n);
            run = NOTHING;
            return ALL;
        }
        unmark();
        if (c == K_DEL)
            return erase(ERASED);
        if (!cur)
            return 0;
        move(K_LEFT);
        return erase(ERASED_BACK);
    }
    if (c == K_ENTER || c == K_TAB || (c >= 020 && c < 0400)) {     /* (020-037: the Spanish letters) */
        int was = mark != TX_NONE;
        unmark();
        int r = type(c == K_ENTER ? '\n' : c);
        return was ? ALL : r;
    }
    run = NOTHING;
    int r = move(c);
    return mark != TX_NONE ? ALL : r;
}

/* are the changes to be lost, if any? */
static int lose(void)
{
    return !dirty || yes("LOSE THE CHANGES? (Y/N)");
}

/* a text of len characters in the scratch, from its start */
static void start(unsigned len)
{
    tx_loaded(len);
    cur = cur_bol = cur_line = top = top_line = 0;
    cur_col = want = left = 0;
    dirty = full = run = 0;
    have = 1;
    unmark();
    ud_clear();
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

/* is there room on device d for a file of len bytes (a slot) as name? -> 0, or
   -1 (errno) */
int fits(int d, const char *name, unsigned long len)
{
    unsigned old = 0, need = 1 + (unsigned)((len + 511) / 512);
    if (len > TEXT_MAX) {
        errno = EFBIG;
        return -1;
    }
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
    if (fits(d, name, f.len) < 0 || scr_save(d, &f, name) < 0) {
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
    int anyway = yes(bad == 1 ? "LOAD TAKES 80 A LINE. SAVE ANYWAY? (Y/N)"
                              : "LOAD FORGETS THIS LINE. SAVE? (Y/N)");
    cursor(0);
    return anyway;
}

int is_text(int d, const char *name)
{
    return d == doc_dev && !strcmp(name, doc.name);
}

int which_device(const char *question)
{
    message(question, UI_WARN);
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
        if ((d = which_device("TO WHICH? F FLASH  S SD  R RAM  ESC NO")) < 0) {
            help();
            return;
        }
        if (ask("AS:", name, 16, 1) <= 0) {
            help();
            return;
        }
        if (d != doc_dev || strcmp(name, doc.name)) {
            int e = dk_exists(d, name);
            if (e < 0) {
                failed("NOT SAVED");
                return;
            }
            if (e && !yes("IT IS THERE: REPLACE IT? (Y/N)")) {
                help();
                return;
            }
        }
        if (!doc.name[0]) {             /* (a new one: of which kind?) */
            unsigned pos, lines;
            doc.kind = !not_basic(&pos, &lines) && lines &&
                       yes("AS A BASIC PROGRAM? (Y/N)") ? 0 : 1;
        }
    }
    if (doc.kind == 0 && !good_basic()) {
        help();
        return;
    }
    write_to(d, name);
}

/* ------------------------------------------------------------ searching */
#define FIND 32
static char find[FIND + 1], with[FIND + 1];

/* the next place from from on, or else from the start -> 1 if there is one */
static int next(unsigned from)
{
    message("LOOKING...", UI_TEXT);
    unsigned p = tx_find(from, tx_len(), find);
    int again = p == TX_NONE;
    if (again)
        p = tx_find(0, from, find);
    if (p == TX_NONE) {
        message("NOT FOUND", UI_WARN);
        return 0;
    }
    if (again && p == cur)
        message("NO OTHER", UI_WARN);
    else if (again)
        message("FOUND, FROM THE START AGAIN", UI_GOOD);
    else
        help();
    go_to(p);
    return 1;
}

static void replace(void)
{
    unsigned done = 0, all = 0, fn, wn, p = cur;
    unmark();
    if (ask("FIND:", find, FIND, 0) <= 0 || ask("WITH:", with, FIND, 0) < 0) {
        help();
        return;
    }
    fn = strlen(find);
    wn = strlen(with);
    ud_group();
    message("LOOKING...", UI_TEXT);
    while ((p = tx_find(p, tx_len(), find)) != TX_NONE) {
        if (!all) {
            go_to(p);
            show(ALL);
            message("Y THIS ONE  N SKIP IT  A ALL  ESC STOP", UI_WARN);
            int c;
            do {
                c = key();
                c = c == K_MENU ? 0 : ui_upper(c);
            } while (c && c != 'Y' && c != 'N' && c != 'A');
            cursor(0);
            if (!c)
                break;
            if (c == 'N') {
                p++;
                continue;
            }
            all = c == 'A';
            if (all)
                message("REPLACING...", UI_TEXT);
        }
        if (tx_len() - fn > TEXT_MAX - wn) {
            go_to(p);
            message("THE TEXT IS FULL: 65024 CHARACTERS", UI_WARN);
            return;
        }
        ud_delete(p, fn, 0);
        if (wn)
            ud_insert(p, with, wn);
        p += wn;
        dirty = 1;
        go_to(p);
        done++;
    }
    said(done, " REPLACED");
}

void to_line(unsigned n)
{
    go_to(0);
    while (n && line_down())            /* (no further than the last one) */
        n--;
    go(cur_bol);
}

static void ask_line(void)
{
    static char num[6];
    if (ask("LINE:", num, 5, 0) <= 0) {
        help();
        return;
    }
    unsigned long n = 0;
    for (char *p = num; *p >= '0' && *p <= '9'; p++)
        n = n * 10 + *p - '0';
    to_line(n > 0177777 ? 0177777 : n ? (unsigned)n - 1 : 0);
    help();
}

/* ------------------------------------------------------------- the menu */
static const struct item {
    char letter;
    unsigned char code;                 /* its key with Ctrl (set 2) */
    unsigned char col, row;
    const char *text;
} items[] = {
    {'S', 0x1b, 1, 0, "SAVE"},
    {'A', 0x1c, 1, 1, "SAVE AS"},
    {'O', 0x44, 1, 2, "OPEN"},
    {'N', 0x31, 1, 3, "NEW"},
    {'Q', 0x15, 1, 4, "QUIT"},
    {'F', 0x2b, 14, 0, "FIND"},
    {'G', 0x34, 14, 1, "FIND AGAIN"},
    {'R', 0x2d, 14, 2, "REPLACE"},
    {'L', 0x4b, 14, 3, "LINE"},
#ifdef ASM
    {'B', 0x32, 14, 4, "BUILD"},
    {'E', 0x24, 14, 5, "EXECUTE"},
#endif
    {'M', 0x3a, 28, 0, "MARK"},
    {'C', 0, 28, 1, "COPY"},            /* (Ctrl+C is Esc: then C) */
    {'X', 0x22, 28, 2, "CUT"},
    {'V', 0x2a, 28, 3, "PASTE"},
    {'U', 0x3c, 28, 4, "UNDO"},
};
#define ITEMS (sizeof items / sizeof items[0])
#ifdef ASM
#define MENU_ROW 22                     /* (six rows of items, one above and below) */
#else
#define MENU_ROW 23                     /* (five) */
#endif

/* the menu on the last rows -> a letter, or 0 with Esc */
static int menu(void)
{
    for (int r = MENU_ROW; r < UI_ROWS; r++)
        ui_fill(0, r, UI_COLS, UI_BAR);
    for (unsigned k = 0; k < ITEMS; k++) {
        ui_char(items[k].col, MENU_ROW + 1 + items[k].row, items[k].letter, UI_SEL);
        ui_text(items[k].col + 2, MENU_ROW + 1 + items[k].row, items[k].text, UI_BAR);
    }
    ui_text(1, MSG_ROW, "A LETTER (OR CTRL WITH IT)  ESC BACK", UI_BAR);
    int c = key();
    if (c == K_MENU)
        return 0;
    return c >= K_CTRL ? c : ui_upper(c);
}

/* A letter of the menu, or the key with Ctrl -> 1 if the editing ends (then
   *c is the letter). Each leaves the bottom row as it should be */
static int command(int *c)
{
    if (*c >= K_CTRL) {
        unsigned k = 0;
        int code = *c == K_CTRL + 0x1a ? 0x3c : *c - K_CTRL;    /* (Ctrl+Z: U too) */
        while (k < ITEMS && items[k].code != code)
            k++;
        *c = k < ITEMS ? items[k].letter : 0;
    }
    run = NOTHING;
    switch (*c) {
    case 'S':
    case 'A':
        save(*c == 'A');
        return 0;
    case 'F':
        if (ask("FIND:", find, FIND, 0) > 0)
            next(cur);
        else
            help();
        return 0;
    case 'G':
        if (find[0])
            next(cur + 1);
        else
            help();
        return 0;
    case 'R':
        replace();
        return 0;
    case 'L':
        ask_line();
        return 0;
#ifdef ASM
    case 'B':
        unmark();
        build();
        return 0;
    case 'E':
        unmark();
        run_it();
        return 0;
#endif
    case 'M':
        mark = mark == TX_NONE ? cur : TX_NONE;
        break;
    case 'C':
    case 'X':
        copy(*c == 'X');
        return 0;
    case 'V':
        paste();
        return 0;
    case 'U':
        undo();
        return 0;
    case 'O':
        return 1;
    case 'N':
    case 'Q':
        if (lose())
            return 1;
    }
    help();
    return 0;
}

#ifdef ASM
int save_first(void)
{
    if (dirty && yes("SAVE THE TEXT FIRST? (Y/N)")) {
        save(0);
        return !dirty;
    }
    return 1;
}
#endif

/* The editing, until the menu says -> 'O' open another, 'N' a new one, 'Q' */
static int edit(void)
{
    ui_clear(UI_TEXT);
    help();
    show(ALL);
    for (;;) {
        int c = key(), redraw = ALL;
        cursor(0);
        if (c == K_MENU || c >= K_CTRL) {
            if (c == K_MENU) {
                c = menu();
                draw_text();            /* (over the menu) */
                help();
            }
            if (command(&c)) {
                scr_unmap();
                return c;
            }
        } else {
            full = 0;
            redraw = press(c);
            if (!full)
                help();
        }
        show(redraw);
    }
}

/* ------------------------------------------------------------- the files */
static int dev, sel, first;

static void draw_files(int ok)
{
    char n[8];
    ui_clear(UI_TEXT);
    ui_bar(0, " " NAME ": OPEN");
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

/* (before another program takes the keyboard: it would take the end of a
   release, its code without what went before, for a key pressed, Ctrl for
   good) */
void let_go(void)
{
    unsigned t = VGA_FRM;
    while (keys_down() && VGA_FRM - t < 120)
        ;
}

int main(void)
{
    keys_on();
    ui_clear(UI_TEXT);
    scr_regions = REGIONS;
    if (scr_room(0) < 0) {
        failed(NAME);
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
    let_go();
    return 0;
}
