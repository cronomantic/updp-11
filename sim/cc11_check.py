"""cc11 against chibicc's tests on the ISA model (test "cc11"; docs/cc11.md section 8).

Each toolchain/src/cc11/test/*.c is compiled by cc11 (-S), assembled by as11
with test/rt.c (also compiled by cc11: assert, a small printf, what the tests
take from test/common) and libcc11, linked by ld11 at 001000 after a small
start (SP, main, HALT) and run on the ISA model: a test passes when main
returns with no wrong value (assert prints each and counts it; the start ends
with HALT and R0 = that count).

  python sim/cc11_check.py [NAME...]     (all by default)

Step 6a: the tests that need long, long long, float or double (refused by
cc11 until steps 6b and 6c), alloca or variable-length arrays are counted
apart, as "later"; those of threads (atomic, tls) are not run.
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


def cc11(src, out, d):
    import asm11
    r = subprocess.run([asm11.tool("cc11"), "-S", "-I", os.path.join(SRC, "include"), "-I", TESTS,
                        "-I", SRC, "-o", out, src], capture_output=True, text=True, cwd=d,
                       encoding="utf-8", errors="replace")
    return r.returncode, (r.stderr or r.stdout).strip()


def assemble(src, d):
    import asm11
    o = os.path.join(d, os.path.splitext(os.path.basename(src))[0] + ".o")
    r = subprocess.run([asm11.tool("as11"), "-o", o, "-l", o[:-2] + ".lst", src], capture_output=True, text=True)
    return o if r.returncode == 0 else None, r.stderr.strip()


def runtime(d):
    """crt0, rt.c and libcc11 as objects, built once into d."""
    os.makedirs(d, exist_ok=True)
    crt0 = os.path.join(d, "crt0.s")
    open(crt0, "w", newline="\n").write(CRT0)
    objs = []
    rc, err = cc11(os.path.join(TESTS, "rt.c"), os.path.join(d, "rt.s"), d)
    if rc:
        raise SystemExit(f"FAIL: cc11: test/rt.c does not compile:\n{err}")
    for s in [crt0, os.path.join(d, "rt.s")] + [os.path.join(LIBCC11, f) for f in sorted(os.listdir(LIBCC11))
                                                 if f.endswith(".s")]:
        o, err = assemble(s, d)
        if not o:
            raise SystemExit(f"FAIL: cc11: as11 {os.path.basename(s)}:\n{err}")
        objs.append(o)
    return objs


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


def check(d, names=None):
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
    print(("PASS" if bad == 0 else "FAIL") + f": cc11 on chibicc's tests ({counts})")
    return bad == 0


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11"), sys.argv[1:] or None) else 1)
