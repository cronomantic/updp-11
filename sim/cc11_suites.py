"""cc11 on outside C test suites, on the ISA model (test "cc11_suites"; docs/cc11.md section 8).

    python sim/cc11_suites.py [SUITE...] [-v] [--write FILE] [--only NAME...]

The suites are not in the repository (their licences are not this one's): each
is fetched once, at a fixed commit, into sim/build/ext/ (git, from GitHub):

  ctest    c-testsuite (https://github.com/c-testsuite/c-testsuite): 220 small
           programs of C89 to C11, each with its expected output (the tests'
           licences in their .otags: scc, ...; the runner MIT).
  torture  GCC's torture tests (gcc/testsuite/gcc.c-torture/execute, GPL 3):
           1700 programs that abort() when the compiler is wrong.
  tcc      TinyCC's tests2 (LGPL 2.1): 130 programs with their expected output.

Each program is compiled by cc11 against picolibc (with printf of floating
point when it prints a double), linked with sim/picolibc_check.py's small
kernel and run on the ISA model: it passes when it exits with 0 and, when
the suite has one, prints the expected output.  What cannot be judged is set
apart: a program for an int of 32 bits or for x86 fails also with clang for the
MSP430 (int of 16 bits; sim/oracle16.py), and is "n/a"; a program that does
not fit in memory is "size".  What cc11 does not compile (GNU C it lacks: nested
functions, vectors, __int128...) is "cc11" and counted apart from the wrong
results ("FAIL").

The known results, with their reasons, are in sim/cc11_suites.txt; the test
fails on a FAIL or a HANG that is not there, and says which of them pass now
(-v: every result that is not a pass; --write: the results that are not, to
a file in that form, to update it).
"""
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

EXT = os.path.join(HERE, "build", "ext")
KNOWN = os.path.join(HERE, "cc11_suites.txt")

# name: (git URL, commit, the directory of the tests, the expected output's suffix)
SUITES = {
    "ctest": ("https://github.com/c-testsuite/c-testsuite",
              "5c7275656d751de0e68b2d340a95b5681858ed07", "tests/single-exec", ".c.expected"),
    "torture": ("https://github.com/gcc-mirror/gcc",
                "c3b85684ac06cb7705d54ab4d5f109538959b5ed",
                "gcc/testsuite/gcc.c-torture/execute", None),
    "tcc": ("https://github.com/TinyCC/tinycc",
            "79ba990875c3c316f8cd06672896063e38f40887", "tests/tests2", ".expect"),
}
MAX_STEPS = 40_000_000
FLOAT_FMT = re.compile(r'%[-+ #0-9.*]*l?[feEgGaA]')


def fetch(suite):
    """The suite's tests directory, fetched (sparse, at its commit) if not there."""
    url, commit, sub, _ = SUITES[suite]
    d = os.path.join(EXT, suite)
    tests = os.path.join(d, *sub.split("/"))
    stamp = os.path.join(d, ".commit")
    if os.path.isdir(tests) and os.path.isfile(stamp) and open(stamp).read().strip() == commit:
        return tests
    os.makedirs(d, exist_ok=True)
    git = lambda *a: subprocess.run(["git", "-C", d] + list(a), check=True,
                                    capture_output=True, text=True)
    if not os.path.isdir(os.path.join(d, ".git")):
        git("init", "-q")
        git("remote", "add", "origin", url)
    git("sparse-checkout", "set", "--no-cone", sub)
    git("fetch", "-q", "--depth", "1", "--filter=blob:none", "origin", commit)
    git("checkout", "-q", "FETCH_HEAD")
    open(stamp, "w").write(commit + "\n")
    return tests


def programs(suite, tests):
    names = sorted(f for f in os.listdir(tests) if f.endswith(".c"))
    if suite == "tcc":
        # (those with an expected output; the ones that test errors or tcc's own
        #  options, as its Makefile skips: those with a .expect only)
        names = [f for f in names if os.path.isfile(os.path.join(tests, f[:-2] + ".expect"))]
    return names


# (GCC's torture tests call abort, exit, memcpy... undeclared, as C89 let
#  them: C99 does not, and cc11 neither; their declarations, ahead of each)
TORTURE_H = """#include <stdlib.h>
#include <string.h>
#include <stdio.h>
"""


def compile_link(src, dd, rt, extra_inc, flt, flags=()):
    """src -> the words of a program for the ISA model, or (None, kind, why)."""
    import asm11
    import cc11_check
    import picolibc_check as pc
    name = os.path.splitext(os.path.basename(src))[0]
    s = os.path.join(dd, name + ".s")
    inc = sum([["-I", i] for i in list(extra_inc) + pc.INCLUDES], [])
    rc, err = pc.run([asm11.tool("cc11"), "-S"] + inc + list(flags) + ["-o", s, src])
    o = None
    if not rc:
        o, err = cc11_check.assemble(s, dd)
    if not o:
        # (the message: chibicc's last line, after the caret)
        return None, "cc11", " ".join((err or "?").split())
    name = os.path.splitext(os.path.basename(src))[0]
    b = os.path.join(dd, name + ".bin")
    sym = (["--defsym", "_vfprintf=___d_vfprintf", "--defsym", "_vfscanf=___d_vfscanf"]
           if flt else [])
    rc, err = pc.run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b] + sym +
                     [rt["crt0"], o, rt["kernel"], rt["libpico"], rt["libcc11"], rt["crtend"]])
    if rc:
        return None, "ld11", err.splitlines()[-1] if err else "?"
    data = open(b, "rb").read()
    if 0o1000 + len(data) > 0o160000 - 4096:
        return None, "size", f"{len(data)} bytes"
    return {0o1000 + i: data[i] | ((data[i + 1] if i + 1 < len(data) else 0) << 8)
            for i in range(0, len(data), 2)}, None, None


def oracle_ok(src, dd, expected):
    """Does clang for the MSP430 (int of 16 bits) pass it? (None: no oracle)"""
    import oracle16
    if not oracle16.available():
        return None
    # (lli calls the PC's C library: an int of 16 bits or a long of 32 given
    #  to printf's %d or %ld, a size_t of 16 bits to calloc or memcpy, are
    #  wrong there; programs that call it, but abort and exit, are not judged)
    text = open(src, encoding="latin-1").read()
    if re.search(r"\.\.\.|printf|scanf|va_list|alloc|\b(mem|str|wcs)[a-z]*\s*\(", text):
        return None
    ll, err = oracle16.compile_ir(src, dd, "-O0", ["-fno-builtin", "-D__uPDP11__"])
    if not ll:
        return False
    try:
        r = subprocess.run([oracle16.LLI, ll], capture_output=True, timeout=60)
    except subprocess.TimeoutExpired:
        return False
    return r.returncode == 0 and (expected is None or r.stdout.decode("latin-1") == expected)


def one(suite, tests, name, rt, d):
    import cc
    src = os.path.join(tests, name)
    dd = os.path.join(d, suite, name[:-2])
    os.makedirs(dd, exist_ok=True)
    exp_suffix = SUITES[suite][3]
    expected = None
    if exp_suffix:
        p = os.path.join(tests, name[:-2] + exp_suffix)
        expected = open(p, encoding="latin-1").read() if os.path.isfile(p) else ""
    text = open(src, encoding="latin-1").read()
    flags = []
    if suite == "torture":
        flags = ["-include", os.path.join(d, "torture.h")]
    words, kind, why = compile_link(src, dd, rt, [tests], bool(FLOAT_FMT.search(text)), flags)
    if words is None:
        if kind == "cc11" and oracle_ok(src, dd, expected) is False:
            return name, "n/a", "clang (MSP430) fails it too; cc11: " + why
        return name, kind, why
    code, out, steps = cc.run_model(words, max_steps=MAX_STEPS)
    norm = lambda t: [l.rstrip() for l in t.rstrip().splitlines()]   # (spaces at the ends)
    if code == 0 and (expected is None or norm(out) == norm(expected)):
        return name, "PASS", f"{steps} steps"
    if oracle_ok(src, dd, expected) is False:
        return name, "n/a", "clang (MSP430) fails it too"
    if code is None:
        return name, "HANG", f"{steps} steps"
    if code != 0:
        return name, "FAIL", f"exit {code}: " + " | ".join(out.strip().splitlines()[-3:])[-200:]
    w, g = expected.splitlines(), out.splitlines()
    k = next((i for i in range(max(len(w), len(g)))
              if i >= len(w) or i >= len(g) or w[i] != g[i]), 0)
    return name, "FAIL", (f"line {k + 1}: {g[k] if k < len(g) else '-'!r},"
                          f" expected {w[k] if k < len(w) else '-'!r}")


def known():
    """{(suite, name): (kind, reason)} from sim/cc11_suites.txt."""
    k = {}
    if os.path.isfile(KNOWN):
        for line in open(KNOWN, encoding="utf-8"):
            line = line.split("#", 1)[0].strip()
            if line:
                suite, name, kind, *why = line.split(None, 3)
                k[(suite, name)] = (kind, why[0] if why else "")
    return k


def check(d, suites=None, only=None, write=None):
    import picolibc_check as pc
    rt = pc.runtime(os.path.join(d, "rt"))
    open(os.path.join(d, "torture.h"), "w", newline="\n").write(TORTURE_H)
    kn = known()
    jobs = []
    for suite in suites or list(SUITES):
        try:
            tests = fetch(suite)
        except (subprocess.CalledProcessError, OSError) as e:
            print(f"{suite} could not be fetched ({e}): skipped")
            return None
        for name in programs(suite, tests):
            if not only or name[:-2] in only or name in only:
                jobs.append((suite, tests, name))
    with ThreadPoolExecutor(os.cpu_count() or 4) as ex:
        res = list(ex.map(lambda j: (j[0],) + one(j[0], j[1], j[2], rt, d), jobs))
    bad, fixed, count = [], [], {}
    for suite, name, kind, why in res:
        count.setdefault(suite, {}).setdefault(kind, 0)
        count[suite][kind] += 1
        was = kn.get((suite, name), ("PASS", ""))[0]
        if kind in ("FAIL", "HANG") and was not in ("FAIL", "HANG"):
            bad.append((suite, name, kind, why))
        elif kind == "PASS" and was != "PASS":
            fixed.append((suite, name, was))
        if kind != "PASS" and ((kind in ("FAIL", "HANG") and was not in ("FAIL", "HANG"))
                               or "-v" in sys.argv):
            print(f"{kind:5} {suite} {name}: {why}"[:300])
    for suite, name, was in fixed:
        print(f"NOW OK {suite} {name} (known as {was}: sim/cc11_suites.txt)")
    for suite, c in count.items():
        print(f"{suite}: " + ", ".join(f"{v} {k}" for k, v in sorted(c.items(), key=lambda x: -x[1])))
    if write:
        with open(write, "w", encoding="utf-8", newline="\n") as f:
            for suite, name, kind, why in sorted(res):
                if kind != "PASS":
                    f.write(f"{suite} {name} {kind} {why}"[:200].replace("\n", " ") + "\n")
    print(("PASS" if not bad else "FAIL") + f": cc11 on the C suites ({len(res)} programs;"
          f" {len(bad)} new failures)")
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    only = a[a.index("--only") + 1:] if "--only" in a else None
    a = a[:a.index("--only")] if "--only" in a else a
    write = a[a.index("--write") + 1] if "--write" in a else None
    suites = [s for s in a if s in SUITES]
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11_suites"), suites, only, write) else 1)
