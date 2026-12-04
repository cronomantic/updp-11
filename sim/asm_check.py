"""Test asm: the assembler's features (as11 through tools/asm11.py; docs/programming.md §4).

Long jumps (Jxx), macros, .rept/.irp/.irpc, conditional assembly, <> in
expressions, "AB and <n> in texts, reporting every error, and the listing. The
programs with jumps also run on the ISA model.

  python sim/asm_check.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "model"))
from asm11 import Assembler, AsmError  # noqa: E402
import pdp11_isa  # noqa: E402


def asm(text):
    a = Assembler()
    words, sym = a.run(text)
    return a, words, sym


def run(words, entry=0o1000, limit=100000):
    cpu = pdp11_isa.CPU()
    for adr, w in words.items():
        cpu.mem[adr] = w & 0xFF
        cpu.mem[adr + 1] = w >> 8
    cpu.r[7] = entry
    cpu.r[6] = 0o1000
    for _ in range(limit):
        if cpu.halted:
            break
        cpu.step()
    return cpu


def errors_of(text):
    try:
        asm(text)
    except AsmError as e:
        return str(e)
    return ""


CASES = []


def case(f):
    CASES.append(f)
    return f


@case
def jumps():
    """Jxx: short when it reaches, long (opposite branch over JMP) when it does not."""
    a, w, s = asm("""
        . = 1000
start:  clr r0
        jeq near            ; short: a BEQ
        halt
near:   inc r0
        tst r0
        jne far             ; long: BEQ .+6; JMP far
        halt
        .blkw 200.
back:   inc r0
        jbr done            ; long: JMP done
        .blkw 200.
far:    inc r0
        cmp r0, #2
        jeq back            ; long, backwards
        halt
        .blkw 200.
done:   halt
        .end start
""")
    errs = []
    if w[0o1002] != 0o001401:                       # BEQ .+4 (over the HALT)
        errs.append(f"short jeq: {w[0o1002]:06o}")
    p = s["NEAR"] + 4                               # the jne
    if w[p] != 0o001402 or w[p + 2] != 0o000167:
        errs.append(f"long jne: {w[p]:06o} {w[p + 2]:06o}")
    if (p + 6 + w[p + 4]) & 0xFFFF != s["FAR"]:
        errs.append("long jne: target")
    q = s["BACK"] + 2                               # the jbr
    if w[q] != 0o000167 or (q + 4 + w[q + 2]) & 0xFFFF != s["DONE"]:
        errs.append("long jbr")
    cpu = run(w)
    if cpu.r[7] != s["DONE"] + 2 or cpu.r[0] != 3:
        errs.append(f"run: PC {cpu.r[7]:06o}, R0 {cpu.r[0]}")
    return errs


@case
def jumps_settle():
    """One Jxx growing pushes another one out of reach: the passes settle."""
    body = "\n".join("        jne end" for _ in range(70))
    a, w, s = asm(f"        . = 1000\nstart:  {body.strip()}\n        .blkw 60.\nend:    halt\n")
    sizes = [w.get(0o1000 + 2 * k) for k in range(4)]
    # the first ones are long (6 bytes), the last ones short
    first = w[0o1000]
    last = w[s["END"] - 120 - 2]
    errs = []
    if first != 0o001402:
        errs.append(f"the first jne is not long: {first:06o}")
    if last & 0o177400 != 0o001000:
        errs.append(f"the last jne is not short: {last:06o}")
    if any(x is None for x in sizes):
        errs.append("gaps")
    return errs


@case
def macros():
    a, w, s = asm("""
        .macro push r
        mov r, -(sp)
        .endm
        .macro pop r
        mov (sp)+, r
        .endm
        .macro save a, b=r2, c
        push a
        push b
        .if nb <c>
        push c
        .endc
        .endm
        .macro lbl n
x'n:    .word n
        .endm
        .macro loop n
        mov #n, r0
1$:     sob r0, 1$
        .mexit
        halt
        .endm
        . = 1000
start:  save r1
        save r3, r4, r5
        lbl 7
        loop 3
        loop 4
2$:     br 2$
        .end start
""")
    errs = []
    want = [0o010146, 0o010246, 0o010346, 0o010446, 0o010546, 7]
    got = [w[0o1000 + 2 * k] for k in range(6)]
    if got != want:
        errs.append(f"save, lbl: {[f'{x:06o}' for x in got]}")
    if s.get("X7") != 0o1012:
        errs.append(f"x'n: {s.get('X7')}")
    if w[0o1014] != 0o012700 or w[0o1016] != 3 or w[0o1020] != 0o077001:
        errs.append("loop 3")
    if w[0o1022] != 0o012700 or w[0o1026] != 0o077001 or w[0o1030] != 0o000777:
        errs.append("loop 4, .mexit or the local labels of each expansion")
    return errs


@case
def repeats():
    a, w, s = asm("""
        . = 1000
        .rept 3
        .word 5
        .endr
        .irp x, <1, 2, 3>
        .word x*10.
        .endr
        .irpc c, <AB>
        .ascii /c/
        .endr
""")
    got = [w[0o1000 + 2 * k] for k in range(7)]
    return [] if got == [5, 5, 5, 10, 20, 30, 0x4241] else [f"{got}"]


@case
def conditionals():
    a, w, s = asm("""
        . = 1000
A = 2
        .if eq A-2
        .word 1
        .iff
        .word 99
        .ift
        .word 2
        .iftf
        .word 3
        .endc
        .if gt A
        .if lt A
        .word 99
        .iff
        .word 4
        .endc
        .endc
        .if df A
        .word 5
        .endc
        .if ndf B
        .word 6
        .endc
        .if idn <ab>, <AB>
        .word 7
        .endc
        .if dif x, y
        .word 8.
        .endc
        .iif ne A, .word 9.
        .iif eq A, .word 99
        .if le 0
        .word 10.
        .endc
""")
    got = [w[0o1000 + 2 * k] for k in range(len(w))]
    return [] if got == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10] else [f"{got}"]


@case
def expressions():
    a, w, s = asm("""
        . = 1000
        .word 2+3*4, 2+<3*4>, <1+1>*<2+2>, -<3>, "AB
        .ascii <15><12>/hi/<0>
        .asciz "x;y" ; comment
""")
    errs = []
    got = [w[0o1000 + 2 * k] for k in range(5)]
    if got != [20, 14, 8, 0xFFFD, 0x4241]:
        errs.append(f"{got}")
    text = bytes(a.bytes[0o1012 + k] for k in range(9))
    if text != b"\r\nhi\x00x;y\x00":
        errs.append(f"texts: {text}")
    return errs


@case
def errors():
    e = errors_of("""
        . = 1000
        mov r9, r0
        .word nothere
        br far
        .blkw 300.
far:    halt
        .macro mov x
        .endm
""")
    errs = []
    for want in ("line 3:", "line 4: undefined symbol: nothere", "line 5: branch out of range",
                 "use JBR", "a macro cannot be called like an instruction"):
        if want not in e:
            errs.append(f"missing {want!r} in {e!r}")
    if "without" not in errors_of("        .rept 2\n        .word 1\n"):
        errs.append(".rept without .endr")
    if ".if without .endc" not in errors_of("        .if eq 0\n"):
        errs.append(".if without .endc")
    # a macro that calls itself twice: it stops at the depth limit (not 2^50 expansions)
    if "nested too deeply" not in errors_of("        .macro m\n        m\n        m\n        .endm\n"
                                            "        m\n"):
        errs.append("runaway macro")
    if "too many expansions" not in errors_of("        .rept 400.\n        .rept 400.\n"
                                              "        nop\n        .endr\n        .endr\n"):
        errs.append("too many expansions")
    return errs


@case
def listing():
    a, w, s = asm("""
        . = 1000
start:  mov #10., r0        ; ten
        .macro two
        .word 2
        .endm
        two
        .end start
""")
    lst = a.listing()
    errs = []
    if "001000 (0200)  012700 (15C0)  000012 (000A)" not in lst or "; ten" not in lst:
        errs.append("instruction line")
    if "001004 (0204)  000002 (0002)" not in lst or "+ line 5 (two)" not in lst:
        errs.append("the expansion")
    if "START               001000 (0200)" not in lst:
        errs.append("symbol table")
    return [f"{x}:\n{lst}" for x in errs]


def check():
    ok = True
    for f in CASES:
        try:
            errs = f()
        except AsmError as e:
            errs = [f"AsmError: {e}"]
        for e in errs:
            print(f"FAIL: asm {f.__name__}: {e}")
            ok = False
    if ok:
        print(f"PASS: asm ({len(CASES)} cases)")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check() else 1)
