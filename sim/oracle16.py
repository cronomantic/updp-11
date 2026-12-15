"""A C oracle of 16 bits on the PC, without GCC pdp11 (docs/cc11.md section 8).

clang for the MSP430 has the sizes of cc11 (char 8 and signed, short and int
16, long 32, long long 64, pointers 16, alignment 2) and so the same C
semantics (promotions, overflow of unsigned int, conversions): a program
without undefined behaviour gives the same output.  clang writes it as LLVM's
IR, and lli runs that IR on the PC, its layout kept but for the pointers (64
bits on the PC: a program must not depend on the size of a pointer).  Nor on
the order of a long's words: the PDP-11's high one is first, the MSP430's last
(a char and a long in a union are not on the same byte).  The program's output goes through putchar (the program sees __MSP430__).

    out, err = oracle16.run(src, workdir, "-O0")

Needs clang and lli (LLVM 15 or later) in the PATH, or ORACLE_CLANG and
ORACLE_LLI; available() says whether they are there.
"""
import os
import re
import shutil
import subprocess

CLANG = os.environ.get("ORACLE_CLANG") or "clang"
LLI = os.environ.get("ORACLE_LLI") or "lli"
_avail = None


def available():
    global _avail
    if _avail is None:
        _avail = bool(shutil.which(CLANG) and shutil.which(LLI))
        if _avail:
            r = subprocess.run([CLANG, "--target=msp430", "-x", "c", "-S", "-emit-llvm",
                                "-o", os.devnull, "-"], input="int x;", capture_output=True,
                               text=True)
            _avail = r.returncode == 0
    return _avail


LAYOUT = re.compile(r'^target datalayout = "(.*)"$', re.M)


def compile_ir(src, d, opt, flags=()):
    """src -> an IR file lli can run on the PC, or (None, why)."""
    tag = opt.lstrip("-")
    ll = os.path.join(d, f"clang{tag}.ll")
    r = subprocess.run([CLANG, "--target=msp430", opt, "-w", "-std=gnu11", "-ffreestanding",
                        "-fno-builtin", *flags, "-S", "-emit-llvm", "-o", ll, src],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        return None, "clang: " + (r.stderr.strip().splitlines() or ["?"])[-1]
    ir = open(ll, encoding="utf-8").read()
    # (the MSP430's layout with the PC's pointers; no triple: lli's own)
    ir = LAYOUT.sub(lambda m: 'target datalayout = "%s"'
                    % m.group(1).replace("p:16:16", "p:64:64"), ir)
    ir = re.sub(r'^target triple = .*$', "", ir, flags=re.M)
    open(ll, "w", encoding="utf-8").write(ir)
    return ll, None


def run(src, d, opt="-O0", flags=(), timeout=60):
    """The output of the program src (its putchar), or (None, why)."""
    ll, err = compile_ir(src, d, opt, flags)
    if not ll:
        return None, err
    try:
        r = subprocess.run([LLI, ll], capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, "lli: hangs"
    if r.returncode:
        return None, f"lli: exit {r.returncode}: " + r.stderr.decode(errors="replace")[-200:]
    return r.stdout.decode("latin-1"), None
