/* files.c - Files: the files of the flash, the SD card and the RAM disk
 * (docs/utils.md section 2)
 *
 * A list of the device's files (name, kind, bytes) and its free room; the
 * arrows move, Tab or Left/Right change the device. On the chosen file:
 * Enter or V shows it (as text or in hexadecimal: H changes), C copies it to
 * any device, R renames it, D deletes it, and Esc goes back to the BASIC.
 *
 * libsys reads or writes one file at a time, so a copy goes through the
 * extra memory, the "scratch" (common/disk.c). The viewer reads it there too.
 */
#include <errno.h>
#include <string.h>
#include "disk.h"
#include "ui.h"

#define LIST_ROW 2
#define LIST_ROWS 24
#define MSG_ROW 27

static int sel, top, dev;
static int listed_ok;
static char line[48];

/* ------------------------------------------------------------ messages */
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

/* ------------------------------------------------------------- the list */
static void draw_entry(int k)
{
    int row = LIST_ROW + k - top;
    int colour = k == sel ? UI_SEL : UI_TEXT;
    struct file *f = &files[k];
    char n[8];
    ui_fill(0, row, UI_COLS, colour);
    ui_text(1, row, f->name, colour);
    ui_text(19, row, dk_kinds[f->kind], colour);
    if (f->lenh) {                                  /* (longer than 64 KB: in KB) */
        ui_text(26, row, ui_dec(n, (unsigned)((((unsigned long)f->lenh << 16) | f->len) >> 10), 5),
                colour);
        ui_text(31, row, "K", colour);
    } else
        ui_text(26, row, ui_dec(n, f->len, 6), colour);
}

static void draw(void)
{
    char n[8];
    ui_bar(0, " FILES");
    for (int d = 0; d < 3; d++) {
        int col = 14 + 8 * d;
        int colour = d == dev ? UI_SEL : UI_BAR;
        ui_fill(col, 0, 7, colour);
        ui_text(col + 1, 0, dk_devs[d], colour);
    }
    ui_fill(0, 1, UI_COLS, UI_TEXT);
    ui_text(1, 1, "NAME", UI_DIM);
    ui_text(19, 1, "KIND", UI_DIM);
    ui_text(27, 1, "BYTES", UI_DIM);
    for (int r = 0; r < LIST_ROWS; r++)
        ui_fill(0, LIST_ROW + r, UI_COLS, UI_TEXT);
    for (int k = top; k < nfiles && k < top + LIST_ROWS; k++)
        draw_entry(k);
    ui_fill(0, 26, UI_COLS, UI_TEXT);
    if (listed_ok) {
        if (nfiles == 0)
            ui_text(1, LIST_ROW, "(NO FILES)", UI_DIM);
        strcpy(line, ui_dec(n, nfiles, 1));
        strcat(line, nfiles == 1 ? " FILE, " : " FILES, ");
        if (dev == 2) {
            strcat(line, ui_dec(n, nfree / 2, 1));
            strcat(line, " KB FREE");
        } else {
            strcat(line, ui_dec(n, nfree, 1));
            strcat(line, " OF ");
            strcat(line, ui_dec(n, nslots, 1));
            strcat(line, " SLOTS FREE");
        }
        ui_text(1, 26, line, UI_DIM);
    }
    ui_bar(28, " ENTER VIEW  C COPY  R RENAME  D DELETE");
    ui_bar(29, " TAB DEVICE  ESC BACK TO THE BASIC");
}

static void relist(void)
{
    listed_ok = dk_list(dev) == 0;
    if (sel >= nfiles)
        sel = nfiles ? nfiles - 1 : 0;
    if (top > sel)
        top = sel;
    draw();
    if (!listed_ok)
        failed(dk_devs[dev]);
    else
        message("", UI_TEXT);
}

/* ------------------------------------------------------------ the viewer */
#define VIEW_ROWS 27

static unsigned vlen;

/* text: the offset of the row after the one at t (40 columns, LF ends a
   line, CR is not shown, a tab to the next column of 8) */
static unsigned next_row(unsigned t)
{
    int col = 0;
    while (t < vlen) {
        int c = scr_byte(t);
        if (c == '\n')
            return t + 1;
        int w = c == '\t' ? 8 - (col & 7) : c == '\r' ? 0 : 1;
        if (col + w > UI_COLS)
            return t;
        col += w;
        t++;
        if (col == UI_COLS)
            return t < vlen && scr_byte(t) == '\n' ? t + 1 : t;
    }
    return t;
}

static unsigned prev_row(unsigned t)
{
    if (t == 0)
        return 0;
    unsigned s = t - 1;         /* the start of the line t - 1 is on */
    while (s && scr_byte(s - 1) != '\n')
        s--;
    unsigned r = s, n;
    while ((n = next_row(r)) < t && n > r)
        r = n;
    return r;
}

static unsigned draw_text(unsigned t)
{
    for (int row = 1; row <= VIEW_ROWS; row++) {
        ui_fill(0, row, UI_COLS, UI_TEXT);
        unsigned n = next_row(t);
        int col = 0;
        for (unsigned k = t; k < n; k++) {
            int c = scr_byte(k);
            if (c == '\t') {
                col = (col + 8) & ~7;
                continue;
            }
            if (c == '\n' || c == '\r')
                continue;
            ui_char(col++, row, c < 020 ? '.' : c, UI_TEXT);
        }
        t = n;
    }
    return t;
}

static void draw_hex(unsigned t)
{
    char n[8];
    for (int row = 1; row <= VIEW_ROWS; row++, t += 8) {
        ui_fill(0, row, UI_COLS, UI_TEXT);
        if (t >= vlen)
            continue;
        ui_text(0, row, ui_hex(n, t, 4), UI_DIM);
        for (unsigned k = 0; k < 8 && t + k < vlen; k++) {
            int c = scr_byte(t + k);
            ui_text(6 + 3 * k, row, ui_hex(n, c, 2), UI_TEXT);
            ui_char(31 + k, row, c < 040 ? '.' : c, UI_TEXT);
        }
    }
}

static int looks_text(struct file *f)
{
    if (f->kind == 0)
        return 1;
    if (f->kind == 2)
        return 0;
    unsigned n = f->len < 512 ? f->len : 512, odd = 0;
    for (unsigned k = 0; k < n; k++) {
        int c = scr_byte(k);
        if (c < 040 && c != '\n' && c != '\r' && c != '\t')
            odd++;
    }
    return odd * 10 <= n;
}

static void view(struct file *f)
{
    message("READING...", UI_TEXT);
    if (scr_load(dev, f) < 0) {
        failed("VIEW");
        return;
    }
    vlen = f->len;
    int hex = !looks_text(f);
    unsigned t = 0;
    char n[8];
    for (;;) {
        strcpy(line, " ");
        strcat(line, f->name);
        strcat(line, hex ? "  HEX" : "  TEXT");
        ui_bar(0, line);
        ui_text(26, 0, ui_dec(n, t, 5), UI_BAR);
        ui_text(31, 0, "/", UI_BAR);
        ui_text(32, 0, ui_dec(n, vlen, 1), UI_BAR);
        ui_fill(0, 28, UI_COLS, UI_TEXT);
        ui_bar(29, " ARROWS SPACE B  H HEX/TEXT  ESC LIST");
        if (hex)
            draw_hex(t);
        else
            draw_text(t);
        scr_unmap();
        int c = ui_upper(ui_key());
        int rows = c == K_UP || c == K_DOWN ? 1 : VIEW_ROWS - 1;
        if (c == K_ESC || c == 'Q' || c == K_ENTER)
            break;
        if (c == 'H') {
            hex = !hex;
            t = 0;
        } else if (c == K_HOME) {
            t = 0;
        } else if (c == K_DOWN || c == ' ' || c == K_RIGHT) {
            while (rows--) {
                unsigned n2 = hex ? t + 8 : next_row(t);
                if (n2 >= vlen)
                    break;
                t = n2;
            }
        } else if (c == K_UP || c == 'B' || c == K_LEFT) {
            while (rows-- && t)
                t = hex ? t - 8 : prev_row(t);
        }
        scr_unmap();
    }
    scr_unmap();
}

/* ------------------------------------------------------- the operations */
static int ask_device(void)
{
    message("TO WHICH? F FLASH  S SD  R RAM  ESC NO", UI_WARN);
    for (;;) {
        int c = ui_upper(ui_key());
        if (c == 'F') return 0;
        if (c == 'S') return 1;
        if (c == 'R') return 2;
        if (c == K_ESC) return -1;
    }
}

static int ask_name(const char *what, char *name)
{
    message(what, UI_WARN);
    int col = strlen(what) + 1;
    return ui_input(col, MSG_ROW, UI_COLS - col, name, 16, 1);
}

static void copy(struct file *f, int rename)
{
    char name[17];
    int d = dev;
    if (!rename && (d = ask_device()) < 0) {
        message("", UI_TEXT);
        return;
    }
    strcpy(name, f->name);
    if (ask_name(rename ? "NEW NAME:" : "AS:", name) <= 0) {
        message("", UI_TEXT);
        return;
    }
    if (d == dev && !strcmp(name, f->name)) {
        message("IT IS THE SAME FILE", UI_WARN);
        return;
    }
    int e = dk_exists(d, name);
    if (e < 0) {
        failed(dk_devs[d]);
        return;
    }
    if (e && (rename || !ui_yes(MSG_ROW, "IT IS THERE: REPLACE IT? (Y/N)"))) {
        message(rename ? "THAT NAME IS TAKEN" : "", rename ? UI_WARN : UI_TEXT);
        return;
    }
    message(rename ? "RENAMING..." : "COPYING...", UI_TEXT);
    struct file src = *f;
    if (scr_load(dev, &src) < 0) {
        failed(rename ? "RENAME" : "COPY");
        return;
    }
    if (d == 2 && scr_room(1 + dk_blocks(src.len)) < 0) {
        errno = ENOSPC;
        failed("RAM");
        return;
    }
    if (scr_save(d, &src, name) < 0) {
        failed(dk_devs[d]);
        return;
    }
    if (rename && dk_kill(dev, src.name) < 0) {
        failed("RENAME");
        return;
    }
    relist();
    if (d == dev)
        for (int k = 0; k < nfiles; k++)
            if (!strcmp(files[k].name, name)) {
                sel = k;
                if (sel >= top + LIST_ROWS)
                    top = sel - LIST_ROWS + 1;
                draw();
            }
    message(rename ? "RENAMED" : "COPIED", UI_GOOD);
}

static void delete(struct file *f)
{
    strcpy(line, "DELETE ");
    strcat(line, f->name);
    strcat(line, "? (Y/N)");
    if (!ui_yes(MSG_ROW, line))
        return;
    if (dk_kill(dev, f->name) < 0) {
        failed("DELETE");
        return;
    }
    relist();
    message("DELETED", UI_GOOD);
}

int main(void)
{
    ui_clear(UI_TEXT);
    relist();
    for (;;) {
        int c = ui_upper(ui_key());
        int old = sel;
        if (c == K_ESC)
            break;
        if (c == K_TAB || c == K_RIGHT || c == K_LEFT) {
            dev = (dev + (c == K_LEFT ? 2 : 1)) % 3;
            sel = top = 0;
            message("READING...", UI_TEXT);
            relist();
            continue;
        }
        if (c == K_DOWN && sel + 1 < nfiles)
            sel++;
        else if (c == K_UP && sel)
            sel--;
        else if (c == K_HOME)
            sel = 0;
        if (sel != old) {
            if (sel < top || sel >= top + LIST_ROWS) {
                top = sel < top ? sel : sel - LIST_ROWS + 1;
                draw();
            } else {
                draw_entry(old);
                draw_entry(sel);
            }
            continue;
        }
        if (!nfiles || !listed_ok)
            continue;
        struct file *f = &files[sel];
        if (c == K_ENTER || c == 'V') {
            view(f);
            draw();
            message("", UI_TEXT);
        } else if (c == 'C') {
            copy(f, 0);
        } else if (c == 'R') {
            copy(f, 1);
        } else if (c == 'D' || c == K_DEL) {
            delete(f);
        }
    }
    ui_clear(UI_TEXT);
    return 0;
}
