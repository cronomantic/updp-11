/* libc.c - Prueba de la libc del uPDP-11: printf, sprintf, cadenas, strtol
 *
 * Autocomprobable: escribe "bien" y devuelve 0, o el número de la primera
 * comprobación que falla. Lo usan sim/c_check.py (modelo y RTL) y la placa:
 *   python tools/cc.py placa sw/c/pruebas/libc.c
 */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static int n;

static int str(const char *got, const char *want)
{
    n++;
    if (strcmp(got, want) != 0) {
        printf("FALLO %d: \"%s\", esperado \"%s\"\n", n, got, want);
        return 1;
    }
    return 0;
}

static int num(long got, long want)
{
    n++;
    if (got != want) {
        printf("FALLO %d: %ld, esperado %ld\n", n, got, want);
        return 1;
    }
    return 0;
}

int main(void)
{
    char b[64];

#define S(want, ...) do { sprintf(b, __VA_ARGS__); if (str(b, want)) return n; } while (0)
#define N(got, want) do { if (num((got), (want))) return n; } while (0)

    S("0 1 -1 32767 -32768", "%d %d %d %d %d", 0, 1, -1, 32767, -32767 - 1);
    S("65535 177777 ffff FFFF", "%u %o %x %X", 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF);
    S("[   42] [42   ] [00042] [-0042]", "[%5d] [%-5d] [%05d] [%05d]", 42, 42, 42, -42);
    S("2147483647 -2147483648", "%ld %ld", 2147483647L, -2147483647L - 1);
    S("4294967295 37777777777 ffffffff", "%lu %lo %lx", 0xFFFFFFFFUL, 0xFFFFFFFFUL, 0xFFFFFFFFUL);
    S("123456789", "%ld", 123456789L);
    S("x hola (null) %", "%c %s %s %%", 'x', "hola", (char *)0);
    S("001000", "%p", (void *)01000);
    N(snprintf(b, 5, "%s", "abcdefgh"), 8);
    N(strcmp(b, "abcd"), 0);

    N((long)strlen("uPDP-11"), 7);
    strcpy(b, "abc");
    strcat(b, "def");
    if (str(b, "abcdef"))
        return n;
    N(strcmp("abc", "abd") < 0, 1);
    N(strncmp("abcx", "abcy", 3), 0);
    N(strchr("hola", 'l') - (char *)"hola" >= 0, 1);
    N(memcmp("abc", "abc", 3), 0);
    memset(b, 'z', 10);
    b[10] = 0;
    if (str(b, "zzzzzzzzzz"))
        return n;
    memcpy(b, "0123456789", 11);
    memmove(b + 2, b, 5);
    if (str(b, "0101234789"))
        return n;

    N(atoi("-1234"), -1234);
    N(strtol("0x7fff", 0, 0), 32767);
    N(strtol("0177777", 0, 0), 65535);
    N(atol("-2147483647"), -2147483647L);
    N((long)strtoul("4294967295", 0, 10), (long)0xFFFFFFFFUL);
    N(abs(-5) + labs(-70000L), 70005);

    printf("bien: %d comprobaciones de la libc\n", n);
    return 0;
}
