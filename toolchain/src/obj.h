/* obj.h - The file formats of the uPDP-11 toolchain (docs/toolchain.md §4, §5)
 *
 * Every number is little endian (as the PDP-11 keeps them): u16 a word, u32 two
 * (low word first). Names are in a string table: an offset into it, the name
 * ending in a 0 byte.
 *
 * OBJECT (.o), written by as11, read by ld11 and ar11:
 *   header      32 bytes (obj_head)
 *   sections    nsect x 16 bytes (obj_sect)
 *   symbols     nsym x 12 bytes (obj_sym)
 *   relocations nreloc x 8 bytes (obj_reloc)
 *   strings     strsize bytes
 *   the data of each section, in order (not of the BSS ones)
 * A relocation keeps its addend in the word it changes (as a.out does):
 *   ABS16    the word becomes S + word             (#x, @#x, x(R), .word x, jmp @#x)
 *   PCREL16  the word becomes S + word - (P + 2)   (x and @x, PC relative; P is
 *            the word's final address: the PC after it is P + 2)
 * S is the final address of the target: a symbol (an external one), a section
 * of the same object (the word holds the offset in it plus the constant), or
 * nothing (an absolute address reached PC relative from a relocatable section:
 * S = 0).
 *
 * LIBRARY (.a), written by ar11, read by ld11:
 *   header      16 bytes (ar_head)
 *   members     nmember x 12 bytes (ar_member): name, offset and size of each .o
 *   index       nindex x 8 bytes (ar_index): each global a member defines
 *   strings     strsize bytes
 *   the members, whole .o files
 *
 * EXECUTABLE (.px), written by ld11, read by the loader and the emulator:
 *   header      16 bytes (px_head)
 *   segments    nseg x 12 bytes (px_seg)
 *   the data of the segments
 * sum: the sum, modulo 2^16, of the words of every segment's data (an odd size
 * counts as if a 0 byte followed).
 */
#ifndef UPDP11_OBJ_H
#define UPDP11_OBJ_H

#include <stdint.h>

/* ---- objects */
#define OBJ_MAGIC "uPO1"
#define OBJ_VERSION 1

typedef struct {
    char magic[4];                  /* "uPO1" */
    uint16_t version;               /* 1 */
    uint16_t flags;                 /* 0 */
    uint16_t nsect, nsym, nreloc;
    uint16_t entry_sect;            /* .end: OBJ_NONE, OBJ_ABS or a section */
    uint16_t entry;                 /* (its offset in it, or the address) */
    uint16_t reserved;
    uint32_t strsize;
    uint32_t reserved2[2];
} obj_head;                         /* 32 bytes */

#define OBJ_NONE  0xFFFF            /* no entry; an undefined (external) symbol */
#define OBJ_ABS   0xFFFE            /* an absolute value */

/* section flags */
#define SECT_CODE 0x0001
#define SECT_DATA 0x0002
#define SECT_BSS  0x0004            /* zero-filled: no data in the file */

typedef struct {
    uint32_t name;
    uint16_t size;
    uint16_t align;                 /* 2: each piece starts on a word */
    uint16_t flags;
    uint16_t reserved;
    uint32_t data;                  /* where its data is in the file (0: BSS) */
} obj_sect;                         /* 16 bytes */

/* symbol flags */
#define SYM_GLOBAL 0x0001           /* .globl: seen by the other objects */
#define SYM_WEAK   0x0002           /* .weak (also global): a definition that gives way
                                       to another, or a reference that may stay
                                       undefined (0), pulling nothing from a library */

typedef struct {
    uint32_t name;
    uint16_t sect;                  /* a section, OBJ_ABS, or OBJ_NONE (external) */
    uint16_t value;                 /* its offset in the section, or the value */
    uint16_t flags;
    uint16_t reserved;
} obj_sym;                          /* 12 bytes */

/* relocation kinds; the target is a symbol unless one of the high bits says */
#define REL_ABS16   1
#define REL_PCREL16 2
#define REL_KIND    0x00FF
#define REL_SECT    0x8000          /* the target is a section of this object */
#define REL_NOTARG  0x4000          /* no target: S = 0 (an absolute address) */

typedef struct {
    uint16_t sect;                  /* where the word is */
    uint16_t offset;                /* its offset in that section (even) */
    uint16_t kind;
    uint16_t target;                /* a symbol's index, or a section's */
} obj_reloc;                        /* 8 bytes */

/* ---- libraries */
#define AR_MAGIC "uPA1"
#define AR_VERSION 1

typedef struct {
    char magic[4];                  /* "uPA1" */
    uint16_t version;               /* 1 */
    uint16_t nmember;
    uint16_t nindex;
    uint16_t reserved;
    uint32_t strsize;
} ar_head;                          /* 16 bytes */

typedef struct {
    uint32_t name;                  /* the member's name (a.o) */
    uint32_t offset;                /* where it is in the file */
    uint32_t size;
} ar_member;                        /* 12 bytes */

typedef struct {
    uint32_t name;                  /* a global symbol */
    uint16_t member;                /* that defines it */
    uint16_t reserved;
} ar_index;                         /* 8 bytes */

/* ---- executables */
#define PX_MAGIC "uPX1"
#define PX_VERSION 1

/* what the program needs: the loader refuses it on a machine without it */
#define PX_EIS   0x0001
#define PX_GPU   0x0002
#define PX_AUDIO 0x0004
#define PX_MAP23 0x0008             /* 23-bit mapping (more than 4 MB) */

typedef struct {
    char magic[4];                  /* "uPX1" */
    uint16_t version;               /* 1 */
    uint16_t flags;                 /* PX_* */
    uint16_t entry;
    uint16_t stack;                 /* the initial SP */
    uint16_t nseg;
    uint16_t sum;
} px_head;                          /* 16 bytes */

typedef struct {
    uint16_t addr;                  /* its virtual address */
    uint16_t fsize;                 /* bytes in the file */
    uint16_t msize;                 /* bytes in memory (the rest zero) */
    uint16_t bank;                  /* 0: resident */
    uint32_t offset;                /* where its data is in the file */
} px_seg;                           /* 12 bytes */

#endif
