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

/* n characters of the scratch from src to dst, which do not overlap or do it
   so that each chunk is read before it is written over; up: from the first
   chunk, else from the last */
#define CHUNK 256
static void slide(unsigned dst, unsigned src, unsigned n, int up)
{
    static char buf[CHUNK];
    while (n) {
        unsigned k = n < CHUNK ? n : CHUNK;
        unsigned s = up ? src : src + n - k, d = up ? dst : dst + n - k;
        for (int part = 0; part < 2; part++) {  /* (no further than its frame) */
            unsigned at = part ? d : s;
            for (unsigned i = 0; i < k; ) {
                unsigned room = 020000 - ((at + i) & 017777);
                unsigned m = k - i < room ? k - i : room;
                char *p = (char *)scr_at(at + i);
                if (part)
                    memcpy(p, buf + i, m);
                else
                    memcpy(buf + i, p, m);
                i += m;
            }
        }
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

int tx_insert(unsigned pos, int c)
{
    if (gap == gap_end)
        return -1;
    gap_to(pos);
    *scr_at(gap++) = (unsigned char)c;
    return 0;
}

void tx_delete(unsigned pos)
{
    gap_to(pos);
    gap_end++;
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
