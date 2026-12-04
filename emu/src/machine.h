/* machine.h - A uPDP-11 SoC built from a machine file (config.h)
 *
 * The bus as the generated SoC has it (tools/socgen.py, rtl/soc/): the CPU's
 * 16-bit address goes through the mapping registers (if any) to a physical
 * address; below the top of the RAM it is RAM, and in the I/O page each
 * device has its window; an address with no slave is a bus error. The
 * interrupt controller presents the highest-priority request (on a tie, the
 * lowest index), as updp11_intc.
 *
 * Time is the clock cycle count (cycles). Devices with something pending in
 * time keep it in 'next' (cycle of their next event); machine_run() calls
 * them when the clock gets there. Until the timing model exists, an
 * instruction costs 1 cycle plus 1 per bus access (provisional).
 */
#ifndef UPDP11_MACHINE_H
#define UPDP11_MACHINE_H

#include <stdint.h>

#include "config.h"
#include "cpu.h"

#define MAX_DEVS 24
#define MAX_IRQS 24
#define NEVER    UINT64_MAX

/* Why machine_run stopped (besides reaching the cycle or the stop flag) */
enum { BRK_NONE, BRK_BP, BRK_WP, BRK_HALT, BRK_STEPS };
#define WP_R 1                  /* watchpoint on reads (not fetches) */
#define WP_W 2                  /* ... on writes */

typedef struct machine machine_t;
typedef struct dev device_t;

struct dev {
    char name[32];
    char type[16];
    uint32_t base, size;        /* physical window (bytes) */
    int irq, irq2;              /* sources of the interrupt controller, or -1 */
    uint64_t next;              /* cycle of the next event, or NEVER */
    /* off = byte offset in the window (even); sel = byte lanes (1 low, 2 high, 3 both) */
    uint16_t (*rd)(machine_t *m, device_t *d, uint32_t off);
    void (*wr)(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v);
    void (*init)(machine_t *m, device_t *d);       /* reset and RESET instruction */
    void (*event)(machine_t *m, device_t *d);      /* the clock reached d->next */
    void *st;                                   /* state of the device */
    int shared;                                 /* st belongs to another device */
};

/* What the machine asks of its host (terminal, window...) */
typedef struct {
    void *ctx;
    void (*con_out)(void *ctx, uint8_t ch);     /* the console sends a character */
    void (*halted)(void *ctx);                  /* HALT */
} host_t;

struct machine {
    cfg_t cfg;
    cpu_t cpu;
    host_t host;
    uint64_t cycles;
    long clock_hz;

    /* Memory */
    int paw;                    /* physical address bits: 16, or 18, 22 or 23 (mapping) */
    uint32_t io_base;           /* I/O page: 160000 or 760000 */
    uint8_t *ram;
    uint32_t ram_top;           /* RAM: [0, ram_top) */
    uint16_t *rom;
    uint32_t rom_base, rom_size;

    /* Mapping registers (updp11_map) */
    int mapping, map_en;
    uint16_t frame[8];          /* 8 KB frame of each page (5, 9 or more bits: those
                                   above the 9th from MAPX; machine_pframe gives the
                                   one used, with the I/O page) */

    int board_reset;            /* 1 during machine_reset (the board's reset), 0 in a
                                   RESET instruction (the bus INIT only) */

    /* Devices: dev_of[(pa - io_base) / 2] = index + 1, or 0 */
    device_t dev[MAX_DEVS];
    int ndev;
    uint8_t dev_of[4096];
    uint64_t next;              /* the earliest dev[].next */

    /* Interrupt controller */
    int nirq;
    uint8_t irq_pri[MAX_IRQS];
    uint16_t irq_vec[MAX_IRQS];
    uint8_t irq_req[MAX_IRQS];

    /* Statistics */
    uint64_t bus_errors;
    uint64_t irqs_taken;

    /* Debugger hooks (all optional: NULL / 0 when not used) */
    uint8_t *bp;                /* breakpoints: bit per word of the 16-bit space */
    uint8_t *wp;                /* watchpoints: WP_R / WP_W per word */
    int bp_skip;                /* do not stop at the breakpoint at the PC once */
    long steps;                 /* > 0: stop after so many instructions (or interrupt entries) */
    int brk;                    /* BRK_* of the last stop */
    uint16_t brk_addr;          /* the watched address */
    int brk_write;              /* ... written (1) or read (0) */
    uint64_t *prof_cyc, *prof_cnt;  /* profiler: cycles and instructions per PC word */
    void (*trace)(machine_t *m, void *ctx);     /* after each instruction */
    void *trace_ctx;

    /* Exact mode (machine_exact.c): the cycle model of the core, the cache
     * and the serial SRAM instead of the functional CPU; NULL otherwise */
    struct exact *x;

    /* Fast mode timing (ctime.c): costs by instruction, and a model of the
     * cache tags (with SRAM) for the misses */
    struct ct_costs_s *ct;
    unsigned ct_frac;           /* 1/256 cycle carried over */
    unsigned ct_mem;            /* 1/256 cycle of the memory in this instruction */
    int sram, tag_aw, tag_iw, tag_tw;
    uint16_t *tags;             /* per line: bit 15 valid, bit 14 dirty, the tag */
};

/* Builds the machine from the file; rom: binary image (little-endian words);
 * sets: NULL, or changes to the file ("name.key=value", cfg_set), ending in
 * NULL. Returns 0, or -1 with the message in err. */
int  machine_init(machine_t *m, const char *emu_path, const char *rom_path,
                  const char *const *sets, char *err, int errlen);
void machine_free(machine_t *m);
void machine_reset(machine_t *m);           /* power-on reset */

/* Runs until the cycle count reaches 'until', HALT, or stop becomes non-zero */
void machine_run(machine_t *m, uint64_t until, volatile int *stop);

/* Exact mode (machine_exact.c): after machine_init, before running.
 * cctrace: NULL, or a file for "T pc cycle" per retired instruction. */
int  machine_exact(machine_t *m, const char *cctrace, char *err, int errlen);
void machine_run_exact(machine_t *m, uint64_t until, volatile int *stop);
void machine_exact_free(machine_t *m);
/* (exact mode) collect the costs for the fast mode into path (ctime.h) */
int  machine_calibrate(machine_t *m, const char *path, char *err, int errlen);
int  machine_exact_peek(machine_t *m, uint32_t pa, uint16_t *v);
int  machine_exec(machine_t *m, const char *path, char *err, int errlen); /* --exec */

/* Inside the emulator (machine.c) */
uint32_t machine_translate(machine_t *m, uint16_t a);
uint32_t machine_pframe(machine_t *m, unsigned p);   /* page p's frame (the I/O page rule) */
device_t *machine_dev_at(machine_t *m, uint32_t pa);
void machine_events(machine_t *m);
void machine_bus_init(machine_t *m);

/* For the devices */
void machine_irq(machine_t *m, int src, int on);
void machine_schedule(machine_t *m, device_t *d, uint64_t when);
device_t *machine_dev(machine_t *m, const char *name);
device_t *machine_add_dev(machine_t *m, const char *name, const char *type, char *err, int errlen);
/* The window of a device (base in the 16-bit I/O page): sets d->base and d->size */
int machine_add_window(machine_t *m, device_t *d, uint32_t base16, uint32_t size, char *err, int errlen);

/* Physical memory access without side effects on the CPU (debugger, loaders);
 * returns non-zero if nothing answers there */
int machine_peek(machine_t *m, uint32_t pa, uint16_t *v);
int machine_poke(machine_t *m, uint32_t pa, uint16_t v);
/* As the CPU sees it (16-bit address through the mapping registers, devices
 * included, with their side effects, as the board's debugger), without
 * counting cycles or watchpoints; non-zero: nothing there */
int machine_vread(machine_t *m, uint16_t a, uint16_t *v);
int machine_vwrite(machine_t *m, uint16_t a, uint16_t v);

/* Devices (devices.c) */
int dev_setup(machine_t *m, device_t *d, const cfg_item_t *it, char *err, int errlen);
/* The console: a character arrives (0 if it cannot take it now) */
int dl11_input(machine_t *m, device_t *d, uint8_t ch);
/* The switch register */
void swr_set(device_t *d, uint16_t sw);
uint16_t swr_display(device_t *d);

#endif
