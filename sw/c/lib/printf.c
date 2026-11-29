/* printf.c - printf pequeño de la libc del uPDP-11
 *
 * Conversiones: %d %i %u %o %x %X %c %s %p %%, con "l" (long), ancho, "-"
 * (a la izquierda) y "0" (relleno con ceros). Sin coma flotante.
 */
#include <stdio.h>

struct out {
    char *buf;                          /* 0: a la consola */
    size_t size, len;
};

static void emit(struct out *o, char c)
{
    if (o->buf) {
        if (o->len + 1 < o->size)
            o->buf[o->len] = c;
    } else {
        putchar(c);
    }
    o->len++;
}

static void pad(struct out *o, int n, char c)
{
    while (n-- > 0)
        emit(o, c);
}

static int format(struct out *o, const char *fmt, va_list ap)
{
    char tmp[12];
    for (; *fmt; fmt++) {
        if (*fmt != '%') {
            emit(o, *fmt);
            continue;
        }
        fmt++;
        int left = 0, zero = 0, width = 0, lng = 0;
        for (;; fmt++) {
            if (*fmt == '-')
                left = 1;
            else if (*fmt == '0')
                zero = 1;
            else
                break;
        }
        while (*fmt >= '0' && *fmt <= '9')
            width = width * 10 + (*fmt++ - '0');
        if (*fmt == 'l') {
            lng = 1;
            fmt++;
        }
        char c = *fmt;
        const char *s = tmp;
        int n = 0, neg = 0;
        unsigned long v;
        unsigned base = 10;
        switch (c) {
        case 'c':
            tmp[0] = (char)va_arg(ap, int);
            n = 1;
            break;
        case 's':
            s = va_arg(ap, const char *);
            if (!s)
                s = "(null)";
            while (s[n])
                n++;
            break;
        case 'd':
        case 'i':
        case 'u':
        case 'o':
        case 'x':
        case 'X':
        case 'p':
            if (c == 'p') {
                v = (unsigned)va_arg(ap, void *);
                base = 8;
                zero = 1;
                if (width < 6)
                    width = 6;
            } else if (lng) {
                long x = va_arg(ap, long);
                if ((c == 'd' || c == 'i') && x < 0) {
                    neg = 1;
                    v = -(unsigned long)x;
                } else {
                    v = (unsigned long)x;
                }
            } else {
                int x = va_arg(ap, int);
                if ((c == 'd' || c == 'i') && x < 0) {
                    neg = 1;
                    v = (unsigned)(-(unsigned)x);
                } else {
                    v = (unsigned)x;
                }
            }
            if (c == 'o')
                base = 8;
            else if (c == 'x' || c == 'X')
                base = 16;
            do {
                unsigned d = (unsigned)(v % base);
                v /= base;
                tmp[sizeof tmp - 1 - n++] = (char)(d < 10 ? '0' + d : (c == 'x' ? 'a' : 'A') + d - 10);
            } while (v);
            s = tmp + sizeof tmp - n;
            break;
        case 0:
            fmt--;
            continue;
        default:                        /* %% y desconocidas: tal cual */
            tmp[0] = c;
            n = 1;
            break;
        }
        int total = n + neg;
        if (!left && !zero)
            pad(o, width - total, ' ');
        if (neg)
            emit(o, '-');
        if (!left && zero)
            pad(o, width - total, '0');
        for (int i = 0; i < n; i++)
            emit(o, s[i]);
        if (left)
            pad(o, width - total, ' ');
    }
    if (o->buf && o->size)
        o->buf[o->len < o->size ? o->len : o->size - 1] = 0;
    return (int)o->len;
}

int vprintf(const char *fmt, va_list ap)
{
    struct out o = { 0, 0, 0 };
    return format(&o, fmt, ap);
}

int printf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = vprintf(fmt, ap);
    va_end(ap);
    return n;
}

int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap)
{
    struct out o = { buf, n, 0 };
    return format(&o, fmt, ap);
}

int snprintf(char *buf, size_t n, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(buf, n, fmt, ap);
    va_end(ap);
    return r;
}

int sprintf(char *buf, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(buf, 077777, fmt, ap);
    va_end(ap);
    return r;
}
