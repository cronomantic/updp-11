/* edit_model.c - Edit's text and its undo (sw/utils/edit/text.c, undo.c) against
 * plain arrays, on the PC (test "utils", sim/utils_check.py). The regions of
 * the extra memory are seen a frame at a time, as through page 5: what is not
 * mapped is garbage.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "disk.h"
#include "text.h"
#include "undo.h"
static unsigned char mem[3][65536], win[8192]; static int fr = -1, rg;
void scr_unmap(void) { if (fr >= 0) memcpy(mem[rg] + fr * 8192, win, 8192); memset(win, 0xEE, 8192); fr = -1; }
static unsigned char *at(int r, unsigned off) { if (off > 65535) { printf("region %d, offset %u\n", r, off); exit(1); }
    if ((int)(off >> 13) != fr || r != rg) { scr_unmap(); rg = r; fr = off >> 13; memcpy(win, mem[r] + fr * 8192, 8192); } return win + (off & 8191); }
volatile unsigned char *scr_at(unsigned off) { return at(0, off); }
void scr_get(int r, unsigned off, void *to, unsigned n) { for (unsigned k = 0; k < n; k++) ((char *)to)[k] = *at(r, off + k); }
void scr_put(int r, unsigned off, const void *from, unsigned n) { for (unsigned k = 0; k < n; k++) *at(r, off + k) = ((const char *)from)[k]; }
static unsigned char m[70000]; static unsigned n;
#define H 4000
static unsigned char *snap[H]; static unsigned slen[H]; static int ns;        /* the text before each group */
static void die(const char *w, long k) { printf("%s at %ld\n", w, k); exit(1); }
static void same(const char *w, long k) { if (tx_len() != n) die(w, k); for (unsigned i = 0; i < n; i++) if (tx_get(i) != m[i]) die(w, k); }
static unsigned rnd(unsigned k) { return k ? (unsigned)((rand() * 32768L + rand()) % k) : 0; }
static void ins(unsigned p, const char *s, unsigned k) { int full = n + k > TEXT_MAX; if ((ud_insert(p, s, k) < 0) != full) die("full", k);
    if (!full) { memmove(m + p + k, m + p, n - p); memcpy(m + p, s, k); n += k; } }
static void del(unsigned p, unsigned k) { ud_delete(p, k, rand() & 1); memmove(m + p, m + p + k, n - p - k); n -= k; }
int main(void)
{
    long undone = 0, groups = 0, gone = 0; char s[300];
    srand(11);
    for (int round = 0; round < 40; round++) {
        n = round % 4 == 0 ? TEXT_MAX - rnd(300) : rnd(round % 4 == 1 ? 50 : 60000);
        for (unsigned i = 0; i < n; i++) m[i] = rand() % 23 ? 'a' + rand() % 26 : '\n';
        scr_unmap(); memcpy(mem[0], m, n); tx_loaded(n); ud_clear(); ns = 0;
        for (long g = 0; g < 300; g++) {
            if (rand() % 4 == 0 && ns) {
                unsigned c;
                if (!ud_undo(&c)) { gone++; ns = 0; continue; }         /* (forgotten: too old) */
                ns--; n = slen[ns]; memcpy(m, snap[ns], n); same("undo", g); if (c > n) die("cursor", g); undone++;
                continue;
            }
            unsigned before = n; unsigned char *t = malloc(n + 1); memcpy(t, m, n);
            ud_group(); int k = rand() % 30 == 0 ? 400 : rand() % 4 + 1, changed = 0;
            while (k--) {
                unsigned p = rnd(n + 1), q;
                if (rand() % 2) { q = rand() % 5 ? 1 : 1 + rnd(256); for (unsigned i = 0; i < q; i++) s[i] = rand() % 9 ? 'A' + rand() % 26 : '\n'; unsigned o = n; ins(p, s, q); changed |= n != o; }
                else if (p < n) { q = rand() % 5 ? 1 : rand() % 8 ? 1 + rnd(n - p > 500 ? 500 : n - p) : 1 + rnd(n - p); del(p, q); changed = 1; }
            }
            same("edit", g); groups++;
            if (changed) { if (ns == H) die("history", g); snap[ns] = t; slen[ns++] = before; } else free(t);
        }
    }
    for (int r = 0; r < 20000; r++) {                           /* tx_find against a plain search */
        if (r % 200 == 0) {
            n = rnd(300);
            for (unsigned i = 0; i < n; i++) m[i] = "abAB\n"[rand() % 5];
            scr_unmap(); memcpy(mem[0], m, n); tx_loaded(n);
            if (n) { unsigned q = rnd(n); char c = m[q]; tx_delete(q, 1); tx_insert(q, &c, 1); }
        }
        char w[5]; int len = rand() % 4;
        for (int i = 0; i < len; i++) w[i] = "abAB"[rand() % 4];
        w[len] = 0;
        unsigned f = rnd(310), t = rnd(310), e = TX_NONE;
        for (unsigned i = f; len && i < t && i + len <= n; i++) {
            int k = 0;
            while (k < len && m[i + k] != '\n' && (m[i + k] | 32) == (w[k] | 32)) k++;
            if (k == len) { e = i; break; }
        }
        if (tx_find(f, t, w) != e) die("find", r);
    }
    printf("text.c, undo.c: %ld groups of changes, %ld undone, as the model (%ld times the rest was forgotten); 20000 searches\n", groups, undone, gone);
    return 0;
}
