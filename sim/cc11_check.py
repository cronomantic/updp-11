"""cc11 against chibicc's tests on the ISA model (test "cc11"; docs/cc11.md section 8).

Each toolchain/src/cc11/test/*.c is compiled by cc11 (-S), assembled by as11
with test/rt.c (also compiled by cc11: assert, a small printf, what the tests
take from test/common) and libcc11, linked by ld11 at 001000 after a small
start (SP, main, HALT) and run on the ISA model: a test passes when main
returns with no wrong value (assert prints each and counts it; the start ends
with HALT and R0 = that count).

Then the small library of sw/c through cc11 (swc): sw/c/lib as libc.a and
libcc11 as libcc11.a (as11, ar11), and sw/c/tests/*.c with the arithmetic that
sim/c_check.py generates, each to end with exit(0) on the ISA model.

  python sim/cc11_check.py [NAME...]     (all by default; swc: the library only)

The tests that need alloca or variable-length arrays are counted apart, as
"later"; those of threads (atomic, tls) are not run. libcc11 is built from
sw/cc11/libcc11 (its assembler, and its C if any) as libcc11.a.
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

SRC = os.path.join(ROOT, "toolchain", "src", "cc11")
TESTS = os.path.join(SRC, "test")
LIBCC11 = os.path.join(ROOT, "sw", "cc11", "libcc11")
CRT0 = """; the start of a test: SP, main, HALT with its result in R0
        .case
        .text
        .globl  _main, _rt_fails
start:  mov     #160000,sp
        jsr     pc,_main
        mov     _rt_fails,r0    ; (the wrong values assert saw)
        halt
        .end    start
"""
LATER = ("step 6b", "step 6c", "not supported yet")
# Not for this machine: threads
SKIP = {"atomic": "threads (pthread)", "tls": "thread-local variables and threads"}
# cc11's options for all of it: [] (optimized) or ["-O0"] (test cc11_o0)
OPT = []


def cc11(src, out, d):
    import asm11
    # (from cc11's directory, the source as test/x.c: __FILE__ as chibicc's tests expect it)
    rel = os.path.relpath(src, SRC).replace(os.sep, "/")
    r = subprocess.run([asm11.tool("cc11"), "-S"] + OPT + ["-I", os.path.join(SRC, "include"), "-I", TESTS,
                        "-I", SRC, "-o", os.path.abspath(out), rel], capture_output=True, text=True,
                       cwd=SRC, encoding="utf-8", errors="replace")
    return r.returncode, (r.stderr or r.stdout).strip()


def assemble(src, d):
    import asm11
    o = os.path.join(d, os.path.splitext(os.path.basename(src))[0] + ".o")
    r = subprocess.run([asm11.tool("as11"), "-o", o, "-l", o[:-2] + ".lst", src], capture_output=True, text=True)
    return o if r.returncode == 0 else None, r.stderr.strip()


def build_libcc11(d):
    """sw/cc11/libcc11 as d/libcc11.a: its assembler by as11, its C by cc11."""
    import asm11
    os.makedirs(d, exist_ok=True)
    objs = []
    for f in sorted(os.listdir(LIBCC11)):
        src = os.path.join(LIBCC11, f)
        if f.endswith(".c"):
            s = os.path.join(d, f[:-2] + ".s")
            r = subprocess.run([asm11.tool("cc11"), "-S"] + OPT + ["-I", os.path.join(SRC, "include"), "-o", s, src],
                               capture_output=True, text=True, encoding="utf-8", errors="replace")
            if r.returncode:
                raise SystemExit(f"FAIL: cc11: libcc11 {f}:\n{r.stderr.strip()}")
            src = s
        elif not f.endswith(".s"):
            continue
        o, err = assemble(src, d)
        if not o:
            raise SystemExit(f"FAIL: cc11: as11 libcc11 {f}:\n{err}")
        objs.append(o)
    lib = os.path.join(d, "libcc11.a")
    ok, err = archive(lib, objs)
    if not ok:
        raise SystemExit(f"FAIL: ar11 libcc11.a: {err}")
    return lib


def runtime(d):
    """crt0 and rt.c as objects, and libcc11.a, built once into d."""
    os.makedirs(d, exist_ok=True)
    crt0 = os.path.join(d, "crt0.s")
    open(crt0, "w", newline="\n").write(CRT0)
    objs = []
    rc, err = cc11(os.path.join(TESTS, "rt.c"), os.path.join(d, "rt.s"), d)
    if rc:
        raise SystemExit(f"FAIL: cc11: test/rt.c does not compile:\n{err}")
    for s in [crt0, os.path.join(d, "rt.s")]:
        o, err = assemble(s, d)
        if not o:
            raise SystemExit(f"FAIL: cc11: as11 {os.path.basename(s)}:\n{err}")
        objs.append(o)
    return objs + [build_libcc11(os.path.join(d, "libcc11"))]


def one(name, rt, d):
    import asm11
    import cc
    dd = os.path.join(d, name)
    os.makedirs(dd, exist_ok=True)
    s = os.path.join(dd, name + ".s")
    rc, err = cc11(os.path.join(TESTS, name + ".c"), s, dd)
    if rc:
        kind = "LATER" if any(x in err for x in LATER) else "CC11"
        return name, kind, " | ".join(x.strip() for x in err.splitlines()[-2:]) if err else "?"
    o, err = assemble(s, dd)
    if not o:
        return name, "AS11", err.splitlines()[-1]
    b = os.path.join(dd, name + ".bin")
    r = subprocess.run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b, "-M", b[:-4] + ".map",
                        rt[0], o] + rt[1:], capture_output=True, text=True)
    if r.returncode:
        return name, "LD11", r.stderr.strip().splitlines()[-1]
    data = open(b, "rb").read()
    words = {0o1000 + i: data[i] | ((data[i + 1] if i + 1 < len(data) else 0) << 8)
             for i in range(0, len(data), 2)}
    code, out, steps = cc.run_model(words, max_steps=20_000_000)
    if code is None:
        return name, "HANG", f"{steps} steps"
    if code != 0:
        return name, "FAIL", f"{code} wrong:\n    " + "\n    ".join(out.strip().splitlines())
    return name, "PASS", f"{steps} steps, {len(data)} bytes"


# ---- the small C library of sw/c through cc11
SWC = os.path.join(ROOT, "sw", "c")
SWC_LIB = ["console", "printf", "stdlib", "strings"]   # (arith.c, mul.s, xor.s: GCC's helpers;
SWC_CRT0 = """; the start of a program of sw/c: SP, main, exit   sd.c: sdspi.s is GNU as)
        .case
        .text
        .globl  _main, _exit
start:  mov     #160000,sp
        jsr     pc,_main
        mov     r0,-(sp)
        jsr     pc,_exit
_exit:  mov     2(sp),r0        ; exit(code): R0 = code and HALT
1$:     halt
        br      1$
        .end    start
"""


def cc11_swc(src, out):
    import asm11
    r = subprocess.run([asm11.tool("cc11"), "-S"] + OPT + ["-I", os.path.join(SRC, "include"),
                        "-I", os.path.join(SWC, "include"), "-o", out, src],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    return r.returncode, (r.stderr or r.stdout).strip()


def archive(lib, objs):
    import asm11
    if os.path.exists(lib):
        os.remove(lib)
    r = subprocess.run([asm11.tool("ar11"), "c", lib] + objs, capture_output=True, text=True)
    return r.returncode == 0, r.stderr.strip()


def swc(d):
    """sw/c/lib as libc.a and libcc11 as libcc11.a, and sw/c/tests/*.c with sim/c_check.py's
    generated arith.c on them, on the ISA model: each ends with exit(0)."""
    import asm11
    import c_check
    import cc
    os.makedirs(d, exist_ok=True)
    bad = []
    objs = []
    for name in SWC_LIB:
        s = os.path.join(d, name + ".s")
        rc, err = cc11_swc(os.path.join(SWC, "lib", name + ".c"), s)
        o, err2 = (None, err) if rc else assemble(s, d)
        if not o:
            print(f"FAIL  sw/c/lib/{name}.c: {err2}")
            return False
        objs.append(o)
    libcc11 = build_libcc11(os.path.join(d, "libcc11"))
    libc = os.path.join(d, "libc.a")
    ok, err = archive(libc, objs)
    if not ok:
        print(f"FAIL  ar11 libc.a: {err}")
        return False
    crt0 = os.path.join(d, "crt0.s")
    open(crt0, "w", newline="\n").write(SWC_CRT0)
    crt0, err = assemble(crt0, d)
    if not crt0:
        print(f"FAIL  crt0: {err}")
        return False
    arith = os.path.join(d, "arith.c")
    c_check.gen_arith(arith, n=150)        # (fewer than for GCC: the code of -O0 grows past 64 KB)
    tests = os.path.join(SWC, "tests")
    for src in [arith] + sorted(os.path.join(tests, f) for f in os.listdir(tests) if f.endswith(".c")):
        name = os.path.splitext(os.path.basename(src))[0]
        dd = os.path.join(d, name)
        os.makedirs(dd, exist_ok=True)
        s = os.path.join(dd, name + ".s")
        rc, err = cc11_swc(src, s)
        o, err = (None, err) if rc else assemble(s, dd)
        if not o:
            bad.append(f"{name}: {err.splitlines()[-1] if err else '?'}")
            continue
        b = os.path.join(dd, name + ".bin")
        r = subprocess.run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b, "-M", b[:-4] + ".map",
                            crt0, o, libc, libcc11], capture_output=True, text=True)
        if r.returncode:
            bad.append(f"{name}: {r.stderr.strip()}")
            continue
        data = open(b, "rb").read()
        words = {0o1000 + i: data[i] | ((data[i + 1] if i + 1 < len(data) else 0) << 8)
                 for i in range(0, len(data), 2)}
        code, out, steps = cc.run_model(words, max_steps=50_000_000)
        last = out.strip().splitlines()[-1] if out.strip() else ""
        if code != 0:
            bad.append(f"{name}: exit {code}: {out.strip()[-200:]}")
        else:
            print(f"ok    sw/c {name}: {last} ({steps} instructions, {len(data)} bytes)")
    for b in bad:
        print(f"FAIL  sw/c {b}")
    return not bad


def check(d, names=None, opt=()):
    global OPT
    OPT = list(opt)
    if names == ["swc"]:
        ok = swc(os.path.join(d, "swc"))
        print("PASS" if ok else "FAIL")
        return ok
    swc_ok = swc(os.path.join(d, "swc")) if not names else True
    names = names or sorted(f[:-2] for f in os.listdir(TESTS) if f.endswith(".c") and f != "rt.c"
                            and f[:-2] not in SKIP)
    rt = runtime(os.path.join(d, "rt"))
    res = {}
    with ThreadPoolExecutor(6) as ex:
        for name, kind, info in ex.map(lambda n: one(n, rt, d), names):
            res.setdefault(kind, []).append((name, info))
    for kind in ("FAIL", "HANG", "CC11", "AS11", "LD11", "LATER"):
        for name, info in res.get(kind, []):
            print(f"{kind:5} {name}: {info}".encode("ascii", "replace").decode())  # (any console)
    counts = ", ".join(f"{len(v)} {k.lower()}" for k, v in sorted(res.items()))
    bad = sum(len(res.get(k, [])) for k in ("FAIL", "HANG", "CC11", "AS11", "LD11"))
    print(("PASS" if bad == 0 and swc_ok else "FAIL") + f": cc11 on chibicc's tests ({counts})"
          + ("" if swc_ok else "; sw/c fails"))
    return bad == 0 and swc_ok


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11"), sys.argv[1:] or None) else 1)
