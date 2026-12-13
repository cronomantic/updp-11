/* machine.c - A uPDP-11 SoC built from a machine file (see machine.h) */
#include "machine.h"
#include "ctime.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define IO16 0160000u           /* I/O page in the 16-bit space */

/* ------------------------------------------------------------ addresses */
/* A device address in the description (16-bit) -> physical */
static uint32_t phys16(machine_t *m, uint32_t a)
{
    return a >= IO16 ? a - IO16 + m->io_base : a;
}

uint32_t machine_translate(machine_t *m, uint16_t a);

/* Page p's frame: with over 22 bits, its MAPX above its KISAR, and on page 7 KISAR
 * 177600 with MAPX 0 is the I/O page (as on a KT11) */
uint32_t machine_pframe(machine_t *m, unsigned p)
{
    uint32_t f = m->frame[p];
    if (m->paw > 22 && p == 7 && f == 0777)
        return m->io_base >> 13;
    return f;
}

static uint32_t translate(machine_t *m, uint16_t a)
{
    if (!m->mapping)
        return a;
    unsigned page = a >> 13;
    uint32_t off = a & 017777;
    if (m->map_en)
        return (machine_pframe(m, page) << 13) | off;
    return page == 7 ? m->io_base | off : a;
}

device_t *machine_dev_at(machine_t *m, uint32_t pa);

static device_t *dev_at(machine_t *m, uint32_t pa)
{
    if (pa < m->io_base)
        return NULL;
    int k = m->dev_of[(pa - m->io_base) >> 1];
    return k ? &m->dev[k - 1] : NULL;
}

/* -------------------------------------------------------------- the bus */
static void watch(machine_t *m, uint16_t a, int how)
{
    if (m->wp[a >> 1] & how) {
        m->brk = BRK_WP;
        m->brk_addr = a;
        m->brk_write = how == WP_W;
    }
}

/* Fast mode: what this access adds to the time (1/256 cycle). With SRAM, the
 * cache: a hit costs nothing over the instruction's own time; a miss, the
 * refill (and the write-back of a dirty victim); the I/O page (ROM, devices)
 * goes uncached, one access at a time */
static void mem_time(machine_t *m, uint32_t pa, int write)
{
    if (!m->sram || !m->ct)
        return;
    if (pa >= m->ram_top) {
        m->ct_mem += m->ct->pen[CT_UNC];
        return;
    }
    unsigned idx = (pa >> 4) & ((1u << m->tag_iw) - 1);
    unsigned tag = (pa >> m->tag_aw) & ((1u << m->tag_tw) - 1);
    uint16_t t = m->tags[idx];
    if (!(t & 0x8000) || (t & 0x3FFF) != tag) {
        m->ct_mem += m->ct->pen[(t & 0xC000) == 0xC000 ? CT_MISS_DIRTY : CT_MISS];
        t = (uint16_t)(0x8000 | tag);
    }
    if (write)
        t |= 0x4000;
    m->tags[idx] = t;
}

static int bus_rd(void *ctx, uint16_t a, int byte, int fetch, uint16_t *v)
{
    machine_t *m = ctx;
    if (m->wp && !fetch)
        watch(m, a, WP_R);
    uint32_t pa = translate(m, a);
    uint16_t w;
    mem_time(m, pa, 0);
    if (pa < m->ram_top) {
        if (byte) {
            *v = m->ram[pa];
            return 0;
        }
        w = (uint16_t)(m->ram[pa] | (m->ram[pa + 1] << 8));
    } else {
        device_t *d = dev_at(m, pa);
        if (!d) {
            m->bus_errors++;
            return 1;
        }
        w = d->rd(m, d, (pa & ~1u) - d->base);
    }
    *v = byte ? ((pa & 1) ? (w >> 8) : (w & 0xFF)) : w;
    return 0;
}

static int bus_wr(void *ctx, uint16_t a, int byte, uint16_t v)
{
    machine_t *m = ctx;
    if (m->wp)
        watch(m, a, WP_W);
    uint32_t pa = translate(m, a);
    mem_time(m, pa, 1);
    if (pa < m->ram_top) {
        m->ram[pa] = (uint8_t)v;
        if (!byte)
            m->ram[pa + 1] = (uint8_t)(v >> 8);
        return 0;
    }
    device_t *d = dev_at(m, pa);
    if (!d) {
        m->bus_errors++;
        return 1;
    }
    int sel = byte ? ((pa & 1) ? 2 : 1) : 3;
    uint16_t w = byte ? (uint16_t)((pa & 1) ? (v & 0xFF) << 8 : (v & 0xFF)) : v;
    d->wr(m, d, (pa & ~1u) - d->base, sel, w);
    return 0;
}

static void bus_init(void *ctx);

uint32_t machine_translate(machine_t *m, uint16_t a)
{
    return translate(m, a);
}

device_t *machine_dev_at(machine_t *m, uint32_t pa)
{
    return dev_at(m, pa);
}

void machine_bus_init(machine_t *m)
{
    bus_init(m);
}

static void bus_init(void *ctx)                 /* RESET instruction */
{
    machine_t *m = ctx;
    m->map_en = 0;
    for (int i = 0; i < m->ndev; i++)
        if (m->dev[i].init)
            m->dev[i].init(m, &m->dev[i]);
}

/* ----------------------------------------------- ROM and mapping registers */
static uint16_t rom_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)d;
    return m->rom[off >> 1];
}

static void ignore_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m; (void)d; (void)off; (void)sel; (void)v;
}

static uint16_t par_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)d;
    return (uint16_t)((m->frame[off >> 1] & 0777) << 7);
}

/* The frame: bits 11-7 of the KISAR with 18-bit addresses, 15-7 with 22 or more
 * (with more, the bits above are in MAPX and stay) */
static void par_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)d;
    uint16_t *f = &m->frame[off >> 1];
    unsigned mask = (1u << (m->paw > 22 ? 9 : m->paw - 13)) - 1;
    if (sel & 1)
        *f = (uint16_t)((*f & ~1u) | ((v >> 7) & 1));
    if (sel & 2)
        *f = (uint16_t)((*f & ~(mask & ~1u)) | ((v >> 7) & mask & ~1u));
}

/* MAPX0-7 (over 22 bits): the physical bits 22 and up of page n (frame bits 9 and up) */
static uint16_t mapx_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)d;
    return (uint16_t)(m->frame[(off >> 1) & 7] >> 9);
}

static void mapx_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)d;
    uint16_t *f = &m->frame[(off >> 1) & 7];
    if (sel & 1)
        *f = (uint16_t)((*f & 0777) | ((v & ((1u << (m->paw - 22)) - 1)) << 9));
}

static uint16_t sr0_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)d; (void)off;
    return (uint16_t)m->map_en;
}

static void sr0_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)d; (void)off;
    if (sel & 1)
        m->map_en = v & 1;
}

/* ------------------------------------------------------------- building */
device_t *machine_add_dev(machine_t *m, const char *name, const char *type, char *err, int errlen)
{
    if (m->ndev == MAX_DEVS) {
        snprintf(err, errlen, "too many devices");
        return NULL;
    }
    device_t *d = &m->dev[m->ndev++];
    memset(d, 0, sizeof *d);
    snprintf(d->name, sizeof d->name, "%s", name);
    snprintf(d->type, sizeof d->type, "%s", type);
    d->irq = d->irq2 = -1;
    d->next = NEVER;
    return d;
}

/* Puts a window of the device in the I/O page table */
static int add_window(machine_t *m, device_t *d, uint32_t base16, uint32_t size, char *err, int errlen)
{
    uint32_t pa = phys16(m, base16);
    if (base16 < IO16 || base16 + size > 0200000 || (base16 & 1) || (size & 1)) {
        snprintf(err, errlen, "%s: window %06o-%06o outside the I/O page", d->name,
                 base16, base16 + size - 1);
        return -1;
    }
    int k = (int)(d - m->dev) + 1;
    for (uint32_t a = pa; a < pa + size; a += 2) {
        uint8_t *slot = &m->dev_of[(a - m->io_base) >> 1];
        if (*slot) {
            snprintf(err, errlen, "%s and %s overlap at %06o", m->dev[*slot - 1].name, d->name,
                     a - m->io_base + IO16);
            return -1;
        }
        *slot = (uint8_t)k;
    }
    d->base = pa;
    d->size = size;
    return 0;
}

int machine_add_window(machine_t *m, device_t *d, uint32_t base16, uint32_t size, char *err, int errlen)
{
    return add_window(m, d, base16, size, err, errlen);
}

static int load_rom(machine_t *m, const char *path, char *err, int errlen)
{
    FILE *f = fopen(path, "rb");
    if (!f) {
        snprintf(err, errlen, "%s: cannot open the ROM image", path);
        return -1;
    }
    uint8_t *buf = calloc(1, m->rom_size + 1);
    size_t n = fread(buf, 1, m->rom_size + 1, f);
    fclose(f);
    if (n > m->rom_size) {
        free(buf);
        snprintf(err, errlen, "%s: larger than the ROM (%u bytes)", path, (unsigned)m->rom_size);
        return -1;
    }
    for (uint32_t i = 0; i < m->rom_size / 2; i++)
        m->rom[i] = (uint16_t)(buf[2 * i] | (buf[2 * i + 1] << 8));
    free(buf);
    return 0;
}

int machine_init(machine_t *m, const char *emu_path, const char *rom_path,
                 const char *const *sets, char *err, int errlen)
{
    memset(m, 0, sizeof *m);
    m->next = NEVER;
    if (cfg_load(&m->cfg, emu_path, err, errlen))
        return -1;
    for (int i = 0; sets && sets[i]; i++)
        if (cfg_set(&m->cfg, sets[i], err, errlen))
            return -1;
    const cfg_t *c = &m->cfg;
    const cfg_item_t *soc = cfg_find(c, "soc"), *cpu = cfg_find(c, "cpu");
    const cfg_item_t *mem = cfg_find(c, "memory"), *rom = cfg_find(c, "rom");

    m->clock_hz = cfg_num(soc, "clock_hz", 25000000);
    m->mapping = (int)cfg_num(mem, "mapping", 0);
    m->paw = m->mapping ? (int)cfg_num(mem, "phys_bits", 18) : 16;
    if (m->paw != 16 && m->paw != 18 && m->paw != 22 && m->paw != 23) {
        snprintf(err, errlen, "%s: phys_bits = 18, 22 or 23", emu_path);
        return -1;
    }
    m->io_base = m->mapping ? ((1u << m->paw) - 1) & ~017777u : IO16;
    if (cfg_num(mem, "sram", 0))
        m->ram_top = (uint32_t)cfg_num(mem, "sram_top", (long)IO16);
    else
        m->ram_top = (uint32_t)cfg_num(mem, "ram_kb", 8) * 1024;
    if (m->ram_top > m->io_base) {
        snprintf(err, errlen, "%s: the RAM goes into the I/O page", emu_path);
        return -1;
    }
    m->ram = calloc(1, m->ram_top + 1);

    cpu_init(&m->cpu, m, bus_rd, bus_wr);
    m->cpu.on_reset = bus_init;
    m->cpu.eis = (uint8_t)cfg_num(cpu, "eis", 1);

    /* ROM */
    m->rom_base = (uint32_t)cfg_num(rom, "base", 0174000);
    m->rom_size = (uint32_t)cfg_num(rom, "kb", 1) * 1024;
    m->rom = calloc(m->rom_size / 2, sizeof *m->rom);
    device_t *d = machine_add_dev(m, "rom", "rom", err, errlen);
    d->rd = rom_rd;
    d->wr = ignore_wr;
    if (add_window(m, d, m->rom_base, m->rom_size, err, errlen))
        return -1;
    if (rom_path && load_rom(m, rom_path, err, errlen))
        return -1;

    /* Mapping registers */
    const cfg_item_t *map = cfg_find(c, "map");
    if (m->mapping) {
        if (!map) {
            snprintf(err, errlen, "%s: mapping=1 without a map line", emu_path);
            return -1;
        }
        d = machine_add_dev(m, "kisar", "map", err, errlen);
        d->rd = par_rd;
        d->wr = par_wr;
        if (add_window(m, d, (uint32_t)cfg_num(map, "par", 0172340), 16, err, errlen))
            return -1;
        d = machine_add_dev(m, "sr0", "map", err, errlen);
        d->rd = sr0_rd;
        d->wr = sr0_wr;
        if (add_window(m, d, (uint32_t)cfg_num(map, "sr0", 0177572), 2, err, errlen))
            return -1;
        if (m->paw > 22) {
            d = machine_add_dev(m, "mapx", "map", err, errlen);
            d->rd = mapx_rd;
            d->wr = mapx_wr;
            if (add_window(m, d, (uint32_t)cfg_num(map, "mapx", 0172360), 16, err, errlen))
                return -1;
        }
    }

    /* Devices, in the order of the file */
    for (int i = 0; i < c->nitems; i++) {
        const cfg_item_t *it = &c->item[i];
        static const char *const NOT_DEV[] = { "soc", "cpu", "memory", "rom", "map", "firmware",
                                               NULL };
        int skip = 0;
        for (int k = 0; NOT_DEV[k]; k++)
            skip |= !strcmp(it->type, NOT_DEV[k]);
        if (skip)
            continue;
        d = machine_add_dev(m, it->name, it->type, err, errlen);
        if (!d)
            return -1;
        d->irq = (int)cfg_num(it, "irq", -1);
        d->irq2 = (int)cfg_num(it, "tx_irq", -1);
        for (int k = 0; k < 2; k++) {
            int src = k ? d->irq2 : d->irq;
            if (src < 0)
                continue;
            if (src >= MAX_IRQS) {
                snprintf(err, errlen, "%s: interrupt %d out of range", it->name, src);
                return -1;
            }
            m->irq_pri[src] = (uint8_t)cfg_num(it, "priority", 4);
            m->irq_vec[src] = (uint16_t)cfg_num(it, k ? "tx_vector" : "vector", 0);
            if (src + 1 > m->nirq)
                m->nirq = src + 1;
        }
        if (dev_setup(m, d, it, err, errlen))
            return -1;
    }
    /* Fast mode timing */
    m->ct = malloc(sizeof *m->ct);
    m->sram = (int)cfg_num(mem, "sram", 0);
    ct_costs_build(m->ct, m->sram);
    if (m->sram) {
        int kb = (int)cfg_num(mem, "cache_kb", 8), aw = 0;
        while ((1 << aw) < kb * 1024)
            aw++;
        m->tag_aw = aw;
        m->tag_iw = aw - 4;
        m->tag_tw = m->paw - aw;
        m->tags = calloc((size_t)1 << m->tag_iw, sizeof *m->tags);
    }
    machine_reset(m);
    return 0;
}

void machine_free(machine_t *m)
{
    machine_exact_free(m);
    for (int i = 0; i < m->ndev; i++)
        if (!m->dev[i].shared)
            free(m->dev[i].st);
    free(m->ram);
    free(m->rom);
    free(m->ct);
    free(m->tags);
    m->ct = NULL;
    m->tags = NULL;
    m->ram = NULL;
    m->rom = NULL;
}

void machine_reset(machine_t *m)
{
    const cfg_item_t *cpu = cfg_find(&m->cfg, "cpu");
    memset(m->frame, 0, sizeof m->frame);
    memset(m->irq_req, 0, sizeof m->irq_req);
    m->next = NEVER;
    m->board_reset = 1;
    bus_init(m);
    m->board_reset = 0;
    memset(m->cpu.r, 0, sizeof m->cpu.r);
    m->cpu.r[7] = (uint16_t)cfg_num(cpu, "reset_pc", 0174000);
    m->cpu.psw = 0340;
    m->cpu.halted = 0;
    m->cpu.waiting = 0;
}

device_t *machine_dev(machine_t *m, const char *name)
{
    for (int i = 0; i < m->ndev; i++)
        if (!strcmp(m->dev[i].name, name))
            return &m->dev[i];
    return NULL;
}

/* ----------------------------------------------------- time and interrupts */
void machine_irq(machine_t *m, int src, int on)
{
    if (src >= 0)
        m->irq_req[src] = (uint8_t)(on != 0);
}

void machine_schedule(machine_t *m, device_t *d, uint64_t when)
{
    d->next = when;
    if (when < m->next)
        m->next = when;
}

static void run_events(machine_t *m);

void machine_events(machine_t *m)
{
    run_events(m);
}

static void run_events(machine_t *m)
{
    uint64_t next = NEVER;
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (d->next <= m->cycles) {
            d->next = NEVER;
            if (d->event)
                d->event(m, d);
        }
        if (d->next < next)
            next = d->next;
    }
    m->next = next;
}

/* The request to take now (highest priority, lowest index on a tie), or -1 */
static int pending_irq(machine_t *m)
{
    int best = -1, pri = 0;
    for (int i = m->nirq - 1; i >= 0; i--)
        if (m->irq_req[i] && m->irq_pri[i] >= pri) {
            best = i;
            pri = m->irq_pri[i];
        }
    if (best >= 0 && pri > ((m->cpu.psw >> 5) & 7))
        return best;
    return -1;
}

void machine_run(machine_t *m, uint64_t until, volatile int *stop)
{
    if (m->x) {
        machine_run_exact(m, until, stop);
        return;
    }
    cpu_t *c = &m->cpu;
    m->brk = BRK_NONE;
    while (m->cycles < until && !*stop) {
        if (m->cycles >= m->next)
            run_events(m);
        if (c->halted) {
            m->brk = BRK_HALT;
            break;
        }
        int i = pending_irq(m);
        if (i >= 0) {
            m->irq_req[i] = 0;                  /* ack */
            m->ct_mem = 0;
            cpu_interrupt(c, m->irq_vec[i]);
            {                                   /* the entry costs as a trap */
                unsigned t = m->ct_frac + m->ct->base[0000003][0] + m->ct_mem;
                m->cycles += t >> 8;
                m->ct_frac = t & 255;
            }
            m->irqs_taken++;
            if (m->steps > 0 && --m->steps == 0) {
                m->brk = BRK_STEPS;
                break;
            }
            continue;
        }
        if (c->waiting) {                       /* sleep until the next event */
            m->cycles = m->next < until ? (m->next > m->cycles ? m->next : m->cycles) : until;
            continue;
        }
        if (m->bp && (m->bp[c->r[7] >> 4] >> ((c->r[7] >> 1) & 7) & 1)) {
            if (!m->bp_skip) {
                m->brk = BRK_BP;
                break;
            }
        }
        m->bp_skip = 0;
        uint64_t c0 = m->cycles;
        m->ct_mem = 0;
        c->eis_op = 0;
        cpu_step(c);
        {
            uint16_t ir = c->ir;
            unsigned t = m->ct_frac + m->ct->base[ir][ct_taken(ir, c->ipc, c->r[7])] + m->ct_mem;
            if (c->eis_op)
                t += 256u * (unsigned)ct_eis_edges(c->eis_op - 1, c->eis_ra, c->eis_ph, c->eis_pl);
            m->cycles += t >> 8;
            m->ct_frac = t & 255;
        }
        if (m->prof_cyc) {
            m->prof_cyc[c->ipc >> 1] += m->cycles - c0;
            m->prof_cnt[c->ipc >> 1]++;
        }
        if (m->trace)
            m->trace(m, m->trace_ctx);
        if (c->halted) {
            m->brk = BRK_HALT;
            if (m->host.halted)
                m->host.halted(m->host.ctx);
            break;
        }
        if (m->brk == BRK_WP)
            break;
        if (m->steps > 0 && --m->steps == 0) {
            m->brk = BRK_STEPS;
            break;
        }
    }
}

/* -------------------------------------------------------- side-effect free */
int machine_peek(machine_t *m, uint32_t pa, uint16_t *v)
{
    pa &= ~1u;
    if (pa < m->ram_top) {
        *v = (uint16_t)(m->ram[pa] | (m->ram[pa + 1] << 8));
        return 0;
    }
    if (pa >= m->rom_base - IO16 + m->io_base && pa < m->rom_base - IO16 + m->io_base + m->rom_size) {
        *v = m->rom[(pa - (m->rom_base - IO16 + m->io_base)) >> 1];
        return 0;
    }
    return 1;
}

int machine_vread(machine_t *m, uint16_t a, uint16_t *v)
{
    uint32_t pa = translate(m, (uint16_t)(a & ~1u));
    if (m->cpu.psw_mmio && (a & ~1u) == 0177776) {
        *v = m->cpu.psw;
        return 0;
    }
    if (pa < m->ram_top && m->x)                /* through the cache */
        return machine_exact_peek(m, pa, v);
    if (pa < m->ram_top) {
        *v = (uint16_t)(m->ram[pa] | (m->ram[pa + 1] << 8));
        return 0;
    }
    device_t *d = dev_at(m, pa);
    if (!d)
        return 1;
    *v = d->rd(m, d, pa - d->base);
    return 0;
}

int machine_vwrite(machine_t *m, uint16_t a, uint16_t v)
{
    uint32_t pa = translate(m, (uint16_t)(a & ~1u));
    if (m->cpu.psw_mmio && (a & ~1u) == 0177776) {
        m->cpu.psw = v;
        return 0;
    }
    if (pa < m->ram_top) {
        m->ram[pa] = (uint8_t)v;
        m->ram[pa + 1] = (uint8_t)(v >> 8);
        return 0;
    }
    device_t *d = dev_at(m, pa);
    if (!d || !d->wr)
        return 1;
    d->wr(m, d, pa - d->base, 3, v);
    return 0;
}

int machine_poke(machine_t *m, uint32_t pa, uint16_t v)
{
    pa &= ~1u;
    if (pa < m->ram_top) {
        m->ram[pa] = (uint8_t)v;
        m->ram[pa + 1] = (uint8_t)(v >> 8);
        return 0;
    }
    return 1;
}

/* ------------------------------------------------------------ --exec */
static unsigned g16(const uint8_t *b) { return (unsigned)(b[0] | b[1] << 8); }

/* An executable (.px, toolchain/src/obj.h) run as libsys's exec runs it
 * (docs/loader.md), right after the reset: its resident segments into frames
 * 0-6 (zeroed first), its banks into the highest frames below 4 MB (bank n's
 * KISAR6 value at 000600 + 2(n-1), the loader's table), the mapping on with
 * every page on its own frame, a system block with no parent at 000500 (its
 * exit goes to the ROM, which boots the BASIC; its rd_top below the banks), SP
 * and PC from its header, priority 7. Returns non-zero (and err) if it cannot
 * run. */
int machine_exec(machine_t *m, const char *path, char *err, int errlen)
{
    FILE *f = fopen(path, "rb");
    if (!f) {
        snprintf(err, (size_t)errlen, "%s: cannot read", path);
        return 1;
    }
    static uint8_t b[16ul * 65536 + 2];      /* (a .px up to 1 MB) */
    size_t n = fread(b, 1, sizeof b - 2, f);
    fclose(f);
    b[n] = b[n + 1] = 0;
    if (n < 16 || memcmp(b, "uPX1", 4) || g16(b + 4) != 1) {
        snprintf(err, (size_t)errlen, "%s: not an executable (uPX1, version 1)", path);
        return 1;
    }
    unsigned flags = g16(b + 6), entry = g16(b + 8), sp = g16(b + 10);
    unsigned nseg = g16(b + 12), want = g16(b + 14);
    int has_gpu = 0, has_audio = 0;
    for (int i = 0; i < m->ndev; i++) {
        has_gpu |= !strcmp(m->dev[i].type, "gpu");
        has_audio |= !strcmp(m->dev[i].type, "audio");
    }
    const char *lack = (flags & 1) && !m->cpu.eis ? "EIS" : (flags & 2) && !has_gpu ? "a GPU"
        : (flags & 4) && !has_audio ? "an audio device" : (flags & 8) && m->paw <= 22
        ? "23-bit mapping" : NULL;
    if (lack) {
        snprintf(err, (size_t)errlen, "%s: it needs %s (NOT AVAILABLE)", path, lack);
        return 1;
    }
    if (!m->mapping || m->ram_top < 0160000) {
        snprintf(err, (size_t)errlen, "%s: the machine has no mapping or less than 56 KB of RAM",
                 path);
        return 1;
    }
    if (nseg == 0 || 16 + 12 * (size_t)nseg > n) {
        snprintf(err, (size_t)errlen, "%s: a bad header", path);
        return 1;
    }
    unsigned nbank = 0, rtop = 01000;               /* the banks: 1, 2... in order */
    for (unsigned k = 0; k < nseg; k++) {
        const uint8_t *s = b + 16 + 12 * k;
        unsigned addr = g16(s), fsize = g16(s + 2), msize = g16(s + 4), bank = g16(s + 6);
        unsigned long off = g16(s + 8) | (unsigned long)g16(s + 10) << 16;
        if (off + fsize > n || fsize > msize || (addr & 1)) {
            snprintf(err, (size_t)errlen, "%s: segment %u is bad", path, k);
            return 1;
        }
        if (bank) {
            if (bank != nbank + 1 || bank > 48 || addr != 0140000 || msize > 8192) {
                snprintf(err, (size_t)errlen, "%s: segment %u: not bank %u at 140000-157777",
                         path, k, nbank + 1);
                return 1;
            }
            nbank++;
        } else if (addr < 01000 || addr + msize > 0160000) {
            snprintf(err, (size_t)errlen, "%s: segment %u is not resident in 001000-157777",
                     path, k);
            return 1;
        } else if (addr + msize > rtop)
            rtop = addr + msize;
    }
    unsigned top = m->ram_top >> 13;                /* the banks' frames: the highest below 4 MB */
    if (top > 512)
        top = 512;
    if (nbank && rtop > 0120000) {
        snprintf(err, (size_t)errlen, "%s: with banks the resident part ends below 120000", path);
        return 1;
    }
    if (nbank && top < 8 + nbank) {
        snprintf(err, (size_t)errlen, "%s: no room for its %u banks", path, nbank);
        return 1;
    }
    unsigned bank0 = top - nbank;                   /* bank n in frame bank0 + n - 1 */
    memset(m->ram, 0, 0160000);
    unsigned sum = 0;
    for (unsigned k = 0; k < nseg; k++) {
        const uint8_t *s = b + 16 + 12 * k;
        unsigned addr = g16(s), fsize = g16(s + 2), msize = g16(s + 4), bank = g16(s + 6);
        unsigned long off = g16(s + 8) | (unsigned long)g16(s + 10) << 16;
        uint8_t *to = m->ram + addr;
        if (bank) {
            to = m->ram + ((unsigned long)(bank0 + bank - 1) << 13);
            memset(to, 0, 8192);
            memcpy(to, b + off, fsize);
        } else
            memcpy(to, b + off, fsize);
        (void)msize;
        for (unsigned i = 0; i < fsize; i += 2)
            sum += b[off + i] | (i + 1 < fsize ? b[off + i + 1] << 8 : 0);
    }
    for (unsigned k = 1; k <= nbank; k++) {         /* the loader's table */
        unsigned v = (bank0 + k - 1) << 7;
        m->ram[0600 + 2 * (k - 1)] = (uint8_t)v;
        m->ram[0600 + 2 * (k - 1) + 1] = (uint8_t)(v >> 8);
    }
    if ((sum & 0xFFFF) != want) {
        snprintf(err, (size_t)errlen, "%s: its sum does not match (BAD FILE)", path);
        return 1;
    }
    uint8_t *blk = m->ram + 0500;           /* the system block: no parent */
    memcpy(blk, "uPS1", 4);
    const char *base = strrchr(path, '/');
    const char *b2 = strrchr(path, '\\');
    base = b2 && (!base || b2 > base) ? b2 + 1 : base ? base + 1 : path;
    for (int i = 0; i < 16 && base[i] && base[i] != '.'; i++)
        blk[42 + i] = (uint8_t)(base[i] >= 'a' && base[i] <= 'z' ? base[i] - 32 : base[i]);
    if (nbank) {                                    /* rd_top: the RAM disk below the banks */
        unsigned rd = (bank0 - 7) * 16;
        blk[38] = (uint8_t)rd;
        blk[39] = (uint8_t)(rd >> 8);
    }
    for (unsigned p = 0; p < 7; p++)
        m->frame[p] = (uint16_t)p;
    m->frame[7] = (uint16_t)(m->paw > 22 ? 0777 : m->io_base >> 13);
    m->map_en = 1;
    m->cpu.r[6] = (uint16_t)sp;
    m->cpu.r[7] = (uint16_t)entry;
    m->cpu.psw = 0340;
    return 0;
}
