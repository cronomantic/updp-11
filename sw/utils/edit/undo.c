/* undo.c - Edit: the changes of the text, kept so as to undo them (undo.h)
 *
 * A record: how it was (1), the position (2) and the number of characters (2);
 * the characters, if they were deleted; and the record's length (2), to go
 * back from the end.
 */
#include "disk.h"
#include "text.h"
#include "undo.h"

#define REGION 1
#define LOG_MAX 0xffffu
#define HEAD 5
#define EXTRA (HEAD + 2)

#define DELETED 1               /* (else inserted) */
#define JOINED 2                /* with the one before: the same group */
#define AFTER 4

static unsigned used;           /* the log's length */
static int begun;               /* the group has records */
static int lost;                /* the group does not fit: none of it is kept */
static char buf[256];

static unsigned get2(const unsigned char *p) { return p[0] | p[1] << 8; }

void ud_clear(void)
{
    used = begun = lost = 0;
}

void ud_group(void)
{
    begun = lost = 0;
}

/* Room for need bytes more: the oldest groups go, a quarter of the log at
   least (they are not let go one by one, as the rest moves) */
static int room(unsigned need)
{
    unsigned at = 0, want;
    unsigned char h[HEAD];
    if (need <= LOG_MAX - used)
        return 1;
    want = need - (LOG_MAX - used);
    if (want < LOG_MAX / 4)
        want = LOG_MAX / 4;
    while (at < used) {
        scr_get(REGION, at, h, HEAD);
        if (at >= want && !(h[0] & JOINED))
            break;
        at += EXTRA + (h[0] & DELETED ? get2(h + 3) : 0);
    }
    if (at >= used) {                   /* (all of it, this group too if it has begun) */
        used = 0;
        return !begun;
    }
    used -= at;
    for (unsigned k = 0, n; k < used; k += n) {
        n = used - k < sizeof buf ? used - k : sizeof buf;
        scr_get(REGION, at + k, buf, n);
        scr_put(REGION, k, buf, n);
    }
    return need <= LOG_MAX - used;
}

static void record(int how, unsigned pos, unsigned n)
{
    unsigned chars = how & DELETED ? n : 0;
    unsigned char h[HEAD];
    if (lost)
        return;
    if (chars > LOG_MAX - EXTRA || !room(EXTRA + chars)) {
        used = 0;
        lost = 1;
        return;
    }
    h[0] = how | (begun ? JOINED : 0);
    h[1] = pos;
    h[2] = pos >> 8;
    h[3] = n;
    h[4] = n >> 8;
    scr_put(REGION, used, h, HEAD);
    used += HEAD;
    for (unsigned k = 0, m; k < chars; k += m) {
        m = chars - k < sizeof buf ? chars - k : sizeof buf;
        tx_read(pos + k, buf, m);
        scr_put(REGION, used, buf, m);
        used += m;
    }
    chars += EXTRA;
    h[0] = chars;
    h[1] = chars >> 8;
    scr_put(REGION, used, h, 2);
    used += 2;
    begun = 1;
}

int ud_insert(unsigned pos, const char *s, unsigned n)
{
    if (tx_insert(pos, s, n) < 0)
        return -1;
    record(0, pos, n);
    return 0;
}

void ud_delete(unsigned pos, unsigned n, int after)
{
    record(DELETED | (after ? AFTER : 0), pos, n);
    tx_delete(pos, n);
}

int ud_undo(unsigned *cur)
{
    unsigned char h[HEAD];
    if (!used)
        return 0;
    do {
        scr_get(REGION, used - 2, h, 2);
        used -= get2(h);
        scr_get(REGION, used, h, HEAD);
        unsigned pos = get2(h + 1), n = get2(h + 3);
        *cur = pos;
        if (h[0] & DELETED) {
            for (unsigned k = 0, m; k < n; k += m) {
                m = n - k < sizeof buf ? n - k : sizeof buf;
                scr_get(REGION, used + HEAD + k, buf, m);
                tx_insert(pos + k, buf, m);
            }
            if (h[0] & AFTER)
                *cur += n;
        } else
            tx_delete(pos, n);
    } while (h[0] & JOINED);
    ud_group();
    return 1;
}
