/* screen.c - VGA text screen and PS/2 keyboard of the Xyloni
 *
 *   python tools/cc.py board sw/c/examples/screen.c --soc sw/socs/xyloni
 *
 * Draws on the screen (40x30) a title, the 16-color palette, the whole font
 * (256 characters) and some block graphics, and defines three user characters
 * (C0-C2: a ship, an alien and a face) that replace the first sextants when
 * UCH is set. Then it writes at the bottom what is typed (set 2 scan codes
 * translated to ASCII, with shift) and prints on the console the bytes that
 * arrive from the keyboard. ESC quits.
 */
#include <stdio.h>
#include <updp11.h>

#define SCREEN ((volatile uint16_t *)&VGA_SCREEN)
#define COLOR(ink, paper) ((uint16_t)(((paper) << 12) | ((ink) << 8)))

static void put(int x, int y, uint8_t c, uint16_t color)
{
    SCREEN[y * VGA_COLS + x] = color | c;
}

static void text(int x, int y, const char *s, uint16_t color)
{
    while (*s)
        put(x++, y, (uint8_t)*s++, color);
}

/* Set 2: scan code -> ASCII (unshifted), just enough to type */
static const char keymap[0x80] = {
    [0x1C] = 'a', [0x32] = 'b', [0x21] = 'c', [0x23] = 'd', [0x24] = 'e', [0x2B] = 'f',
    [0x34] = 'g', [0x33] = 'h', [0x43] = 'i', [0x3B] = 'j', [0x42] = 'k', [0x4B] = 'l',
    [0x3A] = 'm', [0x31] = 'n', [0x44] = 'o', [0x4D] = 'p', [0x15] = 'q', [0x2D] = 'r',
    [0x1B] = 's', [0x2C] = 't', [0x3C] = 'u', [0x2A] = 'v', [0x1D] = 'w', [0x22] = 'x',
    [0x35] = 'y', [0x1A] = 'z', [0x45] = '0', [0x16] = '1', [0x1E] = '2', [0x26] = '3',
    [0x25] = '4', [0x2E] = '5', [0x36] = '6', [0x3D] = '7', [0x3E] = '8', [0x46] = '9',
    [0x29] = ' ', [0x5A] = '\r', [0x66] = '\b', [0x41] = ',', [0x49] = '.', [0x4A] = '-',
    [0x4C] = 0x15, /* n with tilde (ñ) */
};

/* User characters: 8 rows each, bit 7 is the leftmost dot */
static const uint8_t user_chars[3][8] = {
    {0x18, 0x18, 0x3C, 0x7E, 0xFF, 0xFF, 0x24, 0x42},   /* ship */
    {0x24, 0x3C, 0x7E, 0xDB, 0xFF, 0x5A, 0x81, 0x42},   /* alien */
    {0x3C, 0x42, 0xA5, 0x81, 0xA5, 0x99, 0x42, 0x3C},   /* face */
};

static void define(void)
{
    int c, r;

    VGA_UADR = 0;                       /* code C0, row 0; auto-increments */
    for (c = 0; c < 3; c++)
        for (r = 0; r < 8; r++)
            VGA_UDAT = user_chars[c][r];
    VGA_CSR = VGA_UCH;                  /* C0-FF from the user characters */
}

static uint8_t key(void)
{
    while (!(KBD_CSR & PS2_DONE))
        ;
    return (uint8_t)KBD_BUF;    /* reading BUF clears DONE */
}

int main(void)
{
    int i, x, y, cx = 0, cy = 26, release = 0, shift = 0;
    uint16_t normal = COLOR(COLOR_WHITE, COLOR_BLUE);

    for (i = 0; i < VGA_COLS * VGA_ROWS; i++)
        SCREEN[i] = normal | ' ';
    text(1, 0, "uPDP-11 on the Xyloni: 40x30, 16 colors", COLOR(COLOR_YELLOW, COLOR_BLUE));
    for (i = 0; i < 16; i++) {                      /* palette */
        put(4 + 2 * i, 2, 0x7F, COLOR(i, COLOR_BLUE));
        put(5 + 2 * i, 2, 0x7F, COLOR(i, COLOR_BLUE));
    }
    for (y = 0; y < 16; y++)                        /* the font */
        for (x = 0; x < 16; x++)
            put(4 + 2 * x, 4 + y, (uint8_t)(y * 16 + x), COLOR(COLOR_WHITE, COLOR_BLACK));
    for (i = 0; i < 64; i++)                        /* sextants in color */
        put((i % 32) + 4, 21 + i / 32, (uint8_t)(0xC0 + i),
            COLOR(9 + (i % 7), COLOR_BLACK));
    define();
    text(1, 23, "User:", normal);
    for (i = 0; i < 3; i++)
        put(10 + 2 * i, 23, (uint8_t)(VGA_USER + i), COLOR(10 + 2 * i, COLOR_BLUE));
    text(1, 24, "Type (ESC ends):", normal);
    put(cx, cy, '_', normal);

    printf("Screen ready; type (ESC ends)\n");
    for (;;) {
        uint16_t b = key();
        printf("%02x ", b & 0xFF);
        if (b & PS2_ERROR)
            printf("(error %06o) ", b);
        b &= 0xFF;
        if (b == 0xF0) {                            /* release: the next code */
            release = 1;
            continue;
        }
        if (b == 0xE0)
            continue;
        if (b == 0x12 || b == 0x59) {               /* shift */
            shift = !release;
            release = 0;
            continue;
        }
        if (release) {
            release = 0;
            continue;
        }
        if (b == 0x76)                              /* ESC */
            break;
        if (b < 0x80 && keymap[b]) {
            char c = keymap[b];
            put(cx, cy, ' ', normal);
            if (c == '\r' || cx >= 39) {
                cx = 0;
                if (++cy > 29)
                    cy = 26;
            } else if (c == '\b') {
                if (cx > 0)
                    cx--;
            } else {
                if (shift && c >= 'a' && c <= 'z')
                    c -= 32;
                else if (shift && c == 0x15)
                    c = 0x16;                       /* capital N with tilde (Ñ) */
                put(cx++, cy, (uint8_t)c, COLOR(COLOR_YELLOW, COLOR_BLUE));
            }
            put(cx, cy, '_', normal);
        }
    }
    printf("\nend\n");
    return 0;
}
