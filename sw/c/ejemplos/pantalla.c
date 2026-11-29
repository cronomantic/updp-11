/* pantalla.c - Pantalla de texto VGA y teclado PS/2 de la Xyloni
 *
 *   python tools/cc.py placa sw/c/ejemplos/pantalla.c --soc sw/socs/xyloni
 *
 * Dibuja en la pantalla (40x30) un título, la paleta de 16 colores, la fuente
 * entera (256 caracteres) y unos semigráficos, y define tres caracteres de
 * usuario (C0-C2: una nave, un marciano y una cara) que sustituyen a los
 * primeros sextantes al poner UCH. Luego escribe abajo lo que se
 * teclea (códigos del juego 2 traducidos a ASCII, con mayúsculas) y saca por la
 * consola los bytes que llegan del teclado. ESC termina.
 */
#include <stdio.h>
#include <updp11.h>

#define PANT ((volatile uint16_t *)&VGA_PANT)
#define COLOR(tinta, fondo) ((uint16_t)(((fondo) << 12) | ((tinta) << 8)))

static void pon(int x, int y, uint8_t c, uint16_t color)
{
    PANT[y * VGA_COLUMNAS + x] = color | c;
}

static void texto(int x, int y, const char *s, uint16_t color)
{
    while (*s)
        pon(x++, y, (uint8_t)*s++, color);
}

/* Juego 2: código -> ASCII (sin mayúsculas), lo justo para escribir */
static const char tabla[0x80] = {
    [0x1C] = 'a', [0x32] = 'b', [0x21] = 'c', [0x23] = 'd', [0x24] = 'e', [0x2B] = 'f',
    [0x34] = 'g', [0x33] = 'h', [0x43] = 'i', [0x3B] = 'j', [0x42] = 'k', [0x4B] = 'l',
    [0x3A] = 'm', [0x31] = 'n', [0x44] = 'o', [0x4D] = 'p', [0x15] = 'q', [0x2D] = 'r',
    [0x1B] = 's', [0x2C] = 't', [0x3C] = 'u', [0x2A] = 'v', [0x1D] = 'w', [0x22] = 'x',
    [0x35] = 'y', [0x1A] = 'z', [0x45] = '0', [0x16] = '1', [0x1E] = '2', [0x26] = '3',
    [0x25] = '4', [0x2E] = '5', [0x36] = '6', [0x3D] = '7', [0x3E] = '8', [0x46] = '9',
    [0x29] = ' ', [0x5A] = '\r', [0x66] = '\b', [0x41] = ',', [0x49] = '.', [0x4A] = '-',
    [0x4C] = 0x15, /* ñ */
};

/* Caracteres de usuario: 8 filas cada uno, el bit 7 es el punto de la izquierda */
static const uint8_t propios[3][8] = {
    {0x18, 0x18, 0x3C, 0x7E, 0xFF, 0xFF, 0x24, 0x42},   /* nave */
    {0x24, 0x3C, 0x7E, 0xDB, 0xFF, 0x5A, 0x81, 0x42},   /* marciano */
    {0x3C, 0x42, 0xA5, 0x81, 0xA5, 0x99, 0x42, 0x3C},   /* cara */
};

static void define(void)
{
    int c, f;

    VGA_UADR = 0;                       /* el código C0, fila 0; avanza solo */
    for (c = 0; c < 3; c++)
        for (f = 0; f < 8; f++)
            VGA_UDAT = propios[c][f];
    VGA_CSR = VGA_UCH;                  /* C0-FF de los caracteres de usuario */
}

static uint8_t tecla(void)
{
    while (!(TECLADO_CSR & PS2_DONE))
        ;
    return (uint8_t)TECLADO_BUF;    /* leer BUF borra DONE */
}

int main(void)
{
    int i, x, y, cx = 0, cy = 26, solta = 0, mayus = 0;
    uint16_t normal = COLOR(COLOR_BLANCO, COLOR_AZUL);

    for (i = 0; i < VGA_COLUMNAS * VGA_FILAS; i++)
        PANT[i] = normal | ' ';
    texto(1, 0, "uPDP-11 en la Xyloni: 40x30, 16 colores", COLOR(COLOR_AMARILLO, COLOR_AZUL));
    for (i = 0; i < 16; i++) {                      /* paleta */
        pon(4 + 2 * i, 2, 0x7F, COLOR(i, COLOR_AZUL));
        pon(5 + 2 * i, 2, 0x7F, COLOR(i, COLOR_AZUL));
    }
    for (y = 0; y < 16; y++)                        /* la fuente */
        for (x = 0; x < 16; x++)
            pon(4 + 2 * x, 4 + y, (uint8_t)(y * 16 + x), COLOR(COLOR_BLANCO, COLOR_NEGRO));
    for (i = 0; i < 64; i++)                        /* sextantes en color */
        pon((i % 32) + 4, 21 + i / 32, (uint8_t)(0xC0 + i),
            COLOR(9 + (i % 7), COLOR_NEGRO));
    define();
    texto(1, 23, "Propios:", normal);
    for (i = 0; i < 3; i++)
        pon(10 + 2 * i, 23, (uint8_t)(VGA_USUARIO + i), COLOR(10 + 2 * i, COLOR_AZUL));
    texto(1, 24, "Escribe (ESC termina):", normal);
    pon(cx, cy, '_', normal);

    printf("Pantalla lista; teclea (ESC termina)\n");
    for (;;) {
        uint16_t b = tecla();
        printf("%02x ", b & 0xFF);
        if (b & PS2_ERROR)
            printf("(error %06o) ", b);
        b &= 0xFF;
        if (b == 0xF0) {                            /* soltar: lo que sigue */
            solta = 1;
            continue;
        }
        if (b == 0xE0)
            continue;
        if (b == 0x12 || b == 0x59) {               /* mayúsculas */
            mayus = !solta;
            solta = 0;
            continue;
        }
        if (solta) {
            solta = 0;
            continue;
        }
        if (b == 0x76)                              /* ESC */
            break;
        if (b < 0x80 && tabla[b]) {
            char c = tabla[b];
            pon(cx, cy, ' ', normal);
            if (c == '\r' || cx >= 39) {
                cx = 0;
                if (++cy > 29)
                    cy = 26;
            } else if (c == '\b') {
                if (cx > 0)
                    cx--;
            } else {
                if (mayus && c >= 'a' && c <= 'z')
                    c -= 32;
                else if (mayus && c == 0x15)
                    c = 0x16;                       /* Ñ */
                pon(cx++, cy, (uint8_t)c, COLOR(COLOR_AMARILLO, COLOR_AZUL));
            }
            pon(cx, cy, '_', normal);
        }
    }
    printf("\nfin\n");
    return 0;
}
