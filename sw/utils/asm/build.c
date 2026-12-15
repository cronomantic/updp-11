/* build.c - Asm: the editor's orders B, which assembles the text, and then writes
 * the program as an executable (.px, docs/toolchain.md section 5) or shows the
 * errors and goes to one, and E, which runs it and comes back
 */
#include <errno.h>
#include <string.h>
#include "asm.h"
#include "disk.h"
#include "edit.h"
#include "ui.h"

static char line[64];

/* s at the end of line, in capitals */
static void add(const char *s)
{
    unsigned n = strlen(line);
    while (*s && n < sizeof line - 1)
        line[n++] = (char)ui_upper(*s++);
    line[n] = 0;
}

static void add_number(unsigned long n)
{
    char s[12];
    add(ui_dec(s, n, 1));
}

/* --------------------------------------------------- the files included */
static long include_from(int d, const char *name, int region, unsigned off, unsigned max)
{
    static unsigned char buf[256];
    unsigned n = 0, k = 0;
    int c;
    if (st_name(dk_path(d, name)) < 0 || st_ready() < 0 || (c = st_find()) < 0 || st_ftype == 2)
        return -1;
    st_slot = c;
    st_setlen();
    if (st_lenh || st_len > max || st_ropen() < 0)
        return -1;
    for (n = 0; n < st_len; n++) {
        if ((c = st_getc()) < 0)
            return -1;
        buf[k++] = (unsigned char)c;
        if (k == sizeof buf || n + 1 == st_len) {
            scr_put(region, off, buf, k);
            scr_unmap();
            off += k;
            k = 0;
        }
    }
    return st_rclose() < 0 ? -1 : (long)n;
}

/* on the device of the text, or else on the card, the flash or the RAM disk */
long as_include(const char *name, int region, unsigned off, unsigned max)
{
    static const unsigned char others[3] = {1, 0, 2};
    char s[17];
    long n;
    int k;
    for (k = 0; k < 16 && name[k]; k++)
        s[k] = (char)ui_upper(name[k]);
    s[k] = 0;
    n = include_from(doc_dev, s, region, off, max);
    for (k = 0; k < 3 && n < 0; k++)
        if (others[k] != doc_dev)
            n = include_from(others[k], s, region, off, max);
    return n;
}

/* ----------------------------------------------------------- the errors */
static void describe(const struct as_error *e)
{
    if (e->file) {                      /* (in one included, its line) */
        add(src_name(e->file));
        add(" ");
        add_number((unsigned long)e->file_line + 1);
        add(": ");
    }
    if (e->what[0]) {
        add(e->what);
        add(": ");
    }
    add(e->msg);
}

#define ROWS 24
static int choose_error(int n)
{
    int sel = 0;
    ui_clear(UI_TEXT);
    line[0] = 0;
    add(" ");
    add_number(as_nerrors);
    add(as_nerrors > AS_ERRORS ? " ERRORS: THE FIRST ONES" : " ERRORS");
    ui_bar(0, line);
    ui_bar(MSG_ROW, " ENTER GO TO IT  ESC THE TEXT");
    for (;;) {
        for (int k = 0; k < n; k++) {
            int colour = k == sel ? UI_SEL : UI_TEXT;
            line[0] = 0;
            add_number((unsigned long)as_errors[k].line + 1);
            ui_fill(0, 2 + k, UI_COLS, colour);
            ui_text(5 - (int)strlen(line), 2 + k, line, colour);
            line[0] = 0;
            describe(&as_errors[k]);
            ui_text(6, 2 + k, line, colour);
        }
        int c = key();
        if (c == K_MENU)
            return -1;
        if (c == K_ENTER)
            return sel;
        if (c == K_DOWN && sel + 1 < n)
            sel++;
        else if (c == K_UP && sel)
            sel--;
    }
}

static void show_errors(void)
{
    int n = as_nerrors < AS_ERRORS ? (int)as_nerrors : AS_ERRORS, k = 0;
    if (n > 1)
        k = choose_error(n);
    if (k < 0) {
        line[0] = 0;
        add_number(as_nerrors);
        add(" ERRORS");
    } else {
        to_line(as_errors[k].line);
        line[0] = 0;
        describe(&as_errors[k]);
    }
    message(line, UI_WARN);
}

/* ---------------------------------------------------------- the program */
#define STACK 0160000u          /* where its stack starts (as ld11) */
#define PX_HEAD 28

static char name[17];
static int named;               /* it has been written before, there */
static int dev;
static unsigned frames;         /* what the assembling took */

static int put2(unsigned v)
{
    return st_putc(v & 0377) < 0 || st_putc(v >> 8 & 0377) < 0;
}

/* the code as an executable of one segment, to device d -> 0, or -1 (errno) */
static int write_px(int d, const char *as)
{
    static unsigned char buf[256];
    unsigned len = (unsigned)as_len, sum = 0;
    for (unsigned k = 0, n; k < len; k += n) {
        n = len - k < sizeof buf ? len - k : sizeof buf;
        scr_get(R_CODE, as_low + k, buf, n);
        for (unsigned i = 0; i < n; i++)
            sum += (k + i) & 1 ? (unsigned)buf[i] << 8 : buf[i];
    }
    scr_unmap();
    if (fits(d, as, as_len + PX_HEAD) < 0 || st_name(dk_path(d, as)) < 0 || st_ready() < 0 ||
        st_create() < 0)
        return -1;
    st_wtype = 2;
    st_aux1 = st_aux2 = 0;
    if (st_wopen() < 0)
        return -1;
    if (put2('u' | 'P' << 8) || put2('X' | '1' << 8) || put2(1) || put2(0) || put2(as_entry) ||
        put2(STACK) || put2(1) || put2(sum) ||
        put2(as_low) || put2(len) || put2((unsigned)as_size) || put2(0) || put2(PX_HEAD) || put2(0))
        return -1;
    for (unsigned k = 0, n; k < len; k += n) {
        n = len - k < sizeof buf ? len - k : sizeof buf;
        scr_get(R_CODE, as_low + k, buf, n);
        scr_unmap();
        for (unsigned i = 0; i < n; i++)
            if (st_putc(buf[i]) < 0)
                return -1;
    }
    return st_wclose() < 0 ? -1 : 0;
}

/* -> 1 if there is a program, or 0 with what is wrong */
static int assemble(void)
{
    frames = VGA_FRM;
    message("ASSEMBLING...", UI_TEXT);
    if (!as_run()) {
        show_errors();
        return 0;
    }
    frames = VGA_FRM - frames;
    if (!as_len) {
        message("THERE IS NO CODE", UI_WARN);
        return 0;
    }
    if (as_low < 01000 || as_low + as_size > 0160000ul || as_low & 1) {
        message("THE CODE GOES OUT OF 001000-157777", UI_WARN);
        return 0;
    }
    return 1;
}

void build(void)
{
    int d;
    char to[17];
    if (!assemble())
        return;
    line[0] = 0;                        /* "512 BYTES 1.2 S: F FLASH S SD R RAM" */
    add_number(as_len);
    add(" BYTES ");
    add_number(frames / 60);
    add(".");
    add_number(frames % 60 / 6);
    add(" S: F FLASH S SD R RAM");
    if ((d = which_device(line)) < 0) {
        message("NOT WRITTEN", UI_WARN);
        return;
    }
    strcpy(to, name);
    if (ask("AS:", to, 16, 1) <= 0) {
        message("NOT WRITTEN", UI_WARN);
        return;
    }
    if (is_text(d, to)) {
        message("THAT IS THE TEXT: ANOTHER NAME", UI_WARN);
        return;
    }
    if (!named || d != dev || strcmp(to, name)) {
        int e = dk_exists(d, to);
        if (e < 0) {
            failed("NOT WRITTEN");
            return;
        }
        if (e && !yes("IT IS THERE: REPLACE IT? (Y/N)")) {
            message("NOT WRITTEN", UI_WARN);
            return;
        }
    }
    message("WRITING...", UI_TEXT);
    dev = d;
    strcpy(name, to);
    named = 0;
    if (write_px(d, name) < 0) {
        failed("NOT WRITTEN");
        return;
    }
    named = 1;
    line[0] = 0;
    add("WRITTEN: RUN \"");
    add(dk_path(d, name));
    add("\"");
    message(line, UI_GOOD);
}

/* ------------------------------------------------------------ running it */
#define RUN_NAME "ASM$RUN"      /* the program, on the RAM disk */

void run_it(void)
{
    unsigned csr, top;
    int code;
    if (!assemble() || !save_first())
        return;
    message("", UI_TEXT);
    if (write_px(2, RUN_NAME) < 0) {
        failed("RAM");
        return;
    }
    let_go();
    csr = VGA_CSR & VGA_UCH;
    top = rd_top;
    rd_top = scr_low();         /* (its frames below the text and the rest: exec) */
    errno = 0;
    ui_clear(UI_COLOUR(15, 0));
    code = sys_exec(dk_path(2, RUN_NAME));
    rd_top = top;
    /* the devices as they were: it may have changed any */
    SOUND_VOL = 0;
#ifdef AUDIO_ON
    AUDIO_ON = 0;
#endif
    VGA_CSR = csr;
    k_init();
    keys_on();
    if (code < 0 && errno) {
        failed("RUN");
        dk_kill(2, RUN_NAME);
        return;
    }
#ifdef GPU_DCTL
    if (GPU_DCTL & GPU_BMP)     /* (what it drew, until a key, with the text over it) */
        GPU_DCTL |= GPU_TXT | GPU_TRN;
    else
        GPU_DCTL = GPU_TXT;
#endif
    line[0] = 0;
    add("EXIT CODE ");
    if (code < 0)
        add("-");
    add_number(code < 0 ? -(long)code : code);
    unsigned n = strlen(line);
    add(": A KEY FOR THE TEXT");
    message(line, UI_BAR);
    key();
    line[n] = 0;
#ifdef GPU_DCTL
    GPU_DCTL = GPU_TXT;
#endif
    dk_kill(2, RUN_NAME);
    message(line, UI_TEXT);
}
