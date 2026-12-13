"""C programs as executables (test "cc11px"): cc11's driver, run-time and C
library (docs/cc11.md sections 5 and 6) in the emulator, on the Tang Nano 9K and
the Tang Nano 20K.

  - CTEST (below), with --exec: the C library checks itself (malloc, setjmp,
    files on the RAM disk and their errors, unlink on the flash deleting that
    file and not another, libsys from C, floating point, sprintf) and prints
    "CTEST PASS 0" (then waits for Enter);
  - from the BASIC: RUN "SD:CEXIT" exits with 42 leaving a file open: EXITCODE
    is 42 and exit() closed the file (DIR shows it, 10 bytes); RUN "SD:CTRAP",
    a bus error: its message, and the exit code 255; RUN "SD:CPAGE5", its
    initialized data in page 5 still there after libsys used the RAM disk
    (page 5 back on the program's frame, not the BASIC's): the exit code 5;
  - BANKS, a program in banks (cc11 --bank: ld11's bank calls), with --exec:
    calls from bank to bank, recursion through two banks, a pointer to a static
    function of a bank, qsort (resident) calling a function of a bank, the C
    flag kept on the way back from an assembler routine in a bank; it prints
    "BANKS PASS 0";
  - the examples of sw/cc11/examples build (graphics on the 20K, with its GPU)
    and hello prints what it should.

  python sim/cc11px_check.py [BOARD...]
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

EXAMPLES = os.path.join(ROOT, "sw", "cc11", "examples")

CTEST = r"""/* ctest.c - cc11's C library checks itself (sim/cc11px_check.py) */
#include <errno.h>
#include <fcntl.h>
#include <libsys.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %d: %s\n", __LINE__, #c); fails++; } } while (0)

static jmp_buf jb;
static void jump(int v) { longjmp(jb, v); }

int main(void)
{
    char *a = malloc(100), *b = malloc(200);
    CHECK(a && b && a != b);
    strcpy(a, "abc");
    free(a);
    a = malloc(50);
    CHECK(a != 0);
    char *c = realloc(b, 400);
    CHECK(c != 0);
    int *z = calloc(10, sizeof(int));
    CHECK(z && z[9] == 0);
    errno = 0;
    CHECK(malloc(60000) == 0 && errno == ENOMEM);

    volatile int n = 0;
    if (setjmp(jb) == 0) {                      /* (as C allows it: in a condition) */
        n = 1;
        jump(5);
        n = 2;
    } else {
        n += 10;
    }
    CHECK(n == 11);

    FILE *f = fopen("RAM:CTEST", "w");
    CHECK(f != 0);
    CHECK(fopen("RAM:OTHER", "w") == 0 && errno == EMFILE);
    for (int i = 0; i < 100; i++)
        fprintf(f, "%d,", i);
    CHECK(fclose(f) == 0);
    f = fopen("RAM:CTEST", "r");
    CHECK(f != 0);
    char buf[400];
    size_t k = fread(buf, 1, sizeof(buf), f);
    buf[k] = 0;
    CHECK(k == 290 && !strncmp(buf, "0,1,2,", 6) && !strcmp(buf + 287, "99,") && feof(f));
    CHECK(fclose(f) == 0);
    int fd = open("RAM:CTEST", O_RDONLY);
    CHECK(fd == 3);
    CHECK(read(fd, buf, 4) == 4 && !memcmp(buf, "0,1,", 4));
    CHECK(lseek(fd, 0, SEEK_CUR) == 4);
    CHECK(close(fd) == 0);
    CHECK(unlink("RAM:CTEST") == 0);
    CHECK(fopen("RAM:CTEST", "r") == 0 && errno == ENOENT);
    CHECK(fopen("RAM:WAY TOO LONG A NAME", "w") == 0 && errno == ENAMETOOLONG);
    CHECK(fopen("RAM:X", "a") == 0 && errno == EINVAL);
    CHECK(read(3, buf, 1) == -1 && errno == EBADF);

    /* the flash (no device: the default): unlink deletes that file, not another */
    f = fopen("UNL1", "w");
    CHECK(f && fputs("one", f) >= 0 && fclose(f) == 0);
    f = fopen("UNL2", "w");
    CHECK(f && fputs("two", f) >= 0 && fclose(f) == 0);
    CHECK(unlink("UNL2") == 0 && fopen("UNL2", "r") == 0 && errno == ENOENT);
    f = fopen("UNL1", "r");
    CHECK(f && fgets(buf, 8, f) && !strcmp(buf, "one"));
    if (f)
        fclose(f);
    CHECK(unlink("UNL1") == 0 && fopen("UNL1", "r") == 0);

    CHECK(k_key() == -1);
    CHECK(xm_bank(999) == -1 && errno == EINVAL);
    CHECK(xm_bank(-1) == 0);

    double d = 0;
    for (int i = 1; i <= 10; i++)
        d += 1.0 / i;
    CHECK((long)(d * 1e6) == 2928968);
    float g = 3.0f;
    CHECK(g * g == 9.0f && (int)(g / 2) == 1);

    CHECK(strtol("-12345", 0, 10) == -12345);
    sprintf(buf, "%5d|%-4x|%lo", 42, 255, 8L);
    CHECK(!strcmp(buf, "   42|ff  |10"));

    printf("CTEST %s %d\n", fails ? "FAIL" : "PASS", fails);
    getchar();
    return fails;
}
"""

CEXIT = """/* cexit.c: exit() with a file open (sim/cc11px_check.py) */
#include <stdio.h>
#include <stdlib.h>

int main(void)
{
    FILE *f = fopen("RAM:LEFT", "w");
    fputs("still here", f);
    exit(42);
}
"""

CTRAP = """/* ctrap.c: a bus error (sim/cc11px_check.py) */
int main(void)
{
    volatile int *p = (int *)1;
    return *p;
}
"""

CPAGE5 = """/* cpage5.c: initialized data in page 5 (120000 up), run from the BASIC
 * (its frames are not the BASIC's): libsys's start and the RAM disk put page 5
 * back on the program's frame (sim/cc11px_check.py). Exit code 5 if right. */
#include <stdio.h>

struct { char pad[27000]; int tail[4]; } s = { { 1 }, { 11, 22, 33, 44 } };

int main(void)
{
    FILE *f = fopen("RAM:P5", "w");
    if (f) {
        fputs("x", f);
        fclose(f);
    }
    remove("RAM:P5");
    if ((unsigned)&s.tail[0] < 0120000u)
        return 7;                               /* (the test itself is wrong) */
    return s.tail[0] == 11 && s.tail[3] == 44 ? 5 : 6;
}
"""

BMAIN = r"""/* bmain.c: a program in banks (sim/cc11px_check.py) */
#include <stdio.h>
#include <stdlib.h>

int a1(int);
int fib_a(int);
int (*get_fp(void))(int);
int cmp_b(const void *, const void *);
int testc(void);

static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %d\n", __LINE__); fails++; } } while (0)

int main(void)
{
    CHECK(a1(5) == 5 * 3 + 7);
    CHECK(fib_a(15) == 610);
    int (*f)(int) = get_fp();
    CHECK(f(7) == 49);
    int v[5] = {5, 3, 9, 1, 4};
    qsort(v, 5, sizeof v[0], cmp_b);
    CHECK(v[0] == 1 && v[1] == 3 && v[4] == 9);
    CHECK(testc() == 1);
    printf("BANKS %s %d\n", fails ? "FAIL" : "PASS", fails);
    getchar();
    return 0;
}
"""

BANK1 = """/* bank1.c: bank 1 (sim/cc11px_check.py) */
int b1(int);
int fib_b(int);
int a1(int x) { return b1(x) + 7; }
int fib_a(int n) { return n < 2 ? n : fib_b(n - 1) + fib_b(n - 2); }
"""

BANK2 = """/* bank2.c: bank 2 (sim/cc11px_check.py) */
int fib_a(int);
int b1(int x) { return x * 3; }
int fib_b(int n) { return n < 2 ? n : fib_a(n - 1) + fib_a(n - 2); }
static int sq(int x) { return x * x; }
int (*get_fp(void))(int) { return sq; }
int cmp_b(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
"""

BCARRY = """; bcarry.s: bank 3, a routine that answers in the C flag (sim/cc11px_check.py)
        .case
        .text
        .globl  _setc
_setc:  mov     #1, r0
        sec
        rts     pc
"""

BTESTC = """; btestc.s: resident, the C flag back through a bank call (sim/cc11px_check.py)
        .case
        .text
        .globl  _testc, _setc
_testc: clc
        jsr     pc, _setc
        bcs     1$
        clr     r0
        rts     pc
1$:     mov     #1, r0
        rts     pc
"""

HELLO = ["Hello from C on the uPDP-11", "1 squared: 1 (1 octal, 1 hex)",
         "5 squared: 25 (31 octal, 19 hex)", "123456789 / 1000 = 123456, rest 789",
         "sqrt(2) is about 1414213/1000000", "Press Enter"]


def cc11(board, out, srcs, needs=None):
    import asm11
    cmd = [asm11.tool("cc11"), "--board", board, "-o", out] + (["--needs", needs] if needs else []) + srcs
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        raise RuntimeError(f"cc11 {' '.join(os.path.basename(s) for s in srcs)}: {r.stderr.strip()}")
    return out


def emulate(board, d, extra, keys=(), seconds=6):
    """The board's emulator with extra options; keys: lines to type, each after
    the one before has run (a program's k_init empties the keyboard's buffer:
    what was typed meanwhile would be lost)."""
    import emu
    exe = emu.build(quiet=True)
    path = emu.machine_path(board)
    args = emu.prepare(path, os.path.join(d, "machine"), sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(seconds), "--screen"]
                       + (["--ps2", " P P P P P P P P P P ".join(emu.keys_to_ps2(k) for k in keys)]
                          if keys else []) + extra + [path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=600)
    return r, [x.rstrip() for x in r.stdout.splitlines()]


def missing(lines, want):
    """The first of want (in order; "^" a start of line) not on the screen, or None."""
    pos = 0
    for e in want:
        k = next((i for i in range(pos, len(lines))
                  if (lines[i].startswith(e[1:]) if e[0] == "^" else lines[i] == e)), None)
        if k is None:
            return e
        pos = k + 1
    return None


def check_board(board, d):
    import images
    import sdcard
    os.makedirs(d, exist_ok=True)
    images.build(board)                         # (with cc11's run-time)
    bad = []

    def src(name, text):
        p = os.path.join(d, name)
        open(p, "w", encoding="utf-8", newline="\n").write(text)
        return p

    try:
        ctest = cc11(board, os.path.join(d, "ctest.px"), [src("ctest.c", CTEST)])
        cexit = cc11(board, os.path.join(d, "cexit.px"), [src("cexit.c", CEXIT)])
        ctrap = cc11(board, os.path.join(d, "ctrap.px"), [src("ctrap.c", CTRAP)])
        cpage5 = cc11(board, os.path.join(d, "cpage5.px"), [src("cpage5.c", CPAGE5)])
        banks = cc11(board, os.path.join(d, "banks.px"),
                     [src("bmain.c", BMAIN), src("btestc.s", BTESTC), "--bank", "1",
                      src("bank1.c", BANK1), "--bank", "2", src("bank2.c", BANK2), "--bank", "3",
                      src("bcarry.s", BCARRY)])
        ex = {}
        for e in sorted(os.listdir(EXAMPLES)):
            if not e.endswith(".c") or (e == "graphics.c" and board != "tang20k"):
                continue
            ex[e[:-2]] = cc11(board, os.path.join(d, e[:-2] + ".px"), [os.path.join(EXAMPLES, e)],
                              "gpu" if e == "graphics.c" else None)
    except RuntimeError as e:
        print(f"FAIL  cc11px {board}: {e}")
        return False

    r, lines = emulate(board, d, ["--exec", ctest])
    if "CTEST PASS 0" not in lines:
        bad.append("CTEST:\n    " + "\n    ".join(x for x in lines if x.strip()) + r.stderr[-300:])

    r, lines = emulate(board, d, ["--exec", banks])
    if "BANKS PASS 0" not in lines:
        bad.append("BANKS:\n    " + "\n    ".join(x for x in lines if x.strip()) + r.stderr[-300:])

    r, lines = emulate(board, d, ["--exec", ex["hello"]])
    m = missing(lines, HELLO)
    if m:
        bad.append(f"hello: missing {m!r}:\n    " + "\n    ".join(x for x in lines if x.strip()))

    img = os.path.join(d, "card.img")
    if os.path.exists(img):
        os.remove(img)
    for s in (["create", img, "8"], [img, "put", cexit, "CEXIT"], [img, "put", ctrap, "CTRAP"],
              [img, "put", cpage5, "CPAGE5"]):
        if sdcard.main(s):
            bad.append(f"sdcard {' '.join(s[1:])}")
    keys = ('RUN "SD:CEXIT":A=EXITCODE:RUN "SD:CTRAP":B=EXITCODE\n',   # (80 at most)
            'RUN "SD:CPAGE5":PRINT "CODES";A;B;EXITCODE\n',
            'DIR "RAM:"\n')                     # (the BASIC clears the screen after a RUN)
    r, lines = emulate(board, d, ["--sd", img], keys, seconds=14)
    m = missing(lines, ["CODES 42  255  5", '^"LEFT"'])
    if m or not any(x.startswith('"LEFT"') and x.endswith("10 DATA") for x in lines):
        bad.append(f"exit codes: missing {m or 'LEFT, 10 bytes'!r}:\n    " +
                   "\n    ".join(x for x in lines if x.strip()))

    for b in bad:
        print(f"FAIL  cc11px {board}: {b}")
    if not bad:
        print(f"ok    cc11px {board}: the C library, banks, exit codes, a trap; examples "
              f"{', '.join(f'{k} {os.path.getsize(v)} bytes' for k, v in ex.items())}")
    return not bad


def check(d, boards=("tang9k", "tang20k")):
    ok = all([check_board(b, os.path.join(d, b)) for b in boards])
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11px"), sys.argv[1:] or ("tang9k", "tang20k")) else 1)
