/* debug.c - The debugger console of the emulator (see debug.h) */
#include "debug.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "periph.h"
#include "term.h"

static const char *const HELP =
    "  regs                      registers, PSW and cycles            (r)\n"
    "  step [N]                  N instructions, showing them           (s)\n"
    "  run                       continue                               (c)\n"
    "  go ADDR                   PC = ADDR and continue\n"
    "  until ADDR                continue up to ADDR\n"
    "  mem [ADDR [N]]            examine N words                        (m)\n"
    "  dep ADDR V...             deposit words\n"
    "  set R V                   register (r0-r7, sp, pc, psw) = V\n"
    "  dis [ADDR [N]]            disassemble N instructions             (u)\n"
    "  bp [ADDR] | bp del ADDR | bp clear    breakpoints\n"
    "  wp ADDR [r|w|rw] | wp del ADDR | wp clear   watchpoints on data\n"
    "  trace on [FILE] | trace off           one line per instruction\n"
    "  prof on | off | clear | show [N]     where the cycles go\n"
    "  sym NAME | sym ADDR       look a symbol up\n"
    "  sw [V] | disp             switch register / display register\n"
    "  screen                    the VGA screen as text\n"
    "  stats                     cycles, time, interrupts, bus errors\n"
    "  reset                     power-on reset\n"
    "  quit                      end the emulator                       (q)\n"
    "Numbers in octal (0x hexadecimal, 10. decimal); registers, symbols and + - are allowed.\n";

void dbg_init(dbg_t *d, machine_t *m, int tty)
{
    memset(d, 0, sizeof *d);
    d->m = m;
    d->tty = tty;
}

void dbg_free(dbg_t *d)
{
    sym_free(&d->sym);
    if (d->trace && d->trace != stdout)
        fclose(d->trace);
    free(d->m->bp);
    free(d->m->wp);
    free(d->m->prof_cyc);
    free(d->m->prof_cnt);
    d->m->bp = d->m->wp = NULL;
    d->m->prof_cyc = d->m->prof_cnt = NULL;
}

static uint8_t *bitmap(uint8_t **p, size_t n)
{
    if (!*p)
        *p = calloc(1, n);
    return *p;
}

static int bp_get(machine_t *m, uint16_t a)
{
    return m->bp && (m->bp[a >> 4] >> ((a >> 1) & 7) & 1);
}

static void bp_put(machine_t *m, uint16_t a, int on)
{
    uint8_t *b = bitmap(&m->bp, 4096);
    if (on)
        b[a >> 4] |= (uint8_t)(1 << ((a >> 1) & 7));
    else
        b[a >> 4] &= (uint8_t)~(1 << ((a >> 1) & 7));
}

/* ---------------------------------------------------------------- helpers */
static int vrd(void *ctx, uint16_t a, uint16_t *v)
{
    return machine_vread(ctx, a, v);
}

static int regno(const char *s)
{
    static const char *const N[] = { "r0", "r1", "r2", "r3", "r4", "r5", "r6", "r7", "sp", "pc", "psw" };
    static const int R[] = { 0, 1, 2, 3, 4, 5, 6, 7, 6, 7, 8 };
    for (int i = 0; i < 11; i++) {
        const char *a = N[i], *b = s;
        while (*a && tolower((unsigned char)*b) == *a)
            a++, b++;
        if (!*a && !*b)
            return R[i];
    }
    return -1;
}

static int term_value(dbg_t *d, const char *t, long *v)
{
    char *end;
    if (!*t)
        return -1;
    if (isdigit((unsigned char)*t)) {
        size_t n = strlen(t);
        if (t[0] == '0' && (t[1] == 'x' || t[1] == 'X'))
            *v = strtol(t + 2, &end, 16);
        else if (t[n - 1] == '.') {
            *v = strtol(t, &end, 10);
            if (*end == '.')
                end++;
        } else
            *v = strtol(t, &end, 8);
        return *end ? -1 : 0;
    }
    int r = regno(t);
    if (r >= 0) {
        *v = r == 8 ? d->m->cpu.psw : d->m->cpu.r[r];
        return 0;
    }
    uint16_t s;
    if (!sym_lookup(&d->sym, t, &s)) {
        *v = s;
        return 0;
    }
    return -1;
}

/* expr: terms joined by + and - */
static int expr(dbg_t *d, const char *s, uint16_t *out)
{
    long total = 0;
    int sign = 1;
    char t[64];
    while (*s) {
        if (*s == '+' || *s == '-') {
            sign = *s == '-' ? -1 : 1;
            s++;
            continue;
        }
        size_t n = strcspn(s, "+-");
        if (n >= sizeof t)
            return -1;
        memcpy(t, s, n);
        t[n] = 0;
        long v;
        if (term_value(d, t, &v)) {
            printf("?%s: not a number, register or symbol\n", t);
            return -1;
        }
        total += sign * v;
        s += n;
    }
    *out = (uint16_t)total;
    return 0;
}

static void addr_text(dbg_t *d, uint16_t a, char *o, size_t n)
{
    uint16_t off;
    const char *s = sym_below(&d->sym, a, &off);
    if (s && off < 01000)
        snprintf(o, n, off ? "%s+%o" : "%s", s, off);
    else
        o[0] = 0;
}

static int show_instr_at(dbg_t *d, FILE *f, uint16_t pc, int labels);

static int show_instr(dbg_t *d, FILE *f, uint16_t pc)
{
    return show_instr_at(d, f, pc, 0);
}

/* labels: the listing shows the labels on their own lines, so the column of
 * the symbol is only for the places in between */
static int show_instr_at(dbg_t *d, FILE *f, uint16_t pc, int labels)
{
    char text[80], where[48];
    uint16_t w[3];
    int n = dis(pc, vrd, d->m, &d->sym, text, sizeof text, w);
    addr_text(d, pc, where, sizeof where);
    if (labels && sym_exact(&d->sym, pc))
        where[0] = 0;
    fprintf(f, "%06o (%04X) ", pc, pc);
    for (int i = 0; i < 3; i++) {
        if (i < n)
            fprintf(f, "%06o ", w[i]);
        else
            fprintf(f, "       ");
    }
    fprintf(f, " %-28s %s\n", text, where[0] ? where : "");
    return n;
}

static void show_regs(dbg_t *d)
{
    cpu_t *c = &d->m->cpu;
    for (int i = 0; i < 8; i++) {
        static const char *const N[8] = { "R0", "R1", "R2", "R3", "R4", "R5", "SP", "PC" };
        printf("%s=%06o (%04X)%s", N[i], c->r[i], c->r[i], i == 3 || i == 7 ? "\n" : "  ");
    }
    uint16_t p = c->psw;
    printf("PSW=%06o (%04X) priority %d %c%c%c%c%c   %llu cycles (%.6f s), %llu instructions\n",
           p, p, (p >> 5) & 7, (p & 020) ? 'T' : '-', (p & 010) ? 'N' : 'n',
           (p & 4) ? 'Z' : 'z', (p & 2) ? 'V' : 'v', (p & 1) ? 'C' : 'c',
           (unsigned long long)d->m->cycles, (double)d->m->cycles / (double)d->m->clock_hz,
           (unsigned long long)c->instret);
}

static void trace_line(machine_t *m, void *ctx)
{
    dbg_t *d = ctx;
    cpu_t *c = &m->cpu;
    char text[80];
    uint16_t w[3];
    dis(c->ipc, vrd, m, &d->sym, text, sizeof text, w);
    fprintf(d->trace, "%06o %-28s r0=%06o r1=%06o r2=%06o r3=%06o r4=%06o r5=%06o sp=%06o psw=%06o%s\n",
            c->ipc, text, c->r[0], c->r[1], c->r[2], c->r[3], c->r[4], c->r[5], c->r[6], c->psw,
            c->trapped ? " [trap]" : "");
}

static device_t *dev_type(machine_t *m, const char *type)
{
    for (int i = 0; i < m->ndev; i++)
        if (!strcmp(m->dev[i].type, type))
            return &m->dev[i];
    return NULL;
}

/* Runs n instructions (or interrupt entries) inside the debugger; it gives
 * up after 10 s of emulated time (a WAIT with no interrupt) */
static void run_steps(dbg_t *d, long n)
{
    machine_t *m = d->m;
    static volatile int no_stop;
    m->steps = n;
    m->bp_skip = 1;
    m->cpu.halted = 0;
    machine_run(m, m->cycles + (uint64_t)m->clock_hz * 10, &no_stop);
    if (m->brk == BRK_NONE)
        printf("[%s for 10 s]\n", m->cpu.waiting ? "WAIT with no interrupt" : "running");
    m->steps = 0;
}

static void step_cmd(dbg_t *d, long n)
{
    machine_t *m = d->m;
    if (n <= 20) {                      /* one at a time, showing each */
        for (long i = 0; i < n; i++) {
            uint16_t pc = m->cpu.r[7];
            run_steps(d, 1);
            show_instr(d, stdout, pc);
            if (m->brk != BRK_STEPS)
                break;
        }
    } else {
        run_steps(d, n);
    }
    char why[160];
    if (m->brk != BRK_STEPS && dbg_reason(d, why, sizeof why))
        printf("%s\n", why);
    show_regs(d);
}

const char *dbg_reason(dbg_t *d, char *buf, int n)
{
    machine_t *m = d->m;
    char where[48];
    addr_text(d, m->cpu.r[7], where, sizeof where);
    switch (m->brk) {
    case BRK_BP:
        snprintf(buf, (size_t)n, "[breakpoint at %06o %s]", m->cpu.r[7], where);
        return buf;
    case BRK_WP:
        snprintf(buf, (size_t)n, "[watchpoint: %s %06o (%04X)]", m->brk_write ? "write to" : "read of",
                 m->brk_addr, m->brk_addr);
        return buf;
    case BRK_HALT:
        snprintf(buf, (size_t)n, "[HALT at %06o (%04X)]", m->cpu.r[7], m->cpu.r[7]);
        return buf;
    default:
        return NULL;
    }
}

/* ------------------------------------------------------------- profiler */
typedef struct {
    uint64_t cyc, cnt;
    uint16_t pc;
} prof_row_t;

static int by_cycles(const void *a, const void *b)
{
    const prof_row_t *x = a, *y = b;
    return x->cyc < y->cyc ? 1 : x->cyc > y->cyc ? -1 : 0;
}

void dbg_prof_show(dbg_t *d, int top)
{
    machine_t *m = d->m;
    if (!m->prof_cyc) {
        printf("?the profiler is off (prof on)\n");
        return;
    }
    static prof_row_t rows[32768];
    int n = 0;
    uint64_t total = 0;
    for (int i = 0; i < 32768; i++)
        if (m->prof_cnt[i]) {
            rows[n].cyc = m->prof_cyc[i];
            rows[n].cnt = m->prof_cnt[i];
            rows[n].pc = (uint16_t)(2 * i);
            total += rows[n].cyc;
            n++;
        }
    if (!total) {
        printf("no instructions counted yet\n");
        return;
    }
    /* by routine: the symbol at or below each address */
    typedef struct { const char *name; uint64_t cyc, cnt; } fn_t;
    static fn_t fns[4096];
    int nf = 0;
    for (int i = 0; i < n; i++) {
        uint16_t off;
        const char *s = sym_below(&d->sym, rows[i].pc, &off);
        if (!s)
            s = "?";
        int k = 0;
        while (k < nf && strcmp(fns[k].name, s))
            k++;
        if (k == nf && nf < 4096)
            fns[nf++] = (fn_t){ s, 0, 0 };
        if (k < nf) {
            fns[k].cyc += rows[i].cyc;
            fns[k].cnt += rows[i].cnt;
        }
    }
    for (int i = 0; i < nf; i++)                    /* sort by cycles (few) */
        for (int j = i + 1; j < nf; j++)
            if (fns[j].cyc > fns[i].cyc) {
                fn_t t = fns[i];
                fns[i] = fns[j];
                fns[j] = t;
            }
    printf("%llu cycles in %d addresses\nBy routine (the symbol at or below):\n",
           (unsigned long long)total, n);
    for (int i = 0; i < nf && i < top; i++)
        printf("  %6.2f%%  %12llu cycles  %10llu instructions  %s\n",
               100.0 * (double)fns[i].cyc / (double)total, (unsigned long long)fns[i].cyc,
               (unsigned long long)fns[i].cnt, fns[i].name);
    qsort(rows, (size_t)n, sizeof rows[0], by_cycles);
    printf("By address:\n");
    for (int i = 0; i < n && i < top; i++) {
        printf("  %6.2f%%  %10llu  %8llu  ", 100.0 * (double)rows[i].cyc / (double)total,
               (unsigned long long)rows[i].cyc, (unsigned long long)rows[i].cnt);
        show_instr(d, stdout, rows[i].pc);
    }
}

/* ------------------------------------------------------------------ input */
static int read_line(dbg_t *d, char *buf, int n)
{
    if (!d->tty) {
        if (!fgets(buf, n, stdin))
            return -1;
        buf[strcspn(buf, "\r\n")] = 0;
        printf("%s\n", buf);            /* echo, for transcripts */
        return 0;
    }
    int len = 0;
    for (;;) {
        int k = term_key();
        if (k < 0) {
            if (d->idle && d->idle(d->idle_ctx))
                return -1;
            term_sleep_us(10000);
            continue;
        }
        if (k == '\r' || k == '\n') {
            printf("\n");
            buf[len] = 0;
            return 0;
        }
        if ((k == 8 || k == 127) && len > 0) {
            len--;
            printf("\b \b");
        } else if (k == 3) {            /* Ctrl-C: drop the line */
            printf("^C\n");
            buf[0] = 0;
            return 0;
        } else if (k >= 32 && k < 127 && len < n - 1) {
            buf[len++] = (char)k;
            putchar(k);
        }
        fflush(stdout);
    }
}

/* --------------------------------------------------------------- commands */
int dbg_prompt(dbg_t *d, const char *why)
{
    machine_t *m = d->m;
    char line[256], why2[160];
    if (d->temp_bp) {                   /* the breakpoint of until goes */
        bp_put(m, d->temp_addr, 0);
        d->temp_bp = 0;
    }
    if (!why)
        why = dbg_reason(d, why2, sizeof why2);
    if (why)
        printf("%s\n", why);
    show_instr(d, stdout, m->cpu.r[7]);
    d->dis_next = m->cpu.r[7];
    for (;;) {
        printf("dbg> ");
        fflush(stdout);
        if (read_line(d, line, sizeof line))
            return 1;
        char *tok[16];
        int nt = 0;
        for (char *p = strtok(line, " \t,"); p && nt < 16; p = strtok(NULL, " \t,"))
            tok[nt++] = p;
        if (!nt)
            continue;
        const char *c = tok[0];
        uint16_t a, v;
#define IS(x) (!strcmp(c, x))
#define ARG(i, var) (nt > (i) && !expr(d, tok[i], &(var)))
        if (IS("help") || IS("?") || IS("h")) {
            fputs(HELP, stdout);
        } else if (IS("regs") || IS("r")) {
            show_regs(d);
        } else if (IS("step") || IS("s")) {
            long n = 1;
            if (nt > 1) {
                if (!ARG(1, v))
                    continue;
                n = v ? v : 1;
            }
            step_cmd(d, n);
            show_instr(d, stdout, m->cpu.r[7]);
            d->dis_next = m->cpu.r[7];
        } else if (IS("run") || IS("c") || IS("cont")) {
            m->cpu.halted = 0;
            m->bp_skip = 1;
            return 0;
        } else if (IS("go") || IS("until")) {
            if (!ARG(1, a)) {
                printf("?%s ADDR\n", c);
                continue;
            }
            m->cpu.halted = 0;
            if (IS("go")) {
                m->cpu.r[7] = a;
                m->bp_skip = 0;
            } else {                    /* a breakpoint that goes at the next stop */
                m->bp_skip = 1;
                if (!bp_get(m, a)) {
                    bp_put(m, a, 1);
                    d->temp_bp = 1;
                    d->temp_addr = a;
                }
            }
            return 0;
        } else if (IS("mem") || IS("m")) {
            uint16_t n = 8;
            a = d->mem_next;
            if (nt > 1 && !ARG(1, a))
                continue;
            if (nt > 2 && !ARG(2, n))
                continue;
            a &= (uint16_t)~1u;
            for (unsigned i = 0; i < n; i++) {
                if (i % 4 == 0)
                    printf("%s%06o (%04X):", i ? "\n" : "", (uint16_t)(a + 2 * i), (uint16_t)(a + 2 * i));
                if (machine_vread(m, (uint16_t)(a + 2 * i), &v))
                    printf("  ------ (----)");
                else
                    printf("  %06o (%04X)", v, v);
            }
            printf("\n");
            d->mem_next = (uint16_t)(a + 2 * n);
        } else if (IS("dep") || IS("d")) {
            if (!ARG(1, a) || nt < 3) {
                printf("?dep ADDR V...\n");
                continue;
            }
            for (int i = 2; i < nt; i++) {
                if (expr(d, tok[i], &v))
                    break;
                if (machine_vwrite(m, (uint16_t)((a & ~1u) + 2 * (i - 2)), v))
                    printf("?nothing at %06o\n", (uint16_t)((a & ~1u) + 2 * (i - 2)));
            }
        } else if (IS("set")) {
            int r = nt > 1 ? regno(tok[1]) : -1;
            if (r < 0 || !ARG(2, v)) {
                printf("?set R V (r0-r7, sp, pc, psw)\n");
                continue;
            }
            if (r == 8)
                m->cpu.psw = v;
            else
                m->cpu.r[r] = v;
        } else if (IS("dis") || IS("u")) {
            uint16_t n = 10;
            a = d->dis_next & (uint16_t)~1u;
            if (nt > 1 && !ARG(1, a))
                continue;
            if (nt > 2 && !ARG(2, n))
                continue;
            a &= (uint16_t)~1u;
            for (unsigned i = 0; i < n; i++) {
                const char *s = sym_exact(&d->sym, a);
                if (s)
                    printf("%s:\n", s);
                a = (uint16_t)(a + 2 * show_instr_at(d, stdout, a, 1));
            }
            d->dis_next = a;
        } else if (IS("bp")) {
            if (nt == 1) {
                int any = 0;
                for (unsigned x = 0; m->bp && x < 0200000; x += 2)
                    if (bp_get(m, (uint16_t)x)) {
                        char w[48];
                        addr_text(d, (uint16_t)x, w, sizeof w);
                        printf("  %06o (%04X) %s\n", x, x, w);
                        any = 1;
                    }
                if (!any)
                    printf("no breakpoints\n");
            } else if (!strcmp(tok[1], "clear")) {
                free(m->bp);
                m->bp = NULL;
            } else if (!strcmp(tok[1], "del")) {
                if (ARG(2, a))
                    bp_put(m, a, 0);
            } else if (ARG(1, a)) {
                bp_put(m, a, 1);
            }
        } else if (IS("wp")) {
            if (nt == 1) {
                int any = 0;
                for (unsigned x = 0; m->wp && x < 0200000; x += 2)
                    if (m->wp[x >> 1]) {
                        printf("  %06o (%04X) %s%s\n", x, x, m->wp[x >> 1] & WP_R ? "r" : "",
                               m->wp[x >> 1] & WP_W ? "w" : "");
                        any = 1;
                    }
                if (!any)
                    printf("no watchpoints\n");
            } else if (!strcmp(tok[1], "clear")) {
                free(m->wp);
                m->wp = NULL;
            } else if (!strcmp(tok[1], "del")) {
                if (ARG(2, a) && m->wp)
                    m->wp[a >> 1] = 0;
            } else if (ARG(1, a)) {
                int how = WP_R | WP_W;
                if (nt > 2)
                    how = (strchr(tok[2], 'r') ? WP_R : 0) | (strchr(tok[2], 'w') ? WP_W : 0);
                bitmap(&m->wp, 32768)[a >> 1] = (uint8_t)how;
            }
        } else if (IS("trace")) {
            if (nt > 1 && !strcmp(tok[1], "on")) {
                if (d->trace && d->trace != stdout)
                    fclose(d->trace);
                d->trace = nt > 2 ? fopen(tok[2], "w") : stdout;
                if (!d->trace) {
                    printf("?%s: cannot write\n", tok[2]);
                    continue;
                }
                m->trace = trace_line;
                m->trace_ctx = d;
            } else if (nt > 1 && !strcmp(tok[1], "off")) {
                if (d->trace && d->trace != stdout)
                    fclose(d->trace);
                d->trace = NULL;
                m->trace = NULL;
            } else {
                printf("?trace on [FILE] | trace off\n");
            }
        } else if (IS("prof")) {
            const char *o = nt > 1 ? tok[1] : "show";
            if (!strcmp(o, "on")) {
                if (!m->prof_cyc) {
                    m->prof_cyc = calloc(32768, sizeof *m->prof_cyc);
                    m->prof_cnt = calloc(32768, sizeof *m->prof_cnt);
                }
            } else if (!strcmp(o, "off")) {
                free(m->prof_cyc);
                free(m->prof_cnt);
                m->prof_cyc = m->prof_cnt = NULL;
            } else if (!strcmp(o, "clear")) {
                if (m->prof_cyc) {
                    memset(m->prof_cyc, 0, 32768 * sizeof *m->prof_cyc);
                    memset(m->prof_cnt, 0, 32768 * sizeof *m->prof_cnt);
                }
            } else if (!strcmp(o, "show")) {
                uint16_t n = 20;
                if (nt > 2 && !ARG(2, n))
                    continue;
                dbg_prof_show(d, n);
            } else {
                printf("?prof on | off | clear | show [N]\n");
            }
        } else if (IS("sym")) {
            if (nt < 2) {
                printf("?sym NAME | sym ADDR (%d symbols)\n", d->sym.n);
                continue;
            }
            if (!sym_lookup(&d->sym, tok[1], &v)) {
                printf("%s = %06o (%04X)\n", tok[1], v, v);
            } else if (!expr(d, tok[1], &a)) {
                char w[48];
                addr_text(d, a, w, sizeof w);
                printf("%06o (%04X) %s\n", a, a, w[0] ? w : "(no symbol)");
            }
        } else if (IS("sw") || IS("disp")) {
            device_t *s = dev_type(m, "swr");
            if (!s) {
                printf("?the machine has no switch register\n");
                continue;
            }
            if (IS("sw") && nt > 1) {
                if (ARG(1, v))
                    swr_set(s, v);
            } else if (IS("sw")) {
                machine_vread(m, 0177570, &v);
                printf("switches %06o (%04X)\n", v, v);
            } else {
                v = swr_display(s);
                printf("display %06o (%04X)\n", v, v);
            }
        } else if (IS("screen")) {
            device_t *g = dev_type(m, "vga");
            if (!g) {
                printf("?the machine has no screen\n");
                continue;
            }
            vga_t *s = g->st;
            for (int r = 0; r < 30; r++) {
                char t[41];
                for (int x = 0; x < 40; x++) {
                    int ch = s->screen[r * 40 + x] & 0xFF;
                    t[x] = ch >= 0x20 && ch < 0x7F ? (char)ch : '.';
                }
                t[40] = 0;
                printf("|%s|\n", t);
            }
        } else if (IS("stats")) {
            printf("%llu cycles, %.6f s emulated, %llu instructions, %llu interrupts, "
                   "%llu bus errors\n", (unsigned long long)m->cycles,
                   (double)m->cycles / (double)m->clock_hz, (unsigned long long)m->cpu.instret,
                   (unsigned long long)m->irqs_taken, (unsigned long long)m->bus_errors);
        } else if (IS("reset")) {
            machine_reset(m);
            show_instr(d, stdout, m->cpu.r[7]);
        } else if (IS("quit") || IS("q") || IS("exit")) {
            return 1;
        } else {
            printf("?%s: unknown command (help)\n", c);
        }
#undef IS
#undef ARG
    }
}
