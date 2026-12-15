/* asm.h - Asm: the assembler that runs on the machine itself (sw/utils/asm)
 *
 * The language of as11 (docs/programming.md section 4) with the same results,
 * written again for a machine with 40 KB: the source is the editor's text
 * (../edit/text.h), the symbols and the code are in regions of the extra memory
 * (../common/disk.h), and nothing is allocated. It goes line by line in several
 * passes, until the sizes settle (the long jumps), and then a last one that
 * writes the code and tells the errors.
 *
 * Its code goes in banks, so an error does not jump out (a longjmp would leave
 * the bank calls' stack as it was): fail() keeps it in as_err, and each function
 * returns as soon as it sees it there.
 */
#ifndef ASM_H
#define ASM_H

#include <stdint.h>

/* the regions (0-2 are the editor's) */
#define R_SYM 3
#define R_CODE 4
#define R_INC 5                         /* the files included */
#define R_MAC 6                         /* the macros */
#define R_LIB 7                         /* the library, LIBSYS.A */
#define AS_REGIONS 8

/* ---- what the editor sees */
#define AS_ERRORS 20
struct as_error {
    unsigned line;                      /* of the text, from 0 */
    uint8_t file;                       /* if it is in one included (src_name): */
    unsigned file_line;                 /* its line there; line is that of the .include */
    const char *msg;
    char what[20];                      /* the word it is about, if any */
};
extern struct as_error as_errors[AS_ERRORS];
extern unsigned as_nerrors;             /* (there may be more than are kept) */
extern uint16_t as_low;                 /* the code: from as_low, as_len bytes (in R_CODE) */
extern unsigned long as_len;
extern unsigned long as_size;           /* what it takes in memory: with the .bss after it */
extern uint16_t as_entry;               /* .end's address, or as_low */
extern unsigned as_passes;              /* how many it took */

#define AS_FILES 8                      /* included */
const char *src_name(int file);

/* the editor's: the file name into a region from off on, max bytes at most -> its
   length, or -1 */
long as_include(const char *name, int region, unsigned off, unsigned max);

int as_run(void);                       /* assembles the text -> 1 if there are no errors */

/* ---- between its files */
#define AS_LINE 160                     /* characters of a line */
#define AS_NAME 31                      /* of a name */

extern const char *as_err;              /* the line's error, or 0 */
void as_stop(void);                     /* nothing more in this pass */
void fail(const char *msg, const char *what);
void fail_n(const char *msg, const char *what, int n);  /* the first n characters of what */

extern uint8_t final_pass;              /* the last pass: errors count, the code is kept */
extern uint8_t undef;                   /* an expression had something not defined yet */
extern uint8_t changed;                 /* a jump became long */
extern uint16_t pc;                     /* (in its section) */

/* A program with .text, .data, .bss or .globl is put from 001000: its sections,
   with the modules of LIBSYS.A that it uses. A value is an address of a section
   (it counts from its start until it is written) or a number: its segment is one
   of these, or the external symbol, where it is in R_SYM, it is relative to */
enum { SEG_ABS, SEG_TEXT, SEG_DATA, SEG_BSS, SEGS };
#define BASE 01000
extern uint8_t as_object;               /* it has sections */
extern uint16_t cur_seg;
extern uint16_t last_seg;               /* of the last term or expression */
extern uint16_t seg_base[SEGS];         /* where each one goes (known in the last pass) */
extern unsigned long seg_size[SEGS];
extern uint8_t seg_used;                /* a bit for each one the source has */

/* the line being assembled */
struct place {
    uint8_t file;                       /* 0 the text, or one included */
    uint16_t line;                      /* from 0 */
};
extern struct place at_line;
extern uint16_t main_line;              /* the text's, if it is in another */

/* the directives (asm_line.c) */
enum {
    D_IF, D_IFF, D_IFT, D_IFTF, D_ENDC,
    D_MACRO, D_REPT, D_IRP, D_IRPC, D_MEXIT, D_ENDM, D_ENDR,    /* (until here, alone in the line) */
    D_ASCII, D_ASCIZ, D_BYTE, D_WORD, D_BLKB, D_BLKW, D_EVEN, D_END, D_ERROR, D_IIF, D_INCLUDE,
    D_TEXT, D_DATA, D_BSS, D_GLOBL,     /* (these, the sections' ones, the last) */
    DIRECTIVES
};
int as_directive(const char *line);     /* the one the line begins with, or -1 */
void as_look(char *raw);                /* a line of the source: is it one with sections? */

/* where the lines come from (asm_src.c) */
void src_clear(void);
void src_pass(void);
int src_line(char *raw);                /* the next one -> 0 at the end (of the expansion) */
void src_keep(void);                    /* a place to go back to: the next line, */
void src_again(void);                   /* and back */

/* macros, repetitions and conditionals (asm_mac.c) */
extern int mac_depth;                   /* the expansions open, one inside another */
extern uint16_t mac_pos;                /* the next line of the last one */
void mac_pass(void);
int mac_line(char *raw);                /* (as src_line, of the expansion) */
void mac_end(int how);                  /* it ends: 0 its lines, 1 .mexit, 2 .end */
void mac_open(int d, char *rest);       /* .macro, .rept, .irp, .irpc */
int mac_call(const char *name, char *args);     /* -> 0 if it is not a macro */
void mac_if(int d, char *rest);         /* .if, .iff, .ift, .iftf, .endc */
char *mac_iif(char *rest);              /* -> the statement, if it holds */
int mac_active(void);                   /* are the lines assembled, for the .ifs? */
int mac_conds(void);                    /* the .ifs open */

/* characters (asm_expr.c) */
int is_digit(int c);
int is_name1(int c);                    /* a name's first, the rest */
int is_name(int c);
char *skip(char *s);                    /* past the spaces */
char *trim(char *s);                    /* without them at either end (s is cut) */
int upper(int c);

/* symbols (asm_sym.c): a name of n characters; capitals or not are the same. A
   local label (1$) belongs to its stretch, sym_block, of its expansion,
   sym_scope (0: none) */
#define S_VALUE 1                       /* it has a value (maybe of the pass before) */
#define S_LABEL 2                       /* it is a label, in this pass or another */
#define S_HERE 4                        /* it has been one in this pass (or a macro) */
#define S_MACRO 8
#define S_GLOBL 16                      /* .globl: without a value, it is external */
#define S_USED 32                       /* an external the code refers to (or a module) */
#define S_FOUND 64                      /* and it is in the library: its address is in old */
enum { K_NAME, K_MACRO = 2, K_LIB };    /* the kinds: three lists of names */
struct sym {                            /* as it is in R_SYM, the name from 13 on */
    uint16_t next, value, old, seg, old_seg;    /* (old: after the pass before) */
    uint8_t flags, there, len;
    char name[AS_NAME + 6];
};
extern struct sym sym_e;                /* the one looked at, */
extern uint16_t sym_at;                 /* and where it is, or 0 */
extern uint16_t sym_block, sym_scope;
void sym_clear(void);
void sym_pass(void);                    /* a new pass */
int sym_settled(void);                  /* is every value as after the pass before? */
int sym_get(const char *s, int n, uint16_t *v);     /* -> its flags (0: no such symbol) */
void sym_set(const char *s, int n, uint16_t v, uint16_t seg, int flags);
void sym_globl(const char *s, int n);
int sym_count(void);
int sym_find(const char *s, int n, int kind);       /* -> in sym_e and sym_at, or 0 */
void sym_enter(const char *s, int n, int kind);     /* it, or a new one (as_err: no room) */
void sym_save(void);                    /* sym_e changed */
void sym_look(uint16_t at);             /* the one at at */
int sym_next(void);                     /* the one after sym_at (0: the first), or 0 */
uint16_t sym_address(uint16_t seg);     /* an external's; it is used */
void sym_macro(const char *name, uint16_t at);      /* a macro, where it is */
uint16_t sym_is_macro(const char *name);            /* -> where, or 0 if there is none yet */

/* expressions and operands (asm_expr.c); they cut the string */
uint16_t expr(char *s);
uint16_t number(char *s);               /* one that is not an address */
struct operand {
    uint8_t field;                      /* the mode and the register */
    uint8_t words;                      /* after the instruction: 0 or 1 */
    uint8_t pcrel;                      /* that word is relative to the PC */
    uint16_t w;                         /* it, or the address it is relative to */
    uint16_t seg;                       /* its segment */
};
void operand(char *s, struct operand *o);
int reg_number(const char *s, int n);   /* R0-R7, SP, PC, or -1 */

/* instructions (asm_ins.c) */
void ins_clear(void);                   /* a new text */
void ins_pass(void);
void instruction(const char *name, char *args);     /* name in capitals; args, or 0 */
int ins_known(const char *name);

/* the linker (asm_link.c): where everything goes, with the modules of the library
   in R_CODE -> 0 with as_err */
int as_link(void);
extern const char *link_missing;        /* what is wrong with an external not found */

/* the code and the lines (asm_line.c) */
void emit(uint16_t w);
void emit_word(uint16_t w, uint16_t seg);       /* a value */
void emit_rel(uint16_t target, uint16_t seg);   /* its distance from the next word */
void emit_byte(int b);
char *next_arg(char **p);               /* the next between commas, trimmed, or 0 */

#endif
