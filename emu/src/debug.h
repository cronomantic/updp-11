/* debug.h - The debugger console of the emulator
 *
 * The same words as the board's debugger (tools/updp11dbg.py), extended: see
 * dbg_help() or docs/emu.md. It is entered with Ctrl-E in the terminal or F11
 * in the window, and on HALT, a breakpoint or a watchpoint. Numbers in octal
 * (0x hexadecimal, a final point decimal); registers and symbols are allowed. */
#ifndef UPDP11_DEBUG_H
#define UPDP11_DEBUG_H

#include <stdio.h>

#include "dis.h"
#include "machine.h"

typedef struct {
    machine_t *m;
    symtab_t sym;
    int tty;                        /* the input is a terminal (line editing here) */
    int (*idle)(void *ctx);         /* while waiting for a key; non-zero: quit */
    void *idle_ctx;
    FILE *trace;                    /* trace on: one line per instruction */
    uint16_t dis_next, mem_next;    /* where dis / mem go on */
    int temp_bp;                    /* until: a breakpoint to remove at the next stop */
    uint16_t temp_addr;
    int quit;
} dbg_t;

void dbg_init(dbg_t *d, machine_t *m, int tty);
void dbg_free(dbg_t *d);
/* The prompt: shows why it stopped and reads commands until one that runs the
 * machine (returns 0) or quit (returns 1) */
int  dbg_prompt(dbg_t *d, const char *why);
/* The reason of the last stop of machine_run, as text (NULL: none) */
const char *dbg_reason(dbg_t *d, char *buf, int n);
/* Profiler at the end (prof on): the summary on stdout */
void dbg_prof_show(dbg_t *d, int top);

#endif
