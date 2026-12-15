/* text.c - Edit: the text with its gap (text.h) */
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
