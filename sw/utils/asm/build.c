/* build.c - Asm: the editor's order B, which assembles the text, and then writes
 * the program as an executable (.px, docs/toolchain.md section 5) or shows the
 * errors and goes to one
 */
#include <errno.h>
#include <string.h>
#include "asm.h"
#include "disk.h"
#include "edit.h"
#include "ui.h"

static char line[64];

/* s at the end of line, in capitals */
static void add(const char *s)
{
    unsigned n = strlen(line);
    while (*s && n < sizeof line - 1)
        line[n++] = (char)ui_upper(*s++);
    line[n] = 0;
}

static void add_number(unsigned long n)
{
    char s[12];
    add(ui_dec(s, n, 1));
}

/* ----------------------------------------------------------- the errors */
static void describe(const struct as_error *e)
{
    if (e->what[0]) {
        add(e->what);
        add(": ");
    }
    add(e->msg);
}

#define ROWS 24
static int choose_error(int n)
{
    int sel = 0;
    ui_clear(UI_TEXT);
    line[0] = 0;
    add(" ");
    add_number(as_nerrors);
    add(as_nerrors > AS_ERRORS ? " ERRORS: THE FIRST ONES" : " ERRORS");
    ui_bar(0, line);
    ui_bar(MSG_ROW, " ENTER GO TO IT  ESC THE TEXT");
    for (;;) {
        for (int k = 0; k < n; k++) {
            int colour = k == sel ? UI_SEL : UI_TEXT;
            line[0] = 0;
            add_number((unsigned long)as_errors[k].line + 1);
            ui_fill(0, 2 + k, UI_COLS, colour);
            ui_text(5 - (int)strlen(line), 2 + k, line, colour);
            line[0] = 0;
            describe(&as_errors[k]);
            ui_text(6, 2 + k, line, colour);
        }
        int c = key();
        if (c == K_MENU)
            return -1;
        if (c == K_ENTER)
            return sel;
        if (c == K_DOWN && sel + 1 < n)
            sel++;
        else if (c == K_UP && sel)
            sel--;
    }
}

static void show_errors(void)
{
    int n = as_nerrors < AS_ERRORS ? (int)as_nerrors : AS_ERRORS, k = 0;
    if (n > 1)
        k = choose_error(n);
    if (k < 0) {
        line[0] = 0;
        add_number(as_nerrors);
        add(" ERRORS");
    } else {
        to_line(as_errors[k].line);
        line[0] = 0;
        describe(&as_errors[k]);
    }
    message(line, UI_WARN);
}

/* ---------------------------------------------------------- the program */
#define STACK 0160000u          /* where its stack starts (as ld11) */
#define PX_HEAD 28

static char name[17];
static int named;               /* it has been written before, there */
static int dev;

static int put2(unsigned v)
{
    return st_putc(v & 0377) < 0 || st_putc(v >> 8 & 0377) < 0;
}

/* the code as an executable of one segment -> 0, or -1 (errno) */
static int write_px(void)
{
    static unsigned char buf[256];
    unsigned len = (unsigned)as_len, sum = 0;
    for (unsigned k = 0, n; k < len; k += n) {
        n = len - k < sizeof buf ? len - k : sizeof buf;
        scr_get(R_CODE, as_low + k, buf, n);
        for (unsigned i = 0; i < n; i++)
            sum += (k + i) & 1 ? (unsigned)buf[i] << 8 : buf[i];
    }
    scr_unmap();
    if (st_name(dk_path(dev, name)) < 0 || st_ready() < 0 || st_create() < 0)
        return -1;
    st_wtype = 2;
    st_aux1 = st_aux2 = 0;
    if (st_wopen() < 0)
        return -1;
    if (put2('u' | 'P' << 8) || put2('X' | '1' << 8) || put2(1) || put2(0) || put2(as_entry) ||
        put2(STACK) || put2(1) || put2(sum) ||
        put2(as_low) || put2(len) || put2(len) || put2(0) || put2(PX_HEAD) || put2(0))
        return -1;
    for (unsigned k = 0, n; k < len; k += n) {
        n = len - k < sizeof buf ? len - k : sizeof buf;
        scr_get(R_CODE, as_low + k, buf, n);
        scr_unmap();
        for (unsigned i = 0; i < n; i++)
            if (st_putc(buf[i]) < 0)
                return -1;
    }
    return st_wclose() < 0 ? -1 : 0;
}

void build(void)
{
    unsigned t = VGA_FRM;
    int d;
    char to[17];
    message("ASSEMBLING...", UI_TEXT);
    if (!as_run()) {
        show_errors();
        return;
    }
    t = VGA_FRM - t;
    if (!as_len) {
        message("THERE IS NO CODE", UI_WARN);
        return;
    }
    if (as_low < 01000 || as_low + as_len > 0160000ul || as_low & 1) {
        message("THE CODE GOES OUT OF 001000-157777", UI_WARN);
        return;
    }
    line[0] = 0;                        /* "512 BYTES 1.2 S: F FLASH S SD R RAM" */
    add_number(as_len);
    add(" BYTES ");
    add_number(t / 60);
    add(".");
    add_number(t % 60 / 6);
    add(" S: F FLASH S SD R RAM");
    if ((d = which_device(line)) < 0) {
        message("NOT WRITTEN", UI_WARN);
        return;
    }
    strcpy(to, name);
    if (ask("AS:", to, 16, 1) <= 0) {
        message("NOT WRITTEN", UI_WARN);
        return;
    }
    if (is_text(d, to)) {
        message("THAT IS THE TEXT: ANOTHER NAME", UI_WARN);
        return;
    }
    if (!named || d != dev || strcmp(to, name)) {
        int e = dk_exists(d, to);
        if (e < 0) {
            failed("NOT WRITTEN");
            return;
        }
        if (e && !yes("IT IS THERE: REPLACE IT? (Y/N)")) {
            message("NOT WRITTEN", UI_WARN);
            return;
        }
    }
    message("WRITING...", UI_TEXT);
    dev = d;
    strcpy(name, to);
    named = 0;
    if (fits(d, name, as_len + PX_HEAD) < 0 || write_px() < 0) {
        failed("NOT WRITTEN");
        return;
    }
    named = 1;
    line[0] = 0;
    add("WRITTEN: RUN \"");
    add(dk_path(d, name));
    add("\"");
    message(line, UI_GOOD);
}
