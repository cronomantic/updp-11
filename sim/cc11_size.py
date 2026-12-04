"""The size of cc11's code against GCC pdp11 -Os (docs/cc11.md section 4).

    python sim/cc11_size.py [-O0] [file.c...]

Compiles each C source (by default those of the C library: sw/cc11/libc and
printf, stdlib, strings of sw/c/lib) with cc11 (-S, as11) and with GCC pdp11
-Os (if it is installed, tools/cc.py), and prints the bytes of text and data of
each and the total. A measurement, not a test: it fails only if cc11 or as11
does.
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


def cc11_size(src, d, opt):
    """text + data bytes of src through cc11 and as11 (from as11's listing)."""
    import asm11
    name = os.path.splitext(os.path.basename(src))[0]
    s = os.path.join(d, name + ".s")
    r = subprocess.run([asm11.tool("cc11"), "-S"] + opt + sum([["-I", i] for i in INCLUDE], []) +
                       ["-o", s, src], capture_output=True, text=True, encoding="utf-8", errors="replace")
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


def main(argv):
    opt = [a for a in argv if a.startswith("-O")]
    srcs = [a for a in argv if not a.startswith("-")] or DEFAULT
    with tempfile.TemporaryDirectory() as d:
        print("%-12s %7s %7s %6s" % ("source", "cc11", "gcc-Os", "ratio"))
        tc = tg = 0
        for src in srcs:
            c = cc11_size(src, d, opt)
            g = gcc_size(src, d)
            tc += c
            tg += g or 0
            print("%-12s %7d %7s %6s" % (os.path.basename(src)[:12], c, g if g else "-",
                                          "%.2f" % (c / g) if g else "-"))
        print("%-12s %7d %7s %6s" % ("total", tc, tg or "-", "%.2f" % (tc / tg) if tg else "-"))


if __name__ == "__main__":
    main(sys.argv[1:])
