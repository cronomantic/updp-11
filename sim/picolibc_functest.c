/* picolibc_functest.c - the common test of the C libraries' evaluation
 * (2026-12-04), now part of the test picolibc (sim/picolibc_check.py): the
 * same checks at 16-bit int. Prints "FAIL n: what" for each failed check and
 * ends with the number of failures as the exit code. */
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#ifndef NO_SETJMP
#include <setjmp.h>
#endif
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fails, n;
#ifdef TRACE
#define TR() printf("@%d\n", __LINE__)
#else
#define TR() (void)0
#endif
#define CHECK(c) do { TR(); n++; if (!(c)) { fails++; printf("FAIL %d: %s\n", __LINE__, #c); } } while (0)
#define SAME(buf, want) do { n++; if (strcmp(buf, want)) { fails++; \
    printf("FAIL %d: \"%s\", want \"%s\"\n", __LINE__, buf, want); } } while (0)

static int cmp(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}

#ifndef NO_SETJMP
static jmp_buf jb;
static void jump(int v) { longjmp(jb, v); }
#endif

int main(void)
{
    char b[128];

    /* the sizes of the types (a 16-bit int machine) */
    CHECK(sizeof(int) == 2 && sizeof(long) == 4 && sizeof(long long) == 8 && sizeof(void *) == 2);
    CHECK(INT_MAX == 32767 && INT_MIN == -32767 - 1 && UINT_MAX == 65535u);
    CHECK(LONG_MAX == 2147483647L && SIZE_MAX == 65535u);

    /* printf, integers */
    sprintf(b, "%d %d %u %x %X %o", 0, INT_MIN, 65535u, 0xbeefu, 0xbeefu, 0177777u);
    SAME(b, "0 -32768 65535 beef BEEF 177777");
    sprintf(b, "%ld %lu %lx", -2147483647L - 1, 4294967295UL, 0x12345678UL);
    SAME(b, "-2147483648 4294967295 12345678");
    sprintf(b, "%lld %llu", -9223372036854775807LL - 1, 18446744073709551615ULL);
    SAME(b, "-9223372036854775808 18446744073709551615");
    sprintf(b, "[%5d][%-5d][%05d][%+d][% d][%.3d]", 42, 42, 42, 42, 42, 7);
    SAME(b, "[   42][42   ][00042][+42][ 42][007]");
    sprintf(b, "[%s][%10s][%-4s][%.2s][%c][%%]", "abc", "right", "l", "xyz", 'Q');
    SAME(b, "[abc][     right][l   ][xy][Q][%]");
    sprintf(b, "%#x %#o %hhd %hd %zu", 255u, 8u, 300, (int)(short)-2, (size_t)65535u);
    SAME(b, "0xff 010 44 -2 65535");
    CHECK(snprintf(b, 5, "%ld", 123456L) == 6 && strcmp(b, "1234") == 0);

#ifndef NO_SCANF
    /* scanf, strtol, atoi */
    int i1 = 0, i2 = 0;
    long l1 = 0;
    unsigned u1 = 0;
    char w[16];
    CHECK(sscanf("  -123 456 70000 ffff word", "%d %d %ld %x %15s", &i1, &i2, &l1, &u1, w) == 5);
    CHECK(i1 == -123 && i2 == 456 && l1 == 70000L && u1 == 0xffffu && strcmp(w, "word") == 0);
    char *end;
    CHECK(strtol("-2147483648", &end, 10) == LONG_MIN && *end == 0);
    errno = 0;
    CHECK(strtol("99999999999", NULL, 10) == LONG_MAX && errno == ERANGE);
    CHECK(strtoul("0x1F", NULL, 16) == 31 && strtoul("777", NULL, 8) == 511);
    CHECK(atoi("  42x") == 42 && atol("-100000") == -100000L);
    CHECK(strtoll("-9000000000", NULL, 10) == -9000000000LL);

#endif
    /* strings and memory */
    strcpy(b, "hello");
    strcat(b, ", world");
    CHECK(strlen(b) == 12 && strcmp(b, "hello, world") == 0);
    CHECK(strchr(b, 'w') == b + 7 && strrchr(b, 'o') == b + 8 && strstr(b, "wor") == b + 7);
    CHECK(strncmp("abcd", "abce", 3) == 0 && strcmp("a", "b") < 0 && memcmp("ab", "aa", 2) > 0);
    memset(b, 'x', 10);
    b[10] = 0;
    CHECK(strspn(b, "x") == 10);
    memmove(b + 2, b, 5);
    CHECK(b[9] == 'x');
    CHECK(strtok(strcpy(b, "a,b;c"), ",;") && strcmp(b, "a") == 0);

    /* ctype */
    CHECK(isdigit('7') && !isdigit('a') && isalpha('Z') && isspace('\t') && toupper('q') == 'Q');

    /* qsort, bsearch */
    int v[] = { 5, -3, 32767, 0, INT_MIN, 12, 7 };
    qsort(v, 7, sizeof v[0], cmp);
    CHECK(v[0] == INT_MIN && v[1] == -3 && v[6] == 32767);
    int key = 12;
    CHECK(bsearch(&key, v, 7, sizeof v[0], cmp) == &v[5]);

    /* malloc */
    char *p = malloc(1000), *q = malloc(15000);
    CHECK(p && q);
    if (p && q) {
        memset(q, 0x55, 15000);
        free(p);
        p = malloc(500);
        CHECK(p != NULL);
        q = realloc(q, 16000);
        CHECK(q && q[14999] == 0x55);
    }
    free(p);
    free(q);
    CHECK(malloc(60000u) == NULL);
    int *z = calloc(100, sizeof(int));
    CHECK(z && z[0] == 0 && z[99] == 0);
    free(z);

#ifndef NO_SETJMP
    /* setjmp */
    volatile int k = 0;
    int r = setjmp(jb);
    if (r == 0) {
        k = 1;
        jump(7);
    }
    CHECK(r == 7 && k == 1);
#endif

    /* long arithmetic in the library's own helpers */
    CHECK(labs(-70000L) == 70000L && ldiv(1000000L, 7).rem == 1000000L % 7);

#ifndef NO_FILES
    /* files (on the evaluation kernel's RAM file system) */
    FILE *f = fopen("t.txt", "w");
    CHECK(f != NULL);
    if (f) {
        fprintf(f, "line %d\n%ld\n", 1, 123456L);
        fputs("end\n", f);
        CHECK(fclose(f) == 0);
    }
    f = fopen("t.txt", "r");
    CHECK(f != NULL);
    if (f) {
        CHECK(fgets(b, sizeof b, f) && strcmp(b, "line 1\n") == 0);
        CHECK(fscanf(f, "%ld", &l1) == 1 && l1 == 123456L);
        CHECK(fseek(f, 0, SEEK_SET) == 0 && fgetc(f) == 'l');
        fclose(f);
    }
    CHECK(remove("t.txt") == 0 && fopen("t.txt", "r") == NULL);
#endif

    printf("%d checks, %d failed\n", n, fails);
    return fails;
}
