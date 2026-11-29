/* console.c - Input and output on the DL11 console, by polling */
#include <stdio.h>
#include <updp11.h>

static void tx(int c)
{
    while (!(XCSR & CSR_READY))
        ;
    XBUF = (uint16_t)(c & 0377);
}

int putchar(int c)
{
    if (c == '\n')
        tx('\r');
    tx(c);
    return c & 0377;
}

int getchar(void)
{
    while (!(RCSR & CSR_DONE))
        ;
    return RBUF & 0377;
}

int fputs_con(const char *s)
{
    int n = 0;
    while (*s) {
        putchar(*s++);
        n++;
    }
    return n;
}

int puts(const char *s)
{
    int n = fputs_con(s);
    putchar('\n');
    return n + 1;
}

char *gets_s(char *buf, size_t n)
{
    size_t k = 0;
    for (;;) {
        int c = getchar();
        if (c == '\r' || c == '\n') {
            putchar('\n');
            break;
        }
        if (c == 010 || c == 0177) {            /* backspace, DEL */
            if (k > 0) {
                k--;
                fputs_con("\b \b");
            }
        } else if (k + 1 < n && c >= ' ') {
            buf[k++] = (char)c;
            putchar(c);
        }
    }
    buf[k] = 0;
    return buf;
}
