/* cpu.h - Functional PDP-11 CPU of the uPDP-11 emulator
 *
 * Instruction-level and exact in its results: a C translation of the reference
 * ISA model (model/pdp11_isa.py and model/alu_ref.py), PDP-11/40 semantics with
 * EIS and the documented deviations of the core (docs/isa.md, docs/core.md
 * §4.8). Timing is not here: the timing model (timing.c) follows the
 * instructions this CPU executes.
 *
 * The CPU sees a 16-bit virtual address space through the bus callbacks of
 * its SoC (memory map, mapping registers, devices). The PSW at 177776 is
 * resolved by the CPU itself, as the core does (the fetch does not see it).
 */
#ifndef UPDP11_CPU_H
#define UPDP11_CPU_H

#include <setjmp.h>
#include <stdint.h>

/* Bus callbacks: return 0, or non-zero for a bus error (non-existent address).
 * byte = 1: byte access (a may be odd); fetch = 1: instruction fetch. */
typedef int (*cpu_rd_fn)(void *ctx, uint16_t a, int byte, int fetch, uint16_t *v);
typedef int (*cpu_wr_fn)(void *ctx, uint16_t a, int byte, uint16_t v);
typedef void (*cpu_reset_fn)(void *ctx);

typedef struct cpu {
    uint16_t r[8];              /* R0-R7 (R7 = PC) */
    uint16_t psw;
    uint8_t halted;             /* HALT executed (or a double fault) */
    uint8_t waiting;            /* WAIT: until an interrupt */
    uint8_t eis;                /* MUL, DIV, ASH, ASHC implemented */
    uint8_t psw_mmio;           /* PSW mapped at 177776 */

    void *ctx;
    cpu_rd_fn rd;
    cpu_wr_fn wr;
    cpu_reset_fn on_reset;      /* RESET instruction (bus INIT); may be NULL */

    uint64_t instret;           /* instructions retired (and traps taken) */
    uint32_t resets;

    /* Last step, for the timing model and the debugger */
    uint16_t ipc;               /* address of the instruction */
    uint16_t ir;                /* its opcode (0 if the fetch failed) */
    uint8_t trapped;            /* it ended in a trap (vector in trapvec) */
    uint16_t trapvec;

    /* Internal */
    jmp_buf jb;
    uint16_t save[8];
    uint8_t saved, in_trap;

    /* The last EIS operation, for the timing (ctime.c): op + 1 (0 = none) */
    int eis_op;
    uint16_t eis_ra, eis_ph, eis_pl;
} cpu_t;

void cpu_init(cpu_t *c, void *ctx, cpu_rd_fn rd, cpu_wr_fn wr);
void cpu_step(cpu_t *c);                        /* one instruction (or trap) */
void cpu_interrupt(cpu_t *c, uint16_t vec);     /* between instructions */
int  cpu_n_ext(uint16_t ir);                    /* extension words of ir */

/* Pure helpers, shared with the cycle model (cc.c): the ALU (op numbered as
 * ALU_* in rtl/core/updp11_defs.vh, ADD to SXT; a = source, b = destination,
 * *cc = NZVC in and out) and EIS (0 MUL, 1 DIV, 2 ASH, 3 ASHC on hi = R,
 * lo = R|1, as SIMH) */
uint16_t pdp_alu(int op, int byte, uint16_t a, uint16_t b, unsigned *cc);
void pdp_eis(int op, uint16_t *hi, uint16_t *lo, uint16_t src2, unsigned *cc);

#endif
