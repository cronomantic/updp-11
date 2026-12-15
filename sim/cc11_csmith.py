"""cc11 against an oracle on csmith's random programs (test "cc11_csmith"; docs/cc11.md section 8).

    python sim/cc11_csmith.py [N] [--seed S] [--keep]

csmith (https://github.com/csmith-project/csmith, BSD) is fetched at a fixed
commit into sim/build/ext/csmith and built there (cmake and a C++ compiler);
without them the test is skipped.  Its programs have no undefined behaviour
(the arithmetic through its safe_math), and print a CRC of every global at the
end: here through the DL11 (or putchar for clang's oracle) and without printf,
with csmith's runtime for the MSP430 (STANDALONE: its stdint of 16 bits) and a
platform_msp430.h of ours.  The options keep a program small and quick on the
ISA model: few functions, short arrays, no packed structures (#pragma pack, a
word at an odd address on the PDP-11), no bit-fields (csmith's are of an int
of 32 bits).

The comparison is cc11_diff's: GCC pdp11 at -O0 and -Os if it is installed,
else clang for the MSP430 at -O0 and -O2 (sim/oracle16.py), against cc11, -O0
and -Os; a program the oracle cannot run (too long for it) is set aside.  With
clang the programs have no unions: a long is the high word first on the PDP-11
and the low one on the MSP430, so writing a union's char and reading its long
gives each its own value (GCC pdp11 has cc11's order: the unions stay).  And a
program none of cc11's builds end in MAX_STEPS is set aside: csmith's are
sometimes long, and cc11 keeps the dead 64-bit arithmetic that GCC drops.
"""
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "tools"))

import cc11_diff  # noqa: E402

URL = "https://github.com/csmith-project/csmith"
COMMIT = "0cdc710315cfee9035e22ef4363ca479270d1934"
EXT = os.path.join(HERE, "build", "ext", "csmith")
# (no bit-fields: csmith gives a plain int fields of up to 32 bits, which an
#  int of 16 cannot hold)
OPTIONS = ["--no-packed-struct", "--no-bitfields", "--no-argc", "--max-funcs", "4", "--max-block-depth", "3",
           "--max-array-dim", "2", "--max-array-len-per-dim", "5", "--max-struct-fields", "5",
           "--max-expr-complexity", "6", "--quiet"]

PLATFORM = r"""/* csmith's platform for sim/cc11_csmith.py: the CRC on the DL11 (or putchar) */
#ifndef PLATFORM_MSP430_H
#define PLATFORM_MSP430_H
#ifdef __MSP430__
int putchar(int);
static void out_c(int c) { putchar(c); }
#else
static void out_c(int c)
{
    while (!(*(volatile unsigned *)0177564 & 0200))
        ;
    *(volatile unsigned *)0177566 = c;
}
#endif
static void platform_main_begin(void) { }
static void platform_main_end(uint32_t crc, int flag)
{
    int i;
    for (i = 28; i >= 0; i -= 4)
        out_c("0123456789abcdef"[(crc >> i) & 15]);
    out_c('\n');
}
#define printf(...)
#define fprintf(...)
#endif
"""
# (what csmith.h includes from the C library, for a freestanding program)
STUBS = {
    "math.h": "static double fabs(double x) { return x < 0 ? -x : x; }\n"
               "static float fabsf(float x) { return x < 0 ? -x : x; }\n",
    "assert.h": "#define assert(x) ((void)0)\n",
    "string.h": """#include <stddef.h>
static void *cs_memcpy(void *d, const void *s, size_t n)
{ char *p = d; const char *q = s; while (n--) *p++ = *q++; return d; }
static void *cs_memset(void *d, int c, size_t n)
{ char *p = d; while (n--) *p++ = c; return d; }
static int cs_strcmp(const char *a, const char *b)
{ while (*a && *a == *b) a++, b++; return (unsigned char)*a - (unsigned char)*b; }
#define memcpy cs_memcpy
#define memset cs_memset
#define strcmp cs_strcmp
""",
}


def build():
    """csmith's executable and the include directories, or None (no cmake, no C++)."""
    exe = os.path.join(EXT, "build", "src", "csmith")
    inc = os.path.join(EXT, "rt")
    stamp = os.path.join(EXT, ".commit")
    if not (os.path.isfile(exe) and os.path.isfile(stamp) and open(stamp).read().strip() == COMMIT):
        if not shutil.which("cmake") or not shutil.which("git"):
            return None
        os.makedirs(EXT, exist_ok=True)
        git = lambda *a: subprocess.run(["git", "-C", EXT] + list(a), check=True,
                                        capture_output=True, text=True)
        if not os.path.isdir(os.path.join(EXT, ".git")):
            git("init", "-q")
            git("remote", "add", "origin", URL)
        git("fetch", "-q", "--depth", "1", "origin", COMMIT)
        git("checkout", "-q", "FETCH_HEAD")
        b = os.path.join(EXT, "build")
        os.makedirs(b, exist_ok=True)
        for cmd in (["cmake", "..", "-DCMAKE_BUILD_TYPE=Release"],
                    ["cmake", "--build", ".", "--target", "csmith", "headers", "-j", "4"]):
            r = subprocess.run(cmd, cwd=b, capture_output=True, text=True)
            if r.returncode:
                print(r.stdout[-2000:], r.stderr[-2000:])
                return None
        open(stamp, "w").write(COMMIT + "\n")
    # (its runtime, our platform, the stubs; the safe_math headers cmake made)
    os.makedirs(os.path.join(inc, "stub"), exist_ok=True)
    rt = os.path.join(EXT, "runtime")
    for f in os.listdir(rt):
        if f.endswith(".h"):
            shutil.copy(os.path.join(rt, f), inc)
    for f in os.listdir(os.path.join(EXT, "build", "runtime")):
        if f.endswith(".h"):
            shutil.copy(os.path.join(EXT, "build", "runtime", f), inc)
    open(os.path.join(inc, "platform_msp430.h"), "w").write(PLATFORM)
    for name, text in STUBS.items():
        open(os.path.join(inc, "stub", name), "w").write(text)
    return exe, [os.path.join(inc, "stub"), inc]


class Gen:
    EXE = None
    OPTS = OPTIONS

    def __init__(self, seed):
        self.seed = seed

    def program(self):
        r = subprocess.run([self.EXE, "--seed", str(self.seed)] + self.OPTS,
                           capture_output=True, text=True)
        return r.stdout


def check(d, n=12, seed=1, keep=False):
    b = build()
    if not b:
        print("csmith could not be built (git, cmake, a C++ compiler): skipped")
        return None
    Gen.EXE, incs = b
    Gen.OPTS = OPTIONS + (["--no-unions"] if cc11_diff.oracle() == "clang" else [])
    cc11_diff.CFLAGS[:] = sum([["-I", i] for i in incs], []) + ["-DSTANDALONE", "-DMSP430"]
    cc11_diff.MAX_STEPS = 100_000_000
    cc11_diff.LONG_ASIDE = True         # (clang's builds run on the PC, GCC drops dead code)
    return cc11_diff.check(d, n, seed, keep, gen=Gen, what="csmith programs")


if __name__ == "__main__":
    a = sys.argv[1:]
    n = int(a[0]) if a and a[0].isdigit() else 12
    seed = int(a[a.index("--seed") + 1]) if "--seed" in a else 1
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11_csmith"), n, seed, "--keep" in a) else 1)
