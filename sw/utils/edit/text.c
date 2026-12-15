/* text.c - Edit: the text with its gap (text.h) */
#include <string.h>
#include "disk.h"
#include "text.h"

static unsigned gap, gap_end = TEXT_MAX;        /* the gap: from gap up to gap_end */

void tx_loaded(unsigned len)
{
    /* (the gap after it all: nothing to move) */
    gap = len;
    gap_end = TEXT_MAX;
}

unsigned tx_len(void)
{
    return TEXT_MAX - (gap_end - gap);
}

int tx_get(unsigned pos)
{
    return *scr_at(pos < gap ? pos : pos + (gap_end - gap));
}

void tx_read(unsigned pos, char *to, unsigned n)
{
    if (pos < gap) {
        unsigned k = gap - pos < n ? gap - pos : n;
        scr_get(0, pos, to, k);
        pos += k;
        to += k;
        n -= k;
    }
    scr_get(0, pos + (gap_end - gap), to, n);
}

/* n characters of the scratch from src to dst; up: from the first chunk, else
   from the last (they may overlap: each chunk is read before it is written
   over) */
#define CHUNK 256
static void slide(unsigned dst, unsigned src, unsigned n, int up)
{
    static char buf[CHUNK];
    while (n) {
        unsigned k = n < CHUNK ? n : CHUNK;
        scr_get(0, up ? src : src + n - k, buf, k);
        scr_put(0, up ? dst : dst + n - k, buf, k);
        n -= k;
        if (up) {
            src += k;
            dst += k;
        }
    }
}

/* the gap to pos */
static void gap_to(unsigned pos)
{
    unsigned n;
    if (pos < gap) {
        n = gap - pos;
        gap_end -= n;
        gap = pos;
        slide(gap_end, gap, n, 0);
    } else if (pos > gap) {
        n = pos - gap;
        slide(gap, gap_end, n, 1);
        gap += n;
        gap_end += n;
    }
}

int tx_insert(unsigned pos, const char *s, unsigned n)
{
    if (n > gap_end - gap)
        return -1;
    gap_to(pos);
    scr_put(0, gap, s, n);
    gap += n;
    return 0;
}

void tx_delete(unsigned pos, unsigned n)
{
    gap_to(pos);
    gap_end += n;
}

void tx_together(void)
{
    gap_to(tx_len());
    scr_unmap();
}

unsigned tx_bol(unsigned pos)
{
    while (pos && tx_get(pos - 1) != '\n')
        pos--;
    return pos;
}

unsigned tx_eol(unsigned pos)
{
    unsigned end = tx_len();
    while (pos < end && tx_get(pos) != '\n')
        pos++;
    return pos;
}

static int fold(int c)
{
    return c >= 'a' && c <= 'z' ? c - 32 : c;
}

unsigned tx_find(unsigned from, unsigned to, const char *s)
{
    unsigned n = strlen(s), end = tx_len();
    if (!n || n > end)
        return TX_NONE;
    end -= n - 1;                       /* (past the last place for it) */
    if (to > end)
        to = end;
    int first = fold(s[0] & 0377);
    for (; from < to; from++) {
        if (fold(tx_get(from)) != first)
            continue;
        unsigned k = 1;
        while (k < n && fold(tx_get(from + k)) == fold(s[k] & 0377))
            k++;
        if (k == n)
            return from;
    }
    return TX_NONE;
}
