"""picolibc built by cc11 on the ISA model (test "picolibc"; docs/cc11.md section 8).

Eighteen of picolibc's own tests (sw/cc11/picolibc/test: those that passed in
the evaluation with GCC pdp11, 2026-12-04, but test-regex, which does not fit,
and test-strftime, which needs an environment) and the evaluation's common test
(sim/picolibc_functest.c: printf and scanf of integers, strtol, strings,
qsort, malloc, setjmp, files), each compiled by cc11 against picolibc's
headers, linked with build/cc11/picolibc/libpico.a (tools/picolibc.py),
libcc11 and a small kernel (KERNEL below: the DL11 console, files in memory,
sbrk, the exit as HALT), and run on the ISA model: each must exit with 0, as
it did with GCC.

  python sim/picolibc_check.py [test...]      (a name: qsort, test-fopen...)
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

PICO = os.path.join(ROOT, "sw", "cc11", "picolibc")
TESTDIR = os.path.join(PICO, "test")
TESTS = ["libc-testsuite/qsort.c", "libc-testsuite/string.c", "libc-testsuite/strtol.c",
         "libc-testsuite/basename.c", "libc-testsuite/dirname.c", "libc-testsuite/fnmatch.c",
         "test-stdio/test-fopen.c", "test-stdio/test-fgetc.c", "test-stdio/test-fgets-eof.c",
         "test-stdio/test-ungetc.c", "test-stdio/test-ungetc-ftell.c", "test-stdio/test-put.c",
         "test-stdio/test-setvbuf.c", "test-stdio/test-fflush.c", "test-stdlib/test-atexit.c",
         "test-setjmp.c", "test-getopt.c", "test-timegm.c"]
# (test-regex.c passed with GCC but does not fit with cc11: 72 KB of program,
# 45 KB with GCC, picolibc's regcomp and regexec are big; test-strftime.c
# sets TZ with putenv, and this machine has no environment)
FUNCTEST = os.path.join(HERE, "picolibc_functest.c")
INCLUDES = [PICO, os.path.join(PICO, "libc", "include"),
            os.path.join(ROOT, "toolchain", "src", "cc11", "include")]

# The start: SP, the constructors (picolibc's __libc_init_array), main, exit;
# _exit is HALT with the code in R0. The tables of constructors and
# destructors between labels, as sw/cc11/crt0.s has them.
CRT0 = """; the start of a picolibc test on the ISA model (sim/picolibc_check.py)
        .case
        .data
        .bss
        .psect  initarr, data
        .globl  ___bothinit_array_start, ___bothinit_array_end
        .globl  ___fini_array_start, ___fini_array_end
___bothinit_array_start:
        .psect  initend, data
___bothinit_array_end:
        .psect  finiarr, data
___fini_array_start:
        .psect  finiend, data
___fini_array_end:
        .text
        .globl  _main, _exit, __exit, ___libc_init_array
start:  mov     #160000,sp
        jsr     pc,___libc_init_array
        clr     -(sp)
        clr     -(sp)
        jsr     pc,_main
        mov     r0,-(sp)
        jsr     pc,_exit
__exit: mov     2(sp),r0
1$:     halt
        br      1$

; setjmp and longjmp as sw/cc11/libc/sys.s has them (R2-R5, SP, the return)
        .globl  _setjmp, _longjmp
_setjmp: mov    2(sp),r0
        mov     r2,(r0)+
        mov     r3,(r0)+
        mov     r4,(r0)+
        mov     r5,(r0)+
        mov     sp,(r0)+
        mov     (sp),(r0)
        clr     r0
        rts     pc
_longjmp: mov   2(sp),r1
        mov     4(sp),r0
        bne     2$
        inc     r0
2$:     mov     (r1)+,r2
        mov     (r1)+,r3
        mov     (r1)+,r4
        mov     (r1)+,r5
        mov     (r1)+,sp
        mov     (r1),(sp)
        rts     pc
        .end    start
"""
CRTEND = """; the end of a picolibc test: the heap starts at __end
        .case
        .psect  zz_end, bss
        .globl  __end
__end:
"""

# What picolibc asks of the system, for the tests: the console on the DL11,
# four files of 1 KB in memory, sbrk up to 512 bytes below the stack
KERNEL = r"""/* kernel.c - picolibc's system for its tests on the ISA model
   (sim/picolibc_check.py writes it) */
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <unistd.h>

#define XCSR (*(volatile unsigned *)0177564)
#define XBUF (*(volatile unsigned *)0177566)
#define RCSR (*(volatile unsigned *)0177560)
#define RBUF (*(volatile unsigned *)0177562)

#define NFILES 4
#define FSIZE 1024
#define NFDS 10
static struct { char name[40]; unsigned char data[FSIZE]; unsigned len; int used; } fs[NFILES];
static struct { int f; unsigned pos; int flags; int used; } fds[NFDS];

static int k_find(const char *name)
{
    for (int i = 0; i < NFILES; i++) {
        const char *a = fs[i].name, *b = name;
        while (*a && *a == *b)
            a++, b++;
        if (fs[i].used && *a == *b)
            return i;
    }
    return -1;
}

int open(const char *path, int flags, ...)
{
    int f = k_find(path);
    if (f < 0) {
        if (!(flags & O_CREAT)) {
            errno = ENOENT;
            return -1;
        }
        for (f = 0; f < NFILES && fs[f].used; f++)
            ;
        if (f == NFILES) {
            errno = ENOSPC;
            return -1;
        }
        fs[f].used = 1;
        fs[f].len = 0;
        int i = 0;
        for (; path[i] && i < (int)sizeof fs[f].name - 1; i++)
            fs[f].name[i] = path[i];
        fs[f].name[i] = 0;
    }
    if (flags & O_TRUNC)
        fs[f].len = 0;
    for (int d = 3; d < NFDS; d++)
        if (!fds[d].used) {
            fds[d].used = 1;
            fds[d].f = f;
            fds[d].pos = 0;
            fds[d].flags = flags;
            return d;
        }
    errno = EMFILE;
    return -1;
}

int close(int d)
{
    if (d < 0 || d >= NFDS || (d >= 3 && !fds[d].used)) {
        errno = EBADF;
        return -1;
    }
    if (d >= 3)
        fds[d].used = 0;
    return 0;
}

ssize_t write(int d, const void *buf, size_t n)
{
    const unsigned char *b = buf;
    if (d == 1 || d == 2) {
        for (size_t i = 0; i < n; i++) {
            while (!(XCSR & 0200))
                ;
            XBUF = b[i];
        }
        return (ssize_t)n;
    }
    if (d < 3 || d >= NFDS || !fds[d].used || (fds[d].flags & O_ACCMODE) == O_RDONLY) {
        errno = EBADF;
        return -1;
    }
    int f = fds[d].f;
    if (fds[d].flags & O_APPEND)
        fds[d].pos = fs[f].len;
    for (size_t i = 0; i < n; i++) {
        if (fds[d].pos >= FSIZE) {
            errno = ENOSPC;
            return i ? (ssize_t)i : -1;
        }
        fs[f].data[fds[d].pos++] = b[i];
        if (fds[d].pos > fs[f].len)
            fs[f].len = fds[d].pos;
    }
    return (ssize_t)n;
}

ssize_t read(int d, void *buf, size_t n)
{
    unsigned char *b = buf;
    if (d == 0) {
        size_t i = 0;
        while (i < n && (RCSR & 0200)) {
            b[i++] = (unsigned char)RBUF;
            if (b[i - 1] == '\n')
                break;
        }
        return (ssize_t)i;
    }
    if (d < 3 || d >= NFDS || !fds[d].used || (fds[d].flags & O_ACCMODE) == O_WRONLY) {
        errno = EBADF;
        return -1;
    }
    int f = fds[d].f;
    size_t i = 0;
    while (i < n && fds[d].pos < fs[f].len)
        b[i++] = fs[f].data[fds[d].pos++];
    return (ssize_t)i;
}

off_t lseek(int d, off_t off, int whence)
{
    if (d < 3 || d >= NFDS || !fds[d].used) {
        errno = ESPIPE;
        return -1;
    }
    long base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? (long)fds[d].pos : (long)fs[fds[d].f].len;
    if (base + off < 0 || base + off > FSIZE) {
        errno = EINVAL;
        return -1;
    }
    fds[d].pos = (unsigned)(base + off);
    return base + off;
}

int unlink(const char *path)
{
    int f = k_find(path);
    if (f < 0) {
        errno = ENOENT;
        return -1;
    }
    fs[f].used = 0;
    return 0;
}

int isatty(int d)
{
    return d >= 0 && d <= 2;
}

/* no environment, as sw/cc11/libc/syscalls.c */
char *getenv(const char *name)
{
    (void)name;
    return NULL;
}

int setenv(const char *name, const char *value, int overwrite)
{
    (void)name;
    (void)value;
    (void)overwrite;
    errno = ENOMEM;
    return -1;
}

int unsetenv(const char *name)
{
    (void)name;
    return 0;
}

int putenv(char *string)
{
    (void)string;
    errno = ENOMEM;
    return -1;
}

extern char __end[] __asm__("__end");
static char *brk = __end;

void *sbrk(ptrdiff_t n)
{
    char here;
    char *p = brk;
    if (n >= 0 && (unsigned long)(unsigned)p + (unsigned)n + 512 > (unsigned)&here) {
        errno = ENOMEM;
        return (void *)-1;
    }
    brk += n;
    return p;
}
"""


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    return r.returncode, (r.stderr or r.stdout).strip()


def runtime(d):
    """crt0, crtend and the kernel as objects, libcc11.a and libpico.a."""
    import asm11
    import cc11_check
    import picolibc
    os.makedirs(d, exist_ok=True)
    objs = {}
    for name, text in (("crt0", CRT0), ("crtend", CRTEND)):
        s = os.path.join(d, name + ".s")
        open(s, "w", newline="\n").write(text)
        o, err = cc11_check.assemble(s, d)
        if not o:
            raise SystemExit(f"FAIL: picolibc: as11 {name}: {err}")
        objs[name] = o
    k = os.path.join(d, "kernel.c")
    open(k, "w", newline="\n").write(KERNEL)
    o, err = compile_c(k, d)
    if not o:
        raise SystemExit(f"FAIL: picolibc: the kernel: {err}")
    objs["kernel"] = o
    objs["libcc11"] = cc11_check.build_libcc11(os.path.join(d, "libcc11"))
    try:
        objs["libpico"] = picolibc.build()
    except picolibc.BuildError as e:
        raise SystemExit(f"FAIL: picolibc: {e}")
    return objs


def compile_c(src, d, extra=()):
    import asm11
    import cc11_check
    name = os.path.splitext(os.path.basename(src))[0]
    s = os.path.join(d, name + ".s")
    inc = sum([["-I", i] for i in list(extra) + INCLUDES], [])
    rc, err = run([asm11.tool("cc11"), "-S"] + inc + ["-o", s, src])
    if rc:
        return None, err.splitlines()[-1] if err else "?"
    return cc11_check.assemble(s, d)


def one(test, rt, d):
    import asm11
    import cc
    src = os.path.join(TESTDIR, *test.split("/")) if not os.path.isabs(test) else test
    name = os.path.splitext(test.replace("/", "_"))[0] if not os.path.isabs(test) else "functest"
    dd = os.path.join(d, name)
    os.makedirs(dd, exist_ok=True)
    o, err = compile_c(src, dd, [TESTDIR, os.path.dirname(src)])
    if not o:
        return name, "CC11", err
    b = os.path.join(dd, name + ".bin")
    rc, err = run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b, "-M", b[:-4] + ".map",
                   rt["crt0"], o, rt["kernel"], rt["libpico"], rt["libcc11"], rt["crtend"]])
    if rc:
        return name, "LD11", err.splitlines()[-1]
    data = open(b, "rb").read()
    if 0o1000 + len(data) > 0o160000 - 2048:
        return name, "SIZE", f"{len(data)} bytes: no room for its stack and heap (2 KB)"
    words = {0o1000 + i: data[i] | ((data[i + 1] if i + 1 < len(data) else 0) << 8)
             for i in range(0, len(data), 2)}
    code, out, steps = cc.run_model(words, max_steps=100_000_000)
    if code is None:
        return name, "HANG", f"{steps} steps, {len(data)} bytes"
    if code != 0:
        return name, "FAIL", f"exit {code}, {len(data)} bytes:\n    " + "\n    ".join(out.strip().splitlines()[-8:])
    return name, "PASS", f"{steps} instructions, {len(data)} bytes"


def check(d, names=None):
    rt = runtime(os.path.join(d, "rt"))
    tests = TESTS + [FUNCTEST]
    if names:
        tests = [t for t in tests if os.path.splitext(os.path.basename(t))[0] in names]
    with ThreadPoolExecutor(6) as ex:
        res = list(ex.map(lambda t: one(t, rt, d), tests))
    bad = 0
    for name, kind, info in res:
        print(f"{'ok   ' if kind == 'PASS' else kind:5} {name}: {info}".encode("ascii", "replace").decode())
        bad += kind != "PASS"
    print(("PASS" if not bad else "FAIL") + f": picolibc by cc11 ({len(res) - bad} of {len(res)} tests)")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "picolibc"), sys.argv[1:] or None) else 1)
