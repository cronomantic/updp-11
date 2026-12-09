"""The size of cc11's code against GCC pdp11 -Os (docs/cc11.md section 4).

    python sim/cc11_size.py [-O0] [--games] [--pico] [--all] [file.c...]

Compiles each C source (by default those of the C library: sw/cc11/libc and
printf, stdlib, strings of sw/c/lib) with cc11 (-S, as11) and with GCC pdp11
-Os (if it is installed, tools/cc.py), and prints the bytes of text and data of
each and the total. --games measures the sources of the games of sw/games
(their art.h from build/games/<game>/: built first if it is not there),
--pico a sample of picolibc's (as tools/picolibc.py compiles them), --all the
three sets; those two with cc11 only. A measurement, not a test: it fails only
if cc11 or as11 does.
"""
import glob
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))

INCLUDE = [os.path.join(ROOT, "toolchain", "src", "cc11", "include"),
           os.path.join(ROOT, "sw", "cc11", "include"), os.path.join(ROOT, "sw", "socs", "tang20k")]
DEFAULT = sorted(glob.glob(os.path.join(ROOT, "sw", "cc11", "libc", "*.c"))) + \
    [os.path.join(ROOT, "sw", "c", "lib", f) for f in ("printf.c", "stdlib.c", "strings.c")]

GAMES = ["crosstide", "deepkeep", "gemfall", "salvo", "stardrift"]
GAMES_COMMON = os.path.join(ROOT, "sw", "games", "common")

# picolibc: what most programs bring (printf, scanf, strtol, malloc, qsort,
# the time) and some of its arithmetic on longs and long longs
PICO_SAMPLE = ["libc/stdio/vfprintf.c", "libc/stdio/vfscanf.c", "libc/stdio/strtol.c",
               "libc/stdio/strtoll.c", "libc/stdio/dtoa_ryu.c", "libc/stdio/atod_ryu.c",
               "libc/stdlib/malloc.c", "libc/stdlib/getopt.c", "libc/search/qsort.c",
               "libc/posix/fnmatch.c", "libc/time/mktime.c", "libc/time/gmtime_r.c",
               "libc/string/memcpy.c"]


def games_sources():
    """(source, flags) of every game: its own sources and the common library."""
    out = []
    for g in GAMES:
        gd = os.path.join(ROOT, "sw", "games", g)
        bd = os.path.join(ROOT, "build", "games", g)
        if not os.path.exists(os.path.join(bd, "art.h")):
            subprocess.run([sys.executable, os.path.join(gd, "build.py")], capture_output=True)
        board = "tang20k" if g == "stardrift" else "xyloni"
        flags = ["--board", board, "-I", bd, "-I", gd, "-I", GAMES_COMMON]
        out += [(s, flags) for s in sorted(glob.glob(os.path.join(gd, "*.c")))]
    flags = ["--board", "xyloni", "-I", GAMES_COMMON]
    out.append((os.path.join(GAMES_COMMON, "textgame.c"), flags))
    return out


def pico_sources():
    """(source, flags) of the sample of picolibc."""
    import picolibc
    flags = picolibc.DEFINES + sum([["-I", i] for i in picolibc.INCLUDES], [])
    return [(os.path.join(picolibc.PICO, *s.split("/")), flags) for s in PICO_SAMPLE]


def cc11_size(src, d, opt, flags=None):
    """text + data bytes of src through cc11 and as11 (from as11's listing)."""
    import asm11
    name = os.path.splitext(os.path.basename(src))[0]
    name = os.path.basename(os.path.dirname(src)) + "_" + name
    s = os.path.join(d, name + ".s")
    if flags is None:
        flags = sum([["-I", i] for i in INCLUDE], [])
    r = subprocess.run([asm11.tool("cc11"), "-S"] + opt + flags + ["-o", s, src],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        raise SystemExit(f"cc11 {src}:\n{r.stderr.strip()}")
    lst = os.path.join(d, name + ".lst")
    r = subprocess.run([asm11.tool("as11"), "-o", os.path.join(d, name + ".o"), "-l", lst, s],
                       capture_output=True, text=True)
    if r.returncode:
        raise SystemExit(f"as11 {s}:\n{r.stderr.strip()}")
    t = open(lst, encoding="utf-8", errors="replace").read()
    return sum(int(m.group(1), 16) for m in
               re.finditer(r"^\s+(?:text|data)\s+\d+ \(([0-9A-F]+)\) bytes", t, re.M))


def gcc_size(src, d):
    """text + data bytes of src through GCC pdp11 -Os, or None."""
    try:
        import cc
        o = os.path.join(d, os.path.splitext(os.path.basename(src))[0] + ".g.o")
        args = [cc.tool("gcc"), "-Os", "-msoft-float", "-m45", "-w", "-std=gnu11", "-fno-builtin",
                "-ffreestanding", "-D__CC11__"] + sum([["-I", cc.tpath(i)] for i in INCLUDE[1:]], [])
        if cc.run_tool(args + ["-c", "-o", cc.tpath(o), cc.tpath(src)], check=False).returncode:
            return None
        f = cc.run_tool([cc.tool("size"), cc.tpath(o)]).stdout.splitlines()[1].split()
        return int(f[0]) + int(f[1])
    except Exception:
        return None


def measure(title, srcs, d, opt, gcc):
    """Print the size of each source and the total; return the total of cc11."""
    print(title)
    print("%-20s %7s %7s %6s" % ("source", "cc11", "gcc-Os", "ratio"))
    tc = tg = 0
    for src, flags in srcs:
        c = cc11_size(src, d, opt, flags)
        g = gcc_size(src, d) if gcc else None
        tc += c
        tg += g or 0
        name = os.path.basename(os.path.dirname(src)) + "/" + os.path.basename(src)
        print("%-20s %7d %7s %6s" % (name[-20:], c, g if g else "-",
                                     "%.2f" % (c / g) if g else "-"))
    print("%-20s %7d %7s %6s" % ("total", tc, tg or "-", "%.2f" % (tc / tg) if tg else "-"))
    print()
    return tc


def main(argv):
    opt = [a for a in argv if a.startswith("-O")]
    files = [a for a in argv if not a.startswith("-")]
    games, pico = "--games" in argv or "--all" in argv, "--pico" in argv or "--all" in argv
    with tempfile.TemporaryDirectory() as d:
        if files or "--all" in argv or not (games or pico):
            measure("C library" if not files else "sources",
                    [(f, None) for f in files or DEFAULT], d, opt, True)
        if games:
            measure("games (sw/games)", games_sources(), d, opt, False)
        if pico:
            measure("picolibc (a sample)", pico_sources(), d, opt, False)


if __name__ == "__main__":
    main(sys.argv[1:])
