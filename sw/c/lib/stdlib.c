/* stdlib.c - Utilidades de la libc del uPDP-11 */
#include <stdlib.h>

int abs(int x) { return x < 0 ? -x : x; }
long labs(long x) { return x < 0 ? -x : x; }

static int digit(char c, int base)
{
    int d;
    if (c >= '0' && c <= '9')
        d = c - '0';
    else if (c >= 'a' && c <= 'z')
        d = c - 'a' + 10;
    else if (c >= 'A' && c <= 'Z')
        d = c - 'A' + 10;
    else
        return -1;
    return d < base ? d : -1;
}

unsigned long strtoul(const char *s, char **end, int base)
{
    while (*s == ' ' || *s == '\t')
        s++;
    if ((base == 0 || base == 16) && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
        s += 2;
        base = 16;
    } else if (base == 0) {
        base = (s[0] == '0') ? 8 : 10;
    }
    unsigned long v = 0;
    int d;
    while ((d = digit(*s, base)) >= 0) {
        v = v * (unsigned)base + (unsigned)d;
        s++;
    }
    if (end)
        *end = (char *)s;
    return v;
}

long strtol(const char *s, char **end, int base)
{
    while (*s == ' ' || *s == '\t')
        s++;
    int neg = 0;
    if (*s == '-' || *s == '+')
        neg = (*s++ == '-');
    unsigned long v = strtoul(s, end, base);
    return neg ? -(long)v : (long)v;
}

long atol(const char *s) { return strtol(s, 0, 10); }
int atoi(const char *s) { return (int)strtol(s, 0, 10); }

static unsigned long seed = 1;

void srand(unsigned s) { seed = s; }

int rand(void)
{
    seed = seed * 1103515245UL + 12345UL;
    return (int)((seed >> 16) & RAND_MAX);
}

void abort(void) { exit(-1); }
