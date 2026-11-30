"""Test conv6502: tools/conv6502.py against the 6502 itself.

Each program (ca65 source) runs on the 6502 emulator (sim/m6502.py) up to its
BRK, and its translation, assembled with asm11, on the PDP-11 model up to the
HALT of sys_brk. Then the 6502 memory (not the stack page or the code) and A, X,
Y, N, Z, C (and V where it is used) are compared. Hand-written programs and
random ones (straight-line code over every instruction and mode).

  python sim/conv6502_check.py [-v] [seed]
"""
import os
import random
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "model"))
import conv6502  # noqa: E402
import m6502  # noqa: E402
import pdp11_isa  # noqa: E402
from asm11 import Assembler  # noqa: E402

VERBOSE = False


def run_both(src, name, org=0x0400):
    """-> list of differences ([] if the same)."""
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, name + ".s")
    with open(path, "w", encoding="utf-8") as f:
        f.write(src)
    text, stmts, sym, t = conv6502.convert(path, org=org)
    if VERBOSE:
        print(text)
    # the 6502
    cpu = m6502.CPU6502()
    for s in stmts:
        b = s.code if s.kind == "ins" else s.data
        cpu.mem[s.addr:s.addr + len(b)] = b
    cpu.reset(t.ins[0].addr)
    cpu.I = 0                                   # (as the translation starts)
    why = cpu.run(200000)
    if why != "brk":
        return [f"the 6502 did not reach BRK ({why})"]
    # the PDP-11
    a = Assembler()
    words, psym = a.run(text)
    pdp = pdp11_isa.CPU()
    for adr, w in words.items():
        pdp.mem[adr] = w & 0xFF
        pdp.mem[adr + 1] = w >> 8
    pdp.r[7] = a.entry
    pdp.r[6] = 0o1000
    for _ in range(2000000):
        if pdp.halted:
            break
        pdp.step()
    else:
        return ["the PDP-11 did not reach the HALT"]
    if pdp.r[7] - 2 != psym["SYS_BRK"]:
        return [f"the PDP-11 stopped at {pdp.r[7]:06o}"]
    errs = []
    base = t.base
    code = set()
    for s in stmts:
        if s.kind == "ins":
            code.update(range(s.addr, s.addr + len(s.code)))
    for adr in range(0, t.size):
        if 0x100 <= adr < 0x200 or adr in code:
            continue
        if cpu.mem[adr] != pdp.mem[base + adr]:
            errs.append(f"memory ${adr:04X}: 6502 {cpu.mem[adr]:02X}, PDP-11 {pdp.mem[base + adr]:02X}")
            if len(errs) > 8:
                break
    r = pdp.r
    got = {"A": r[0], "X": r[1], "Y": r[2], "C": r[4] & 1,
           "Z": int(r[3] & 0xFF == 0), "N": int(bool(r[3] & 0x8000))}
    want = {"A": cpu.a, "X": cpu.x, "Y": cpu.y, "C": cpu.C, "Z": cpu.Z, "N": cpu.N}
    if t.uses_v:
        got["V"] = int(pdp.mem[psym["V6"]] | pdp.mem[psym["V6"] + 1] != 0)
        want["V"] = cpu.V
    for k in want:
        if got[k] != want[k]:
            errs.append(f"{k}: 6502 {want[k]:#x}, PDP-11 {got[k]:#x}")
    return errs


PROGRAMS = {
    "loads_stores": """
        lda #$12
        sta $10
        ldx #3
        lda tab,x
        sta $11,x
        ldy #2
        lda tab,y
        sta $20
        stx $21
        sty $22
        lda $10
        ldx $21
        ldy $22
        brk
tab:    .byte 1, 2, 3, 4, $80
""",
    "arith": """
        clc
        lda #$50
        adc #$50
        sta $10
        php
        pla
        sta $11
        sec
        lda #$50
        sbc #$B0
        sta $12
        php
        pla
        sta $13
        clc
        lda #$D0
        adc #$90
        sta $14
        lda #$00
        sbc #$01
        sta $15
        bvs ov
        lda #1
ov:     brk
""",
    "loop_copy": """
src = $30
dst = $32
        lda #<data
        sta src
        lda #>data
        sta src+1
        lda #<buf
        sta dst
        lda #>buf
        sta dst+1
        ldy #0
loop:   lda (src),y
        sta (dst),y
        iny
        cpy #10
        bne loop
        brk
data:   .byte "0123456789"
buf:    .res 10
""",
    "subroutines": """
        ldx #0
        lda #7
        jsr double
        sta $40
        jsr double
        sta $41
        pha
        lda #1
        pla
        tsx
        stx $42
        brk
double: asl a
        clc
        adc #1
        rts
""",
    "compare_branch": """
        ldx #0
        ldy #0
next:   lda tab,x
        cmp #$40
        bcc low
        beq same
        iny
        jmp more
low:    iny
        iny
        jmp more
same:   iny
        iny
        iny
more:   inx
        cpx #5
        bne next
        sty $50
        lda #$80
        cmp #$01
        bmi neg
        lda #0
neg:    sta $51
        brk
tab:    .byte $10, $40, $41, $FF, $00
""",
    "shifts": """
        lda #$81
        asl a
        sta $10
        rol a
        sta $11
        lsr a
        sta $12
        ror a
        sta $13
        lda #$C3
        sta $14
        asl $14
        rol $14
        lsr $14
        ror $14
        ldx #1
        lda #$55
        sta $15,x
        asl $15,x
        brk
""",
    "logic_bit": """
        lda #$F0
        and #$3C
        sta $10
        ora #$01
        sta $11
        eor #$FF
        sta $12
        lda #$C0
        sta $13
        lda #$01
        bit $13
        php
        pla
        sta $14
        brk
""",
    "inc_dec": """
        ldx #$FF
        inx
        stx $10
        dex
        stx $11
        ldy #$80
        dey
        sty $12
        lda #$FF
        sta $13
        inc $13
        dec $14
        ldx #2
        inc $13,x
        brk
""",
    "stack": """
        lda #1
        pha
        lda #2
        pha
        php
        sec
        plp
        pla
        sta $10
        pla
        sta $11
        tsx
        stx $12
        ldx #$80
        txs
        lda #$AA
        pha
        lda $0180
        sta $13
        brk
""",
    "indexed_indirect": """
        lda #<tab
        sta $20
        lda #>tab
        sta $21
        ldx #$20
        lda ($00,x)
        sta $10
        ldx #4
        lda #$99
        sta ($1C,x)
        brk
tab:    .byte $5A, 0
""",
    "jump_table": """
        ldx #2
        lda vec,x
        sta $30
        lda vec+1,x
        sta $31
        jmp ($30)
one:    lda #1
        sta $10
        brk
two:    lda #2
        sta $10
        brk
vec:    .word one, two
""",
}


def random_program(rng, n=40):
    """Straight-line code over most instructions and modes (no branches)."""
    lines = ["        cld"]
    for k in range(16):                         # a known zero page and data
        lines.append(f"        lda #${rng.randrange(256):02X}")
        lines.append(f"        sta ${0x10 + k:02X}")
    lines.append("        lda #<area")
    lines.append("        sta $30")
    lines.append("        lda #>area")
    lines.append("        sta $31")
    ops = ["lda", "ldx", "ldy", "sta", "stx", "sty", "adc", "sbc", "and", "ora", "eor",
           "cmp", "cpx", "cpy", "asl", "lsr", "rol", "ror", "inc", "dec", "inx", "dex",
           "iny", "dey", "tax", "tay", "txa", "tya", "clc", "sec", "clv", "bit", "pha+pla",
           "php+pla"]
    for _ in range(n):
        op = rng.choice(ops)
        zp = f"${0x10 + rng.randrange(16):02X}"
        imm = f"#${rng.randrange(256):02X}"
        if op in ("inx", "dex", "iny", "dey", "tax", "tay", "txa", "tya", "clc", "sec", "clv"):
            lines.append(f"        {op}")
        elif op == "pha+pla":
            lines += ["        pha", "        lda #0", "        pla"]
        elif op == "php+pla":
            lines += ["        php", "        pla", f"        sta {zp}"]
        elif op in ("asl", "lsr", "rol", "ror"):
            lines.append(f"        {op} " + rng.choice(["a", zp, "area+3", "$10,x"]))
        elif op in ("inc", "dec"):
            lines.append(f"        {op} " + rng.choice([zp, "area+2", "$10,x"]))
        elif op == "bit":
            lines.append(f"        bit {rng.choice([zp, 'area+1'])}")
        elif op in ("stx",):
            lines.append(f"        stx {rng.choice([zp, 'area+4'])}")
        elif op in ("sty",):
            lines.append(f"        sty {rng.choice([zp, 'area+5'])}")
        elif op in ("ldx", "cpx", "cpy"):
            lines.append(f"        {op} {rng.choice([imm, zp, 'area'])}")
        elif op == "ldy":
            lines.append(f"        ldy {rng.choice([imm, zp, 'area', '$10,x'])}")
        else:
            modes = [imm, zp, "$10,x", "area,x", "area,y", "($30),y", "area+6"]
            if op == "sta":
                modes = modes[1:]
            lines.append(f"        {op} {rng.choice(modes)}")
        last = lines[-1]                        # small indexes: no zero-page wrap
        if ",x" in last:
            lines.insert(len(lines) - 1, f"        ldx #${rng.randrange(16):02X}")
        elif ",y" in last:
            lines.insert(len(lines) - 1, f"        ldy #${rng.randrange(16):02X}")
    lines.append("        php")
    lines.append("        pla")
    lines.append("        sta $40")
    lines.append("        brk")
    lines.append("area:   .res 300")
    return "\n".join(lines) + "\n"


def check(seed=1, nrandom=40):
    ok = True
    for name, src in PROGRAMS.items():
        try:
            errs = run_both(src, name)
        except Exception as e:                  # noqa: BLE001
            errs = [f"{type(e).__name__}: {e}"]
        for e in errs:
            print(f"FAIL: conv6502 {name}: {e}")
            ok = False
    rng = random.Random(seed)
    for k in range(nrandom):
        src = random_program(rng)
        try:
            errs = run_both(src, f"random{k}")
        except Exception as e:                  # noqa: BLE001
            errs = [f"{type(e).__name__}: {e}"]
        for e in errs[:3]:
            print(f"FAIL: conv6502 random {k} (seed {seed}): {e}")
            ok = False
        if errs:
            print(src)
            break
    if ok:
        print(f"PASS: conv6502 ({len(PROGRAMS)} programs, {nrandom} random)")
    return ok


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "-v"]
    VERBOSE = "-v" in sys.argv
    sys.exit(0 if check(int(args[0]) if args else 1) else 1)
