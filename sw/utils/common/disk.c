/* disk.c - the files of the machine's devices and the scratch (disk.h) */
#include <errno.h>
#include <string.h>
#include "disk.h"
#include "ui.h"

#define SCR_BLOCKS 128          /* the scratch, in 512-byte blocks */

struct file files[MAXF];
int nfiles, nslots, nfree;
static unsigned char buf[512];

const char *const dk_devs[3] = {"FLASH", "SD", "RAM"};
const char *const dk_prefix[3] = {"", "SD:", "RAM:"};
const char *const dk_kinds[3] = {"BASIC", "DATA", "PROG"};

const char *dk_error(void)
{
    switch (errno) {
    case EIO: return "DEVICE ERROR (NO CARD?)";
    case ENOSPC: return "DISK FULL";
    case EFBIG: return "FILE TOO LONG";
    case ENAMETOOLONG: return "BAD NAME";
    case ENOEXEC: return "BAD FILE (ITS SUM)";
    case ENOENT: return "FILE NOT FOUND";
    case ENOMEM: return "NO ROOM IN THE EXTRA MEMORY";
    default: return "ERROR";
    }
}

/* "[SD:|RAM:]NAME" */
char *dk_path(int d, const char *name)
{
    static char p[4 + 16 + 1];
    strcpy(p, dk_prefix[d]);
    strncat(p, name, 16);
    return p;
}

/* the device d ready (st_dev, the card initialised) -> 0, or -1 (errno) */
int dk_ready(int d)
{
    if (st_name(dk_prefix[d]) < 0 || st_ready() < 0)
        return -1;
    return 0;
}

unsigned dk_blocks(unsigned len)
{
    return (unsigned)(((unsigned long)len + 511) / 512);
}

static void take(int slot)
{
    if (nfiles >= MAXF)
        return;
    struct file *f = &files[nfiles++];
    memcpy(f->name, hdbuf + 4, 16);
    f->name[16] = 0;
    f->kind = (unsigned char)st_ftype;
    f->len = hdbuf[20] | hdbuf[21] << 8;
    f->lenh = hdbuf[28] | hdbuf[29] << 8;
    f->sum = hdbuf[22] | hdbuf[23] << 8;
    f->aux1 = hdbuf[24] | hdbuf[25] << 8;
    f->aux2 = hdbuf[26] | hdbuf[27] << 8;
    f->slot = slot;
}

/* the files of device d -> 0, or -1 (errno: no card...) */
int dk_list(int d)
{
    nfiles = nfree = nslots = 0;
    if (dk_ready(d) < 0)
        return -1;
    if (d == 2) {
        unsigned b = 0;
        while (b < (unsigned)rd_top) {
            if (st_hdr(b) < 0)
                return -1;
            if (st_used())
                break;
            take(b);
            b = rd_next(b);
        }
        nfree = b < (unsigned)rd_top ? rd_top - b : 0;
        return 0;
    }
    nslots = st_nslots();
    for (int s = 0; s < nslots; s = st_next(s)) {   /* (past all the slots of a file) */
        if (st_hdr(s) < 0)
            return -1;
        if (st_used())
            nfree++;
        else
            take(s);
    }
    return 0;
}

/* the RAM disk's end: the block after its last file (0xffff: error) */
unsigned dk_ram_end(void)
{
    if (dk_ready(2) < 0)
        return 0xffff;
    unsigned b = 0;
    while (b < (unsigned)rd_top) {
        if (st_hdr(b) < 0)
            return 0xffff;
        if (st_used())
            break;
        b = rd_next(b);
    }
    return b;
}

/* ---------------------------------------------------------- the scratch */
unsigned scr_regions = 1;
static unsigned scr_block;      /* the first block of them all, of the RAM disk's numbering */
static unsigned scr_frame;      /* the scratch's first frame */
static unsigned mapped = 0xffff;

/* the regions (64 KB each, below the program's frames) free of the RAM disk
   -> 0, or -1 (ENOMEM). extra: RAM blocks that a file will take there */
int scr_room(unsigned extra)
{
    unsigned top_blk = (unsigned)rd_top & ~15u;
    if (top_blk < SCR_BLOCKS * scr_regions) {
        errno = ENOMEM;
        return -1;
    }
    scr_block = top_blk - SCR_BLOCKS * scr_regions;
    scr_frame = 7 + (top_blk - SCR_BLOCKS) / 16;
    if (dk_ram_end() + extra > scr_block) {
        errno = ENOMEM;
        return -1;
    }
    return 0;
}

unsigned scr_low(void)
{
    return scr_block;
}

volatile unsigned char *scr_at(unsigned off)
{
    unsigned f = scr_frame + (off >> 13);
    if (f != mapped) {
        ui_map(f);
        mapped = f;
    }
    return UI_WIN + (off & 017777);
}

void scr_unmap(void)
{
    if (mapped != 0xffff) {
        ui_unmap();
        mapped = 0xffff;
    }
}

int scr_byte(unsigned off) { return *scr_at(off); }

/* the byte off of region r on page 5 -> its address; *n, the bytes wanted,
   no more than its frame has from there */
static char *part(int r, unsigned off, unsigned *n)
{
    unsigned f = scr_frame - 8 * r + (off >> 13), room = 020000 - (off & 017777);
    if (f != mapped) {
        ui_map(f);
        mapped = f;
    }
    if (*n > room)
        *n = room;
    return (char *)UI_WIN + (off & 017777);
}

void scr_get(int r, unsigned off, void *to, unsigned n)
{
    for (unsigned k = 0, m; k < n; k += m) {
        m = n - k;
        char *p = part(r, off + k, &m);
        memcpy((char *)to + k, p, m);
    }
}

void scr_put(int r, unsigned off, const void *from, unsigned n)
{
    for (unsigned k = 0, m; k < n; k += m) {
        m = n - k;
        char *p = part(r, off + k, &m);
        memcpy(p, (const char *)from + k, m);
    }
}

/* file f of device d into the scratch -> 0, or -1 (errno) */
int scr_load(int d, struct file *f)
{
    if (f->lenh) {                              /* (the scratch holds 64 KB) */
        errno = EFBIG;
        return -1;
    }
    if (scr_room(0) < 0)
        return -1;
    if (st_name(dk_path(d, f->name)) < 0 || st_ready() < 0)
        return -1;
    st_slot = f->slot;
    st_len = f->len;
    st_lenh = 0;
    if (st_ropen() < 0)
        return -1;
    unsigned off = 0;
    while (off < f->len) {
        unsigned n = f->len - off < 512 ? f->len - off : 512;
        for (unsigned k = 0; k < n; k++) {
            errno = 0;
            int c = st_getc();
            if (c < 0) {
                if (!errno)
                    errno = ENOEXEC;
                return -1;
            }
            buf[k] = (unsigned char)c;
        }
        for (unsigned k = 0; k < n; k++)
            *scr_at(off + k) = buf[k];
        scr_unmap();
        off += n;
    }
    if (st_rclose() < 0)
        return -1;
    if (st_sum != f->sum) {
        errno = ENOEXEC;
        return -1;
    }
    return 0;
}

/* the scratch (as file f) to device d with name -> 0, or -1 (errno) */
int scr_save(int d, struct file *f, const char *name)
{
    if (st_name(dk_path(d, name)) < 0 || st_ready() < 0)
        return -1;
    if (st_create() < 0)
        return -1;
    st_wtype = f->kind;
    st_aux1 = f->aux1;
    st_aux2 = f->aux2;
    if (st_wopen() < 0)
        return -1;
    unsigned off = 0;
    while (off < f->len) {
        unsigned n = f->len - off < 512 ? f->len - off : 512;
        for (unsigned k = 0; k < n; k++)
            buf[k] = *scr_at(off + k);
        scr_unmap();
        for (unsigned k = 0; k < n; k++)
            if (st_putc(buf[k]) < 0)
                return -1;
        off += n;
    }
    return st_wclose() < 0 ? -1 : 0;
}

/* is there a file name on device d? (1 yes, 0 no, -1 error) */
int dk_exists(int d, const char *name)
{
    if (st_name(dk_path(d, name)) < 0 || st_ready() < 0)
        return -1;
    errno = 0;
    if (st_find() >= 0)
        return 1;
    return errno ? -1 : 0;
}

int dk_kill(int d, const char *name)
{
    if (st_name(dk_path(d, name)) < 0 || st_ready() < 0)
        return -1;
    errno = 0;
    int slot = st_find();
    if (slot < 0) {
        if (!errno)
            errno = ENOENT;
        return -1;
    }
    return st_kill(slot);
}
