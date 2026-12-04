"""GCC as cc11's oracle (docs/cc11.md section 8): a chibicc test compiled by
the GCC pdp11 (int 16, docs/c.md) and by cc11, both run on the ISA model with
test/rt.c; each assertion whose expected value fails is compared.

  python sim/cc11_oracle.py NAME...

For each wrong value: "same" when GCC and cc11 give the same value (the
expected one is x86-64's: the test is adapted to it), "DIFF" when they do
not (a cc11 bug, unless it is a choice of cc11's: docs/cc11.md section 2).
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "tools"))

import cc11_check  # noqa: E402

GCC_CRT0 = """/ the start of a test (GNU as): SP, main, HALT with the wrong values in R0
	.text
	.globl	_start, _main, _rt_fails, ___main
_start:
	mov	$0160000, sp
	jsr	pc, _main
	mov	_rt_fails, r0
	halt
___main:
	rts	pc
"""
LINE = re.compile(r"^(.*) => (-?\d+) expected but got (-?\d+)$")


def gcc_run(name, d):
    import cc
    os.makedirs(d, exist_ok=True)
    crt0 = os.path.join(d, "crt0.s")
    open(crt0, "w", newline="\n").write(GCC_CRT0)
    out = os.path.join(d, name)
    flags = ["-msoft-float", "-m40", "-O0", "-w", "-std=gnu11", "-fno-builtin", "-ffreestanding",
             "-Wno-error=implicit-int", "-Wno-error=implicit-function-declaration",
             "-Wno-error=incompatible-pointer-types", "-Wno-error=int-conversion",
             "-I", cc.tpath(cc11_check.TESTS)]
    objs = []
    for src, o in [(os.path.join(cc11_check.TESTS, name + ".c"), out + ".o"),
                   (os.path.join(cc11_check.TESTS, "rt.c"), os.path.join(d, "rt.o"))]:
        r = cc.run_tool([cc.tool("gcc")] + flags + ["-c", "-o", cc.tpath(o), cc.tpath(src)], check=False)
        if r.returncode:
            return None, r.stderr.strip()[-400:]
        objs.append(o)
    r = cc.run_tool([cc.tool("as"), "-o", cc.tpath(crt0[:-2] + ".o"), cc.tpath(crt0)], check=False)
    if r.returncode:
        return None, r.stderr
    aout = out + ".aout"
    r = cc.run_tool([cc.tool("gcc"), "-msoft-float", "-m40", "-nostdlib", "-T",
                     cc.tpath(os.path.join(cc.SWC, "updp11.ld")), "-o", cc.tpath(aout),
                     cc.tpath(crt0[:-2] + ".o")] + [cc.tpath(o) for o in objs] + ["-lgcc"], check=False)
    if r.returncode:
        return None, r.stderr.strip()[-400:]
    srec = out + ".srec"
    cc.run_tool([cc.tool("objcopy"), "-O", "srec", f"--change-addresses=0x{cc.START:x}",
                 cc.tpath(aout), cc.tpath(srec)])
    code, text, steps = cc.run_model(cc.load_srec(srec), max_steps=20_000_000)
    return text, None


def values(text):
    v = {}
    for ln in (text or "").splitlines():
        m = LINE.match(ln.strip())
        if m:
            v.setdefault(m.group(1), []).append((int(m.group(2)), int(m.group(3))))
    return v


def main(names):
    d = os.path.join(HERE, "build", "cc11_oracle")
    rt = cc11_check.runtime(os.path.join(HERE, "build", "cc11", "rt"))
    for name in names:
        _, kind, info = cc11_check.one(name, rt, os.path.join(HERE, "build", "cc11"))
        mine = values(info) if kind == "FAIL" else {}
        text, err = gcc_run(name, os.path.join(d, name))
        if err:
            print(f"{name}: GCC: {err}".encode("ascii", "replace").decode())
            continue
        gccv = values(text)
        print(f"== {name}: cc11 {kind}")
        for code, lst in mine.items():
            g = gccv.get(code)
            for i, (exp, got) in enumerate(lst):
                gv = g[i][1] if g and i < len(g) else exp      # (not in GCC's list: GCC gave the expected)
                tag = "same" if gv == got else "DIFF"
                print(f"  {tag} {code} => expected {exp}, cc11 {got}, GCC {gv}".encode("ascii", "replace").decode())
        for code, lst in gccv.items():
            if code not in mine:
                for exp, got in lst:
                    print(f"  gcc-only {code} => expected {exp}, GCC {got} (cc11: the expected)".encode("ascii", "replace").decode())


if __name__ == "__main__":
    main(sys.argv[1:])
