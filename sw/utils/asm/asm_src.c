/* asm_src.c - Asm: where the lines come from (asm.h): the editor's text, the
 * files it includes, and inside them the expansions (asm_mac.c)
 */
#include <string.h>
#include "disk.h"
#include "text.h"
#include "asm.h"

struct place at_line;
uint16_t main_line;

/* the files included, one after the other in their region; 0 is the text */
static struct {
    char name[17];
    uint16_t off, len;
} incl[AS_FILES + 1];
static int nfile;

/* the ones being read, each inside the one before */
#define NESTED 9
static struct {
    uint8_t file;
    uint16_t pos, line;                 /* of the next line */
} open[NESTED], kept[NESTED];
static int level, kept_level;
static uint16_t kept_pos, kept_main;

void src_clear(void)
{
    nfile = 0;
}

void src_pass(void)
{
    level = 0;
    open[0].file = 0;
    open[0].pos = open[0].line = 0;
}

const char *src_name(int file)
{
    return incl[file].name;
}

void src_keep(void)
{
    memcpy(kept, open, sizeof open);
    kept_level = level;
    kept_pos = mac_pos;
    kept_main = main_line;
}

void src_again(void)
{
    memcpy(open, kept, sizeof open);
    level = kept_level;
    mac_pos = kept_pos;
    main_line = kept_main;
}

/* Is the line .include "name", with nothing before? -> its name (without
   directories, up to 16 characters) in name, and its length */
static int included(char *s, char *name)
{
    static const char word[] = ".INCLUDE";
    char *e, *b;
    int n;
    s = skip(s);
    for (n = 0; n < 8; n++)
        if (upper(s[n]) != word[n])
            return 0;
    s += 8;
    if (s == skip(s))
        return 0;
    s = skip(s);
    for (e = s; *e && *e != ';'; e++)
        ;
    while (e > s && e - 1 != skip(e - 1))       /* (the spaces after it) */
        e--;
    if (e - s < 3 || e[-1] != *s)
        return 0;
    for (b = ++s, e--; s < e; s++)
        if (*s == '/')
            b = s + 1;
    n = (int)(e - b);
    if (n > 16)
        n = 16;
    memcpy(name, b, (size_t)n);
    name[n] = 0;
    return n;
}

static void include(const char *name)
{
    int f;
    if (level + 1 >= NESTED) {
        fail(".include nested too deeply", name);
        return;
    }
    for (f = 1; f <= nfile && strcmp(incl[f].name, name); f++)
        ;
    if (f > nfile) {
        uint16_t off = nfile ? (uint16_t)(incl[nfile].off + incl[nfile].len) : 0;
        long len;
        if (nfile == AS_FILES) {
            fail("too many files included", name);
            return;
        }
        scr_unmap();
        len = as_include(name, R_INC, off, 0xff00u - off);
        if (len < 0) {
            fail("cannot find", name);
            return;
        }
        nfile++;
        strcpy(incl[f].name, name);
        incl[f].off = off;
        incl[f].len = (uint16_t)len;
    }
    level++;
    open[level].file = (uint8_t)f;
    open[level].pos = open[level].line = 0;
}

/* n characters of a file, from pos */
static void read_from(int f, unsigned pos, char *to, unsigned n)
{
    if (f)
        scr_get(R_INC, incl[f].off + pos, to, n);
    else
        tx_read(pos, to, n);
}

int src_line(char *raw)
{
    unsigned len, n, k = 0, pos;
    char name[17];
    int f;
    as_err = 0;
    if (mac_depth)
        return mac_line(raw);
    for (;;) {
        f = open[level].file;
        pos = open[level].pos;
        len = f ? incl[f].len : tx_len();
        if (pos < len)
            break;
        if (!level)
            return 0;
        level--;
    }
    n = len - pos < AS_LINE + 1 ? len - pos : AS_LINE + 1;
    read_from(f, pos, raw, n);
    while (k < n && raw[k] != '\n')
        k++;
    at_line.file = (uint8_t)f;
    at_line.line = open[level].line++;
    if (!level)
        main_line = at_line.line;
    if (k > AS_LINE) {
        fail("the line is over 160 characters", "");
        for (pos += k; pos < len; pos++) {
            read_from(f, pos, raw, 1);
            if (*raw == '\n')
                break;
        }
        k = 0;
    } else
        pos += k;
    raw[k] = 0;
    open[level].pos = (uint16_t)(pos < len ? pos + 1 : len);
    as_look(raw);
    if (!as_err && included(raw, name))
        include(name);
    return 1;
}
