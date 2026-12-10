/* ui.c - what the native utilities share (ui.h) */
#include "ui.h"

void ui_clear(int colour)
{
    volatile uint16_t *p = &VGA_SCREEN;
    uint16_t cell = ' ' | colour << 8;
    for (int n = UI_COLS * UI_ROWS; n--; )
        *p++ = cell;
}

void ui_fill(int col, int row, int w, int colour)
{
    volatile uint16_t *p = &UI_CELL(col, row);
    uint16_t cell = ' ' | colour << 8;
    while (w-- > 0)
        *p++ = cell;
}

void ui_char(int col, int row, int c, int colour)
{
    if (col >= 0 && col < UI_COLS && row >= 0 && row < UI_ROWS)
        UI_CELL(col, row) = (c & 0377) | colour << 8;
}

void ui_text(int col, int row, const char *s, int colour)
{
    volatile uint16_t *p = &UI_CELL(col, row);
    while (*s && col++ < UI_COLS)
        *p++ = (*s++ & 0377) | colour << 8;
}

void ui_bar(int row, const char *s)
{
    ui_fill(0, row, UI_COLS, UI_BAR);
    ui_text(0, row, s, UI_BAR);
}

static char *digits(char *s, unsigned long n, int width, int base, char pad)
{
    char tmp[12];
    int k = 0;
    do {
        int d = (int)(n % base);
        tmp[k++] = d < 10 ? '0' + d : 'A' + d - 10;
        n /= base;
    } while (n && k < 11);
    char *p = s;
    while (width-- > k)
        *p++ = pad;
    while (k)
        *p++ = tmp[--k];
    *p = 0;
    return s;
}

char *ui_dec(char *s, unsigned long n, int width) { return digits(s, n, width, 10, ' '); }
char *ui_oct(char *s, unsigned long n, int width) { return digits(s, n, width, 8, '0'); }
char *ui_hex(char *s, unsigned long n, int width) { return digits(s, n, width, 16, '0'); }

int ui_upper(int c)
{
    return c >= 'a' && c <= 'z' ? c - 32 : c;
}

int ui_poll(void)
{
    if (kb_break) {
        kb_break = 0;
        return K_ESC;
    }
    return k_key();
}

int ui_key(void)
{
    int c;
    while ((c = ui_poll()) < 0)
        cpu_wait();             /* (the keyboard interrupts) */
    return c;
}

int ui_input(int col, int row, int w, char *buf, int max, int upper)
{
    int len = 0;
    while (buf[len] && len < max)
        len++;
    buf[len] = 0;
    for (;;) {
        int first = len >= w ? len - w + 1 : 0;
        ui_fill(col, row, w, UI_SEL);
        ui_text(col, row, buf + first, UI_SEL);
        ui_char(col + len - first, row, ' ', UI_TEXT);  /* the cursor */
        int c = ui_key();
        if (c == K_ESC)
            return -1;
        if (c == K_ENTER) {
            ui_fill(col, row, w, UI_TEXT);
            return len;
        }
        if (c == K_BS || c == K_LEFT || c == K_DEL) {
            if (len)
                buf[--len] = 0;
        } else if (c == K_CLR) {
            len = 0;
            buf[0] = 0;
        } else if (c >= ' ' && c < 0177 && len < max) {
            buf[len++] = (char)(upper ? ui_upper(c) : c);
            buf[len] = 0;
        }
    }
}

int ui_yes(int row, const char *question)
{
    ui_fill(0, row, UI_COLS, UI_WARN);
    ui_text(0, row, question, UI_WARN);
    for (;;) {
        int c = ui_upper(ui_key());
        if (c == 'Y' || c == 'N' || c == K_ESC) {
            ui_fill(0, row, UI_COLS, UI_TEXT);
            return c == 'Y';
        }
    }
}

void ui_map(unsigned frame)
{
    KISAR5 = frame << 7;
#ifdef MAPX5
    MAPX5 = frame >> 9;
#endif
}

void ui_unmap(void)
{
    xm_off();
}

unsigned ui_frames(void)
{
    return MAP_NFR;
}

unsigned ui_own_frame(void)
{
    unsigned f = (unsigned)KISAR0 >> 7;
#ifdef MAPX0
    f += (unsigned)MAPX0 << 9;
#endif
    return f;
}
