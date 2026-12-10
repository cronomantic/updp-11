/* memory.c - Memory: the physical memory, seen and changed
 * (docs/utils.md section 3)
 *
 * The memory in banks of 64 KB, as the BASIC's BANK (bank n is the physical
 * memory from n x 64 KB: bank 0 holds the BASIC and its program), or the
 * program's own view of its 64 KB with the screen and the I/O page (CPU).
 * Three ways of showing it: words in octal, bytes in hexadecimal with their
 * characters, and the instructions (MACRO-11, numbers in octal). The cursor
 * moves with the arrows; Enter changes the word or the byte under it, G goes
 * to an address, N and P to the next or previous bank, C to the CPU's view
 * and back, M changes the way of showing it, Esc goes back to the BASIC.
 *
 * The banks are read through page 5 (ui_map); in the CPU's view an address
 * with nothing behind it (a bus error) shows as dashes.
 */
#include <string.h>
#include "ui.h"
#include "disasm.h"

#define ROWS 27                 /* rows 1-27 */
#define STATUS 28
#define NBANKS ((MAP_NFR + 7) / 8)

enum { OCT, HEX, CODE };
static const char *const modes[3] = {"OCTAL", "HEX", "CODE"};

static int mode;
static int bank;                /* -1: the CPU's view */
static unsigned top, cur;       /* addresses in the bank (or the CPU's) */
static int absent;              /* the last read found nothing */
static char line[48];

/* ------------------------------------------------- the CPU's own view */
/* a word or a byte of the program's own address space, with a bus error
   caught (pk_fault = 1, the result 0) */
int pk_fault;
unsigned peek(unsigned addr, int byte);
int poke(unsigned addr, unsigned value, int byte);
__asm__(".text\n"
        ".globl _peek, _poke, _pk_fault\n"
        "_peek: mov @#4,-(sp)\n"            /* the bus error's vector, kept */
        "  mov @#6,-(sp)\n"
        "  mov #pk_bad,@#4\n"
        "  mov #340,@#6\n"
        "  clr _pk_fault\n"
        "  mov 6(sp),r1\n"
        "  tst 10(sp)\n"
        "  bne pk_b\n"
        "  mov (r1),r0\n"
        "  br pk_out\n"
        "pk_b: clr r0\n"
        "  bisb (r1),r0\n"
        "pk_out: mov (sp)+,@#6\n"
        "  mov (sp)+,@#4\n"
        "  rts pc\n"
        "pk_bad: mov #1,_pk_fault\n"         /* (the trap: back after it, with */
        "  clr r0\n"                         /*  the PSW it found) */
        "  mov #pk_out,(sp)\n"
        "  rti\n"
        "_poke: mov @#4,-(sp)\n"
        "  mov @#6,-(sp)\n"
        "  mov #pk_bad,@#4\n"
        "  mov #340,@#6\n"
        "  clr _pk_fault\n"
        "  mov 6(sp),r1\n"
        "  tst 12(sp)\n"
        "  bne po_b\n"
        "  mov 10(sp),(r1)\n"
        "  br pk_out\n"
        "po_b: movb 10(sp),(r1)\n"
        "  br pk_out\n");

/* ------------------------------------------------------------ reading */
static unsigned mapped = 0xffff;

static void unmap(void)
{
    if (mapped != 0xffff) {
        ui_unmap();
        mapped = 0xffff;
    }
}

/* where address a of the bank is in the window (absent: 0) */
static volatile unsigned char *where(unsigned a)
{
    unsigned f = (unsigned)bank * 8 + (a >> 13);
    if (f >= MAP_NFR)
        return 0;
    if (f != mapped) {
        ui_map(f);
        mapped = f;
    }
    return UI_WIN + (a & 017777);
}

static unsigned rd(unsigned a, int byte)
{
    absent = 0;
    if (bank < 0) {
        unmap();
        unsigned v = peek(byte ? a : a & ~1u, byte);
        absent = pk_fault;
        return v;
    }
    volatile unsigned char *p = where(byte ? a : a & ~1u);
    if (!p) {
        absent = 1;
        return 0;
    }
    return byte ? *p : *(volatile uint16_t *)p;
}

static void wr(unsigned a, unsigned v, int byte)
{
    if (bank < 0) {
        unmap();
        poke(byte ? a : a & ~1u, v, byte);
        absent = pk_fault;
        return;
    }
    volatile unsigned char *p = where(byte ? a : a & ~1u);
    absent = !p;
    if (p) {
        if (byte)
            *p = (unsigned char)v;
        else
            *(volatile uint16_t *)p = (uint16_t)v;
    }
    unmap();
}

static int code_absent;
static unsigned fetch(unsigned a)
{
    unsigned v = rd(a, 0);
    code_absent |= absent;
    return v;
}

/* ------------------------------------------------------------- drawing */
static int step(unsigned a)     /* bytes from a row at a to the next */
{
    if (mode != CODE)
        return 8;
    char t[48];
    return 2 * disasm(a, fetch, t);
}

static void word_at(int col, int row, unsigned a, int colour)
{
    char n[8];
    unsigned v = rd(a, 0);
    ui_text(col, row, absent ? "------" : ui_oct(n, v, 6), colour);
}

static void draw_row(int row, unsigned a)
{
    char n[8];
    ui_fill(0, row, UI_COLS, UI_TEXT);
    if (mode == HEX) {
        ui_text(0, row, ui_hex(n, a, 4), UI_DIM);
        for (int k = 0; k < 8; k++) {
            unsigned v = rd(a + k, 1);
            int colour = a + k == cur ? UI_SEL : UI_TEXT;
            ui_text(5 + 3 * k, row, absent ? "--" : ui_hex(n, v, 2), colour);
            ui_char(30 + k, row, absent ? '-' : v < 040 ? '.' : v, UI_TEXT);
        }
        return;
    }
    ui_text(0, row, ui_oct(n, a, 6), UI_DIM);
    if (mode == OCT) {
        for (int k = 0; k < 4; k++)
            word_at(7 + 7 * k, row, a + 2 * k, a + 2 * k == cur ? UI_SEL : UI_TEXT);
        return;
    }
    word_at(7, row, a, a == cur ? UI_SEL : UI_TEXT);
    char t[48];
    code_absent = 0;
    disasm(a, fetch, t);
    if (!code_absent) {
        t[UI_COLS - 14] = 0;
        ui_text(14, row, t, UI_TEXT);
    }
}

static void status(void)
{
    char n[12];
    int byte = mode == HEX;
    unsigned v = rd(cur, byte);
    ui_fill(0, STATUS, UI_COLS, UI_TEXT);
    if (bank >= 0) {
        unsigned long phys = (unsigned long)bank * 65536 + cur;
        ui_text(0, STATUS, ui_oct(n, phys, 8), UI_DIM);
    } else {
        ui_text(2, STATUS, ui_oct(n, cur, 6), UI_DIM);
    }
    if (absent) {
        ui_text(10, STATUS, "NOTHING THERE", UI_WARN);
        return;
    }
    ui_text(10, STATUS, ui_oct(n, v, byte ? 3 : 6), UI_TEXT);
    ui_text(17, STATUS, ui_hex(n, v, byte ? 2 : 4), UI_TEXT);
    ui_text(22, STATUS, ui_dec(n, v, 5), UI_TEXT);
    if (byte && v >= 040)
        ui_char(29, STATUS, v, UI_TEXT);
}

static void draw(void)
{
    char n[8];
    if (bank >= 0) {
        strcpy(line, " MEMORY  BANK ");
        strcat(line, ui_dec(n, bank, 1));
        unsigned own = ui_own_frame();
        if (own / 8 == (unsigned)bank || (own + 6) / 8 == (unsigned)bank)
            strcat(line, " (THIS PROGRAM)");
    } else {
        strcpy(line, " MEMORY  CPU VIEW");
    }
    ui_bar(0, line);
    ui_text(UI_COLS - 1 - strlen(modes[mode]), 0, modes[mode], UI_BAR);
    unsigned a = top;
    int end = 0;                /* (past 177777: nothing more of the bank) */
    for (int row = 1; row <= ROWS; row++) {
        if (end) {
            ui_fill(0, row, UI_COLS, UI_TEXT);
            continue;
        }
        draw_row(row, a);
        unsigned n = a + step(a);
        end = n <= a;
        a = n;
    }
    status();
    unmap();
    ui_bar(29, " ENTER EDIT G GO N P BANK C CPU M MODE");
}

/* the address after the last row */
static unsigned bottom(void)
{
    unsigned a = top;
    for (int row = 0; row < ROWS; row++) {
        unsigned n = a + step(a);
        if (n <= a)
            return top;         /* (the end of the bank on the screen) */
        a = n;
    }
    return a;
}

static void show_cur(void)      /* top moved so that cur is on the screen */
{
    if (mode != CODE) {
        unsigned row = 8;
        if ((unsigned)(cur - top) >= ROWS * row) {
            if (cur < top)
                top = cur & ~7u;
            else
                top = (cur & ~7u) - (ROWS - 1) * row;
        }
        return;
    }
    if (cur < top) {
        top = cur;
        return;
    }
    while (cur >= bottom() && top < cur)
        top += step(top);
    unmap();
}

/* ------------------------------------------------------------- editing */
static int parse(const char *s, int base, unsigned long *v)
{
    unsigned long n = 0;
    if (!*s)
        return 0;
    for (; *s; s++) {
        int d = *s >= '0' && *s <= '9' ? *s - '0' : *s >= 'A' && *s <= 'F' ? *s - 'A' + 10 : 99;
        if (d >= base)
            return 0;
        n = n * base + d;
    }
    *v = n;
    return 1;
}

static void ask(const char *what, char *buf, int max)
{
    ui_fill(0, STATUS, UI_COLS, UI_WARN);
    ui_text(0, STATUS, what, UI_WARN);
    int col = strlen(what) + 1;
    buf[0] = 0;
    if (ui_input(col, STATUS, max + 1, buf, max, 1) <= 0)
        buf[0] = 0;
}

static void edit(void)
{
    char buf[12];
    int byte = mode == HEX;
    ask(byte ? "BYTE (HEX):" : "WORD (OCTAL):", buf, byte ? 2 : 6);
    unsigned long v;
    if (!buf[0])
        return;
    if (!parse(buf, byte ? 16 : 8, &v) || v > (byte ? 0377ul : 0177777ul)) {
        ui_text(0, STATUS, "?", UI_WARN);
        return;
    }
    wr(cur, (unsigned)v, byte);
    if (mode == OCT || mode == CODE)
        cur += 2;
    else
        cur++;
    show_cur();
}

static void go(void)
{
    char buf[12];
    ask(bank >= 0 ? "ADDRESS (OCTAL, PHYSICAL):" : "ADDRESS (OCTAL):", buf, bank >= 0 ? 8 : 6);
    unsigned long v;
    if (!buf[0])
        return;
    if (!parse(buf, 8, &v) || (bank < 0 && v > 0177777ul) ||
        (bank >= 0 && (v >> 16) >= NBANKS))
        return;
    if (bank >= 0)
        bank = (int)(v >> 16);
    cur = (unsigned)v;
    if (mode != HEX)
        cur &= ~1u;
    top = mode == CODE ? cur : cur & ~7u;
}

/* the cursor n bytes back or ahead, not past the bank's ends */
static void back(unsigned n) { cur = cur >= n ? cur - n : 0; }
static void ahead(unsigned n) { if (cur + n > cur) cur += n; }

int main(void)
{
    ui_clear(UI_TEXT);
    top = cur = 001000;
    for (;;) {
        draw();
        int c = ui_upper(ui_key());
        int w = mode == HEX ? 1 : 2;
        if (c == K_ESC)
            break;
        switch (c) {
        case K_LEFT:
            back(w);
            break;
        case K_RIGHT:
            ahead(w);
            break;
        case K_UP:
            back(mode == CODE ? 2 : 8);
            break;
        case K_DOWN:
            ahead(mode == CODE ? step(cur) : 8);
            unmap();
            break;
        case ' ':
            top = cur = bottom();
            unmap();
            break;
        case '-':
            back(mode == CODE ? 2 * ROWS : 8 * ROWS);
            top = cur;
            break;
        case K_ENTER:
            edit();
            break;
        case 'G':
            go();
            break;
        case 'N':
        case 'P':
            if (bank >= 0)
                bank = (bank + (c == 'N' ? 1 : NBANKS - 1)) % NBANKS;
            break;
        case 'C':
            bank = bank < 0 ? 0 : -1;
            top = cur = bank < 0 ? 0160000 : 001000;
            break;
        case 'M':
            mode = (mode + 1) % 3;
            if (mode != HEX)
                cur &= ~1u;
            top = mode == CODE ? cur : cur & ~7u;
            break;
        }
        show_cur();
    }
    unmap();
    ui_clear(UI_TEXT);
    return 0;
}
