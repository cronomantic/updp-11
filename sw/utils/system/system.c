/* system.c - System: what this machine has, and a test of its free memory
 * (docs/utils.md section 4)
 *
 * The board, its clock, the memory and how it is used (the BASIC, the RAM
 * disk, this program, what is free), the devices (the GPU, the sound, the
 * card, the flash) and the keyboard. T tests the free memory: the frames
 * between the RAM disk's last file and this program's own, which nothing
 * uses, in four passes (each word its address, the same inverted, the
 * patterns 5555/AAAA, bytes), each writing every frame and then reading it
 * all back; the errors as they come (the address, the word written and the
 * one read). Esc stops it.
 *
 * -D FRAMES=n tests only the first n free frames (sim/utils_check.py);
 * -D FAULT=n changes a word of the n-th frame tested between writing and
 * reading the first pass, which the test must report.
 */
#include <errno.h>
#include <string.h>
#include "ui.h"

#define MAXERR 8

static char line[48];

static const char *board(void)
{
    const char *s = UPDP11_SOC;
    if (strstr(s, "primer20k")) return "TANG PRIMER 20K";
    if (strstr(s, "tang20k")) return "TANG NANO 20K";
    if (strstr(s, "tang9k")) return "TANG NANO 9K";
    return s;
}

static void item(int row, const char *what, const char *s)
{
    ui_fill(0, row, UI_COLS, UI_TEXT);
    ui_text(1, row, what, UI_DIM);
    ui_text(12, row, s, UI_TEXT);
}

static void cat_num(unsigned long n)
{
    char t[12];
    strcat(line, ui_dec(t, n, 1));
}

/* the RAM disk: its files and the block after the last one */
static unsigned ram_files, ram_end;

static void ram_disk(void)
{
    ram_files = ram_end = 0;
    if (st_name("RAM:") < 0 || st_ready() < 0)
        return;
    while (ram_end < (unsigned)rd_top) {
        if (st_hdr(ram_end) < 0 || st_used())
            break;
        ram_files++;
        ram_end = rd_next(ram_end);
    }
}

/* the files of the flash or the card (-1: it does not answer), and its slots */
static int dev_files(const char *dev, int *slots)
{
    int n = 0;
    *slots = 0;
    if (st_name(dev) < 0 || st_ready() < 0)
        return -1;
    *slots = st_nslots();
    for (int s = 0; s < *slots; s = st_next(s)) {  /* (past all the slots of a file) */
        if (st_hdr(s) < 0)
            return -1;
        if (!st_used())
            n++;
    }
    return n;
}

/* the free frames: first and how many */
static unsigned free_first, free_n;

static void free_frames(void)
{
    unsigned first = 7 + (ram_end + 15) / 16;
    unsigned end = 7 + (unsigned)rd_top / 16;     /* (this program's, or the RAM's end) */
    free_first = first;
    free_n = end > first ? end - first : 0;
}

static void info(void)
{
    char t[12];
    int row = 2;
    ui_clear(UI_TEXT);
    ui_bar(0, " SYSTEM");
    item(row++, "BOARD", board());
    strcpy(line, ui_dec(t, UPDP11_CLK_HZ / 1000000, 1));
    strcat(line, ".");
    strcat(line, ui_dec(t, UPDP11_CLK_HZ / 100000 % 10, 1));
    strcat(line, " MHZ");
    item(row++, "CLOCK", line);
    item(row++, "CPU", "PDP-11, EIS (MUL, DIV, ASH)");
    row++;

    ram_disk();
    free_frames();
    strcpy(line, "");
    cat_num((unsigned long)MAP_NFR * 8);
    strcat(line, " KB, ");
    cat_num(MAP_NFR);
    strcat(line, " FRAMES OF 8 KB");
    item(row++, "MEMORY", line);
    unsigned own = ui_own_frame();
    if (sys_blk() == 0 && *(volatile uint16_t *)0542) {    /* a parent: the BASIC */
        unsigned p = *(volatile uint16_t *)0504 >> 7;
        p += *(volatile uint16_t *)0522 << 9;
        strcpy(line, "FRAMES ");
        cat_num(p);
        strcat(line, "-");
        cat_num(p + 6);
        item(row++, " BASIC", line);
    }
    strcpy(line, "");
    cat_num(ram_files);
    strcat(line, ram_files == 1 ? " FILE, " : " FILES, ");
    cat_num(ram_end / 2);
    strcat(line, " KB");
    item(row++, " RAM DISK", line);
    strcpy(line, "FRAMES ");
    cat_num(own);
    strcat(line, "-");
    cat_num(own + 6);
    strcat(line, " (THIS ONE)");
    item(row++, " PROGRAM", line);
    strcpy(line, "");
    cat_num((unsigned long)free_n * 8);
    strcat(line, " KB, FRAMES ");
    cat_num(free_first);
    strcat(line, "-");
    cat_num(free_first + free_n - 1);
    item(row++, " FREE", line);
    row++;

    item(row++, "SCREEN", "TEXT 40 X 30, 16 COLOURS");
#ifdef GPU_CSR
    item(row++, "GRAPHICS", "2D GPU, 256 COLOURS");
#else
    item(row++, "GRAPHICS", "NONE (TEXT ONLY)");
#endif
#ifdef AUDIO_CSR
    item(row++, "SOUND", "SQUARE WAVE + 8 SAMPLE VOICES");
#else
    item(row++, "SOUND", "SQUARE WAVE");
#endif
    int slots, n = dev_files("SD:", &slots);
    if (n < 0) {
        item(row++, "SD CARD", "NONE");
    } else {
        strcpy(line, "");
        cat_num(n);
        strcat(line, n == 1 ? " FILE, " : " FILES, ");
        cat_num(slots - n);
        strcat(line, " SLOTS FREE");
        item(row++, "SD CARD", line);
    }
    n = dev_files("", &slots);
    if (n < 0) {
        item(row++, "FLASH", "IT DOES NOT ANSWER");
    } else {
        strcpy(line, "");
        cat_num(n);
        strcat(line, n == 1 ? " FILE, " : " FILES, ");
        cat_num(slots - n);
        strcat(line, " SLOTS FREE");
        item(row++, "FLASH", line);
    }
    item(row++, "KEYBOARD", kb_layout ? "PS/2, US LAYOUT" : "PS/2, SPANISH LAYOUT");
    ui_bar(29, " T TEST THE FREE MEMORY  ESC BACK");
}

/* ------------------------------------------------------ the memory test */
static unsigned nerr;
static int stopped;
static unsigned test_first, test_n;

static void report(unsigned frame, unsigned k, unsigned wrote, unsigned got, int byte)
{
    char t[12];
    if (nerr++ >= MAXERR)
        return;
    unsigned long a = (unsigned long)frame * 8192 + (byte ? k : 2 * k);
    int row = 12 + nerr;
    ui_fill(0, row, UI_COLS, UI_WARN);
    ui_text(1, row, ui_oct(t, a, 8), UI_WARN);
    ui_text(10, row, "WROTE", UI_WARN);
    ui_text(16, row, ui_oct(t, wrote, byte ? 3 : 6), UI_WARN);
    ui_text(23, row, "READ", UI_WARN);
    ui_text(28, row, ui_oct(t, got, byte ? 3 : 6), UI_WARN);
}

static unsigned pattern(int pass, unsigned frame, unsigned k)
{
    switch (pass) {
    case 0: return k + frame * 0x1F3;
    case 1: return ~(k + frame * 0x1F3);
    case 2: return k & 1 ? 0xAAAA : 0x5555;
    default: return (k ^ frame) & 0377;
    }
}

#define BAR 11                  /* the progress bar: columns 11-30 */
#define BARW 20

static void progress(int row, unsigned done, int reading)
{
    char t[8];
    unsigned long all = 2ul * test_n, now = (unsigned long)reading * test_n + done;
    ui_fill(BAR, row, (int)(now * BARW / all), UI_SEL);
    ui_text(32, row, ui_dec(t, (unsigned)(now * 100 / all), 3), UI_TEXT);
    ui_text(35, row, "%", UI_TEXT);
}

/* one pass: everything written, then everything read */
static void pass(int p, int row)
{
    static const char *const names[4] = {"ADDRESS", "INVERTED", "5555/AAAA", "BYTES"};
    ui_fill(0, row, UI_COLS, UI_TEXT);
    ui_text(1, row, names[p], UI_TEXT);
    ui_fill(BAR, row, BARW, UI_COLOUR(15, 0));
    unsigned before = nerr;
    for (int dir = 0; dir < 2 && !stopped; dir++) {
        for (unsigned i = 0; i < test_n; i++) {
            if (ui_poll() == K_ESC) {
                stopped = 1;
                break;
            }
            unsigned f = test_first + i;
            ui_map(f);
            if (p == 3) {
                volatile unsigned char *b = UI_WIN;
                for (unsigned k = 0; k < 8192; k++) {
                    unsigned v = pattern(p, f, k);
                    if (!dir)
                        b[k] = (unsigned char)v;
                    else if (b[k] != v)
                        report(f, k, v, b[k], 1);
                }
            } else {
                volatile uint16_t *w = (volatile uint16_t *)UI_WIN;
                for (unsigned k = 0; k < 4096; k++) {
                    unsigned v = pattern(p, f, k);
                    if (!dir)
                        w[k] = (uint16_t)v;
                    else if (w[k] != v)
                        report(f, k, v, w[k], 0);
                }
#ifdef FAULT
                if (!dir && p == 0 && i == FAULT - 1)
                    w[123] ^= 0400;     /* (a bit the test must find) */
#endif
            }
            ui_unmap();
            progress(row, i + 1, dir);
        }
    }
    if (!stopped) {
        ui_fill(32, row, 8, UI_TEXT);
        ui_text(32, row, nerr == before ? "GOOD" : "ERRORS", nerr == before ? UI_GOOD : UI_WARN);
    }
}

static void test(void)
{
    char t[12];
    ui_clear(UI_TEXT);
    ui_bar(0, " SYSTEM  MEMORY TEST");
    test_first = free_first;
    test_n = free_n;
#ifdef FRAMES
    if (test_n > FRAMES)
        test_n = FRAMES;
#endif
    nerr = 0;
    stopped = 0;
    if (!test_n) {
        ui_text(1, 2, "NO FREE MEMORY TO TEST", UI_WARN);
    } else {
        strcpy(line, "FRAMES ");
        cat_num(test_first);
        strcat(line, "-");
        cat_num(test_first + test_n - 1);
        strcat(line, " (");
        cat_num((unsigned long)test_n * 8);
        strcat(line, " KB)");
        ui_text(1, 2, line, UI_TEXT);
        ui_text(1, 3, "WRITTEN, THEN READ BACK:", UI_DIM);
        ui_bar(29, " ESC STOPS IT");
        for (int p = 0; p < 4 && !stopped; p++)
            pass(p, 5 + p);
        int row = 10;
        ui_fill(0, row, UI_COLS, UI_TEXT);
        if (stopped)
            ui_text(1, row, "STOPPED", UI_WARN);
        else if (!nerr)
            ui_text(1, row, "THE MEMORY IS GOOD: NO ERRORS", UI_GOOD);
        else {
            strcpy(line, "ERRORS: ");
            cat_num(nerr);
            ui_text(1, row, line, UI_WARN);
            ui_text(1, 12, "ADDRESS", UI_DIM);
        }
        (void)t;
    }
    ui_bar(29, " ANY KEY: BACK");
    ui_key();
}

int main(void)
{
    for (;;) {
        info();
        int c = ui_upper(ui_key());
        if (c == K_ESC)
            break;
        if (c == 'T')
            test();
    }
    ui_clear(UI_TEXT);
    return 0;
}
