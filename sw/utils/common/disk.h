/* disk.h - the files of the flash, the SD card and the RAM disk, and the
 * scratch: what Files and Edit share (sw/utils/common, docs/utils.md)
 *
 * The functions that may fail return -1 with errno (dk_error: its text). A
 * device is 0 the flash, 1 the card, 2 the RAM disk.
 *
 * The scratch is the 64 KB of the extra memory just below the program's own
 * frames, free unless the RAM disk reaches them (scr_room); a program that sets
 * scr_regions has as many of 64 KB, 0 the scratch and the rest below it. They
 * are seen through page 5 a frame at a time: after scr_at, scr_get or scr_put,
 * scr_unmap before anything else that uses page 5 (libsys's files).
 */
#ifndef DISK_H
#define DISK_H

#ifndef MAXF
#define MAXF 200                /* files listed */
#endif

struct file {
    char name[17];
    unsigned char kind;         /* 0 BASIC, 1 data, 2 executable */
    unsigned len, sum, aux1, aux2;
    unsigned lenh;              /* the length's high word: longer than 64 KB */
    int slot;                   /* flash, SD: the slot; RAM: the header's block */
};

extern struct file files[MAXF];             /* dk_list's */
extern int nfiles;
extern int nslots, nfree;                   /* flash, SD: slots; RAM: blocks */
extern const char *const dk_devs[3];        /* FLASH, SD, RAM */
extern const char *const dk_prefix[3];      /* what goes before a name */
extern const char *const dk_kinds[3];       /* BASIC, DATA, PROG */

const char *dk_error(void);                 /* errno's text */
char *dk_path(int d, const char *name);     /* "[SD:|RAM:]NAME" (until the next call) */
int dk_ready(int d);                        /* st_dev, the card initialised */
int dk_list(int d);                         /* its files into files[] */
int dk_exists(int d, const char *name);     /* 1 yes, 0 no */
int dk_kill(int d, const char *name);
unsigned dk_blocks(unsigned len);           /* the 512-byte blocks of len bytes */
unsigned dk_ram_end(void);                  /* the block after the RAM disk's last file */

int scr_room(unsigned extra);               /* free, and extra blocks more for the RAM disk (ENOMEM) */
unsigned scr_low(void);                     /* where the regions begin, as rd_top (after scr_room) */
volatile unsigned char *scr_at(unsigned off);
int scr_byte(unsigned off);
extern unsigned scr_regions;                /* (1; before scr_room) */
void scr_get(int region, unsigned off, void *to, unsigned n);       /* n bytes of a region */
void scr_put(int region, unsigned off, const void *from, unsigned n);
void scr_unmap(void);
int scr_load(int d, struct file *f);        /* a file into it (its sum checked) */
int scr_save(int d, struct file *f, const char *name);  /* f->len bytes of it, of f's kind */

#endif
