"""Test m6502: the NMOS 6502 model (sim/m6502.py) against hand-computed results.

Every addressing mode (with the page 0 wraps and the JMP ($xxFF) bug), ADC
and SBC in binary (the classic carry/overflow cases) and in decimal, compares,
shifts and rotates, INC/DEC, the branches and their cycles, JSR/RTS, the
stack, BRK/RTI, undocumented opcodes, and three small programs (16-bit sum,
block copy with (zp),Y, 8x8 multiply). The programs are hand-assembled; each
one is run from ORG until the BRK that follows it (memory is zero, so any
byte past the code is a BRK) and the cycles do not include that BRK.

  python sim/m6502_check.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from m6502 import CPU6502, IllegalOpcode, OPCODES  # noqa: E402

ORG = 0x0200

# (name, code, setup, expect)
#   setup:  registers (a x y s), flags (N V B D I Z C), mem {adr: byte or list},
#           and org, stop_at, brk (stop_on_brk) for the run
#   expect: registers, flags, pc, p, cycles, mem {adr: byte or list},
#           why (default "brk")
CASES = []


def case(name, code, setup=None, **expect):
    CASES.append((name, code, setup or {}, expect))


# --- addressing modes (LDA/LDX/LDY/STA/STX/STY) ------------------------------

case("lda #", [0xA9, 0x42], a=0x42, N=0, Z=0, cycles=2, pc=0x202)
case("lda # zero", [0xA9, 0x00], {"a": 0x55}, a=0x00, Z=1, N=0)
case("lda # negative", [0xA9, 0x80], a=0x80, Z=0, N=1)
case("lda zp", [0xA5, 0x10], {"mem": {0x10: 0x37}}, a=0x37, cycles=3)
case("lda zp,x", [0xB5, 0x10], {"x": 5, "mem": {0x15: 0x99}}, a=0x99, N=1, cycles=4)
case("lda zp,x wraps in page 0", [0xB5, 0xF0], {"x": 0x20, "mem": {0x10: 0x5A, 0x110: 0xEE}},
     a=0x5A, cycles=4)
case("ldx zp,y wraps in page 0", [0xB6, 0xF0], {"y": 0x20, "mem": {0x10: 0x5B, 0x110: 0xEE}},
     x=0x5B, cycles=4)
case("stx zp,y wraps in page 0", [0x96, 0xFF], {"x": 0x77, "y": 2},
     mem={0x01: 0x77, 0x101: 0x00}, cycles=4)
case("lda abs", [0xAD, 0x34, 0x12], {"mem": {0x1234: 0x56}}, a=0x56, cycles=4, pc=0x203)
case("lda abs,x", [0xBD, 0x00, 0x12], {"x": 0x34, "mem": {0x1234: 0x56}}, a=0x56, cycles=4)
case("lda abs,x page cross", [0xBD, 0xF0, 0x12], {"x": 0x20, "mem": {0x1310: 0x65}},
     a=0x65, cycles=5)
case("lda abs,y page cross", [0xB9, 0xFF, 0x12], {"y": 1, "mem": {0x1300: 0x11}},
     a=0x11, cycles=5)
case("lda abs,x wraps at $FFFF", [0xBD, 0xF0, 0xFF], {"x": 0x20, "mem": {0x0010: 0x22}},
     a=0x22, cycles=5)
case("lda (zp,x)", [0xA1, 0x20], {"x": 4, "mem": {0x24: [0x00, 0x30], 0x3000: 0xAB}},
     a=0xAB, cycles=6)
case("lda (zp,x) index wraps", [0xA1, 0xFE], {"x": 3, "mem": {0x01: [0x34, 0x12], 0x1234: 0xCD}},
     a=0xCD)
case("lda (zp,x) pointer at $FF", [0xA1, 0xF0],
     {"x": 0x0F, "mem": {0xFF: 0x78, 0x00: 0x56, 0x100: 0x99, 0x5678: 0xEF, 0x9978: 0x01}},
     a=0xEF)
case("lda (zp),y", [0xB1, 0x40], {"y": 0x10, "mem": {0x40: [0x00, 0x20], 0x2010: 0x3C}},
     a=0x3C, cycles=5)
case("lda (zp),y page cross", [0xB1, 0x40], {"y": 0x10, "mem": {0x40: [0xF8, 0x20], 0x2108: 0x4D}},
     a=0x4D, cycles=6)
case("lda (zp),y pointer at $FF", [0xB1, 0xFF],
     {"y": 2, "mem": {0xFF: 0x00, 0x00: 0x40, 0x100: 0x50, 0x4002: 0x81, 0x5002: 0x18}},
     a=0x81, N=1, cycles=5)
case("sta zp, abs, zp,x", [0x85, 0x10, 0x8D, 0x00, 0x30, 0x95, 0x10], {"a": 0x11, "x": 1},
     mem={0x10: 0x11, 0x11: 0x11, 0x3000: 0x11}, cycles=3 + 4 + 4)
case("sta abs,x page cross (no penalty)", [0x9D, 0xF0, 0x12], {"a": 0x7E, "x": 0x20},
     mem={0x1310: 0x7E}, cycles=5)
case("sta abs,y", [0x99, 0x00, 0x30], {"a": 0x7F, "y": 2}, mem={0x3002: 0x7F}, cycles=5)
case("sta (zp,x)", [0x81, 0x20], {"a": 0x5C, "x": 4, "mem": {0x24: [0x00, 0x30]}},
     mem={0x3000: 0x5C}, cycles=6)
case("sta (zp),y page cross (no penalty)", [0x91, 0x40],
     {"a": 0x99, "y": 0x10, "mem": {0x40: [0xF8, 0x20]}}, mem={0x2108: 0x99}, cycles=6)
case("sta (zp),y pointer at $FF", [0x91, 0xFF],
     {"a": 0x3E, "y": 1, "mem": {0xFF: 0x10, 0x00: 0x40, 0x100: 0x50}},
     mem={0x4011: 0x3E, 0x5011: 0x00})
case("sty zp, zp,x, abs", [0x84, 0x10, 0x94, 0x10, 0x8C, 0x00, 0x30], {"y": 0x22, "x": 1},
     mem={0x10: 0x22, 0x11: 0x22, 0x3000: 0x22}, cycles=3 + 4 + 4)
case("stx zp, abs", [0x86, 0x10, 0x8E, 0x00, 0x30], {"x": 0x33},
     mem={0x10: 0x33, 0x3000: 0x33}, cycles=3 + 4)
case("ldx #, zp, abs", [0xA2, 0x01, 0xA6, 0x10, 0xAE, 0x00, 0x30], {"mem": {0x10: 0x02, 0x3000: 0x00}},
     x=0x00, Z=1, cycles=2 + 3 + 4)
case("ldx abs,y page cross", [0xBE, 0xFF, 0x12], {"y": 1, "mem": {0x1300: 0x44}}, x=0x44, cycles=5)
case("ldy #, zp, abs", [0xA0, 0x01, 0xA4, 0x10, 0xAC, 0x00, 0x30], {"mem": {0x10: 0x02, 0x3000: 0x90}},
     y=0x90, N=1, cycles=2 + 3 + 4)
case("ldy zp,x wraps in page 0", [0xB4, 0xFF], {"x": 2, "mem": {0x01: 0x66, 0x101: 0xEE}},
     y=0x66, cycles=4)
case("ldy abs,x page cross", [0xBC, 0xF0, 0x12], {"x": 0x20, "mem": {0x1310: 0x80}},
     y=0x80, N=1, cycles=5)

# --- logic ---------------------------------------------------------------------

case("and/ora/eor #", [0xA9, 0xF0, 0x29, 0x3C, 0x09, 0x01, 0x49, 0xFF], a=0xCE, N=1, Z=0, cycles=8)
case("and zp to zero", [0x25, 0x10], {"a": 0xF0, "mem": {0x10: 0x0F}}, a=0x00, Z=1, cycles=3)
case("ora (zp),y page cross", [0x11, 0x40],
     {"a": 0x01, "y": 0x10, "mem": {0x40: [0xF8, 0x20], 0x2108: 0x80}}, a=0x81, N=1, cycles=6)
case("eor abs,y page cross", [0x59, 0xFF, 0x12], {"a": 0xFF, "y": 1, "mem": {0x1300: 0x0F}},
     a=0xF0, cycles=5)
case("bit zp: N, V from memory, Z", [0x24, 0x10], {"a": 0x0F, "mem": {0x10: 0xC0}},
     a=0x0F, N=1, V=1, Z=1, cycles=3)
case("bit abs", [0x2C, 0x00, 0x30], {"a": 0x40, "N": 1, "mem": {0x3000: 0x7F}},
     N=0, V=1, Z=0, cycles=4)
case("bit clears N and V", [0x24, 0x10], {"a": 0x01, "N": 1, "V": 1, "mem": {0x10: 0x01}},
     N=0, V=0, Z=0)

# --- ADC / SBC binary: (a, m, carry in, result, C, V) --------------------------

for a, m, c, r, co, v in [
        (0x50, 0x10, 0, 0x60, 0, 0), (0x50, 0x50, 0, 0xA0, 0, 1),
        (0x50, 0x90, 0, 0xE0, 0, 0), (0x50, 0xD0, 0, 0x20, 1, 0),
        (0xD0, 0x10, 0, 0xE0, 0, 0), (0xD0, 0x50, 0, 0x20, 1, 0),
        (0xD0, 0x90, 0, 0x60, 1, 1), (0xD0, 0xD0, 0, 0xA0, 1, 0),
        (0xFF, 0x00, 1, 0x00, 1, 0), (0x7F, 0x00, 1, 0x80, 0, 1),
        (0x01, 0xFF, 0, 0x00, 1, 0)]:
    case(f"adc ${a:02X}+${m:02X}+{c}", [0x69, m], {"a": a, "C": c},
         a=r, C=co, V=v, N=r >> 7, Z=int(r == 0))

for a, m, c, r, co, v in [
        (0x50, 0xF0, 1, 0x60, 0, 0), (0x50, 0xB0, 1, 0xA0, 0, 1),
        (0x50, 0x70, 1, 0xE0, 0, 0), (0x50, 0x30, 1, 0x20, 1, 0),
        (0xD0, 0xF0, 1, 0xE0, 0, 0), (0xD0, 0xB0, 1, 0x20, 1, 0),
        (0xD0, 0x70, 1, 0x60, 1, 1), (0xD0, 0x30, 1, 0xA0, 1, 0),
        (0x00, 0x01, 1, 0xFF, 0, 0), (0x05, 0x03, 0, 0x01, 1, 0),
        (0x80, 0x01, 1, 0x7F, 1, 1), (0x42, 0x42, 1, 0x00, 1, 0)]:
    case(f"sbc ${a:02X}-${m:02X}-{1 - c}", [0xE9, m], {"a": a, "C": c},
         a=r, C=co, V=v, N=r >> 7, Z=int(r == 0))

case("adc zp,x / sbc abs,x", [0x18, 0x75, 0x10, 0x38, 0xFD, 0x00, 0x30],
     {"a": 0x10, "x": 1, "mem": {0x11: 0x25, 0x3001: 0x05}}, a=0x30, C=1, cycles=2 + 4 + 2 + 4)

# --- decimal mode: result and C ---------------------------------------------------

for a, m, c, r, co in [(0x58, 0x46, 1, 0x05, 1), (0x12, 0x34, 0, 0x46, 0),
                       (0x81, 0x92, 0, 0x73, 1), (0x99, 0x01, 0, 0x00, 1),
                       (0x09, 0x01, 0, 0x10, 0), (0x99, 0x99, 1, 0x99, 1),
                       (0x15, 0x26, 1, 0x42, 0)]:
    case(f"adc decimal ${a:02X}+${m:02X}+{c}", [0x69, m], {"a": a, "C": c, "D": 1}, a=r, C=co, D=1)

for a, m, c, r, co in [(0x46, 0x12, 1, 0x34, 1), (0x40, 0x13, 1, 0x27, 1),
                       (0x12, 0x21, 1, 0x91, 0), (0x00, 0x01, 1, 0x99, 0),
                       (0x50, 0x25, 0, 0x24, 1), (0x21, 0x34, 0, 0x86, 0),
                       (0x99, 0x99, 1, 0x00, 1)]:
    case(f"sbc decimal ${a:02X}-${m:02X}-{1 - c}", [0xE9, m], {"a": a, "C": c, "D": 1}, a=r, C=co)

case("sed, adc, cld", [0xF8, 0x18, 0xA9, 0x19, 0x69, 0x28, 0xD8], a=0x47, C=0, D=0)

# --- compares -------------------------------------------------------------------

case("cmp # greater", [0xC9, 0x30], {"a": 0x40, "V": 1}, a=0x40, C=1, Z=0, N=0, V=1, cycles=2)
case("cmp # equal", [0xC9, 0x40], {"a": 0x40}, C=1, Z=1, N=0)
case("cmp # less", [0xC9, 0x50], {"a": 0x40}, C=0, Z=0, N=1)
case("cmp unsigned $80 vs $01", [0xC9, 0x01], {"a": 0x80}, C=1, Z=0, N=0)
case("cmp (zp,x)", [0xC1, 0x20], {"a": 0x10, "x": 4, "mem": {0x24: [0x00, 0x30], 0x3000: 0x20}},
     C=0, Z=0, N=1, cycles=6)
case("cpx # / zp / abs", [0xE0, 0x05, 0xE4, 0x10, 0xEC, 0x00, 0x30],
     {"x": 0x05, "mem": {0x10: 0x06, 0x3000: 0x05}}, C=1, Z=1, N=0, cycles=2 + 3 + 4)
case("cpy # less", [0xC0, 0x10], {"y": 0x0F}, C=0, Z=0, N=1)
case("cpy abs greater", [0xCC, 0x00, 0x30], {"y": 0xFF, "mem": {0x3000: 0x00}}, C=1, Z=0, N=1)

# --- shifts and rotates ----------------------------------------------------------

case("asl a", [0x0A], {"a": 0x81}, a=0x02, C=1, N=0, Z=0, cycles=2)
case("asl zp", [0x06, 0x10], {"mem": {0x10: 0x40}}, mem={0x10: 0x80}, C=0, N=1, cycles=5)
case("asl abs,x (no penalty)", [0x1E, 0xFF, 0x30], {"x": 1, "mem": {0x3100: 0x80}},
     mem={0x3100: 0x00}, C=1, Z=1, cycles=7)
case("lsr a", [0x4A], {"a": 0x01}, a=0x00, C=1, Z=1, N=0)
case("lsr abs", [0x4E, 0x00, 0x30], {"mem": {0x3000: 0x82}, "N": 1}, mem={0x3000: 0x41}, C=0, N=0,
     cycles=6)
case("lsr zp,x", [0x56, 0x10], {"x": 1, "mem": {0x11: 0x03}}, mem={0x11: 0x01}, C=1, cycles=6)
case("rol a with carry", [0x2A], {"a": 0x80, "C": 1}, a=0x01, C=1, Z=0)
case("rol zp,x", [0x36, 0x10], {"x": 1, "mem": {0x11: 0x40}}, mem={0x11: 0x80}, C=0, N=1, cycles=6)
case("rol abs,x", [0x3E, 0x00, 0x30], {"x": 2, "C": 0, "mem": {0x3002: 0x80}},
     mem={0x3002: 0x00}, C=1, Z=1, cycles=7)
case("ror a with carry", [0x6A], {"a": 0x01, "C": 1}, a=0x80, C=1, N=1)
case("ror zp", [0x66, 0x10], {"C": 0, "mem": {0x10: 0x01}}, mem={0x10: 0x00}, C=1, Z=1, cycles=5)
case("ror abs,x", [0x7E, 0xF0, 0x12], {"x": 0x20, "C": 0, "mem": {0x1310: 0x02}},
     mem={0x1310: 0x01}, C=0, cycles=7)
case("ror abs", [0x6E, 0x00, 0x30], {"C": 1, "mem": {0x3000: 0x00}}, mem={0x3000: 0x80}, C=0, N=1)
case("16-bit asl/rol", [0x06, 0x10, 0x26, 0x11], {"mem": {0x10: [0x81, 0x40]}},
     mem={0x10: [0x02, 0x81]}, C=0, N=1)

# --- increments and decrements -------------------------------------------------------

case("inc zp wraps", [0xE6, 0x10], {"mem": {0x10: 0xFF}}, mem={0x10: 0x00}, Z=1, N=0, cycles=5)
case("inc zp,x", [0xF6, 0x10], {"x": 1, "mem": {0x11: 0x41}}, mem={0x11: 0x42}, Z=0, cycles=6)
case("inc abs", [0xEE, 0x00, 0x30], {"mem": {0x3000: 0x7F}}, mem={0x3000: 0x80}, N=1, cycles=6)
case("inc abs,x", [0xFE, 0x00, 0x30], {"x": 1, "mem": {0x3001: 0x7F}}, mem={0x3001: 0x80}, N=1,
     cycles=7)
case("dec zp", [0xC6, 0x10], {"mem": {0x10: 0x01}}, mem={0x10: 0x00}, Z=1, cycles=5)
case("dec abs wraps", [0xCE, 0x00, 0x30], mem={0x3000: 0xFF}, N=1, Z=0, cycles=6)
case("dec zp,x", [0xD6, 0x10], {"x": 1, "mem": {0x11: 0x81}}, mem={0x11: 0x80}, N=1, cycles=6)
case("dec abs,x", [0xDE, 0x00, 0x30], {"x": 3, "mem": {0x3003: 0x10}}, mem={0x3003: 0x0F}, cycles=7)
case("inx wraps", [0xE8], {"x": 0xFF}, x=0x00, Z=1, N=0, cycles=2)
case("dex wraps", [0xCA], {"x": 0x00}, x=0xFF, Z=0, N=1)
case("iny wraps", [0xC8], {"y": 0xFF}, y=0x00, Z=1)
case("dey", [0x88], {"y": 0x01}, y=0x00, Z=1)

# --- branches ------------------------------------------------------------------------

# Bxx +2 / LDA #$11 / LDY #$22: A is $11 when the branch is not taken.
for op, flag, take in [(0x10, "N", 0), (0x30, "N", 1), (0x50, "V", 0), (0x70, "V", 1),
                       (0x90, "C", 0), (0xB0, "C", 1), (0xD0, "Z", 0), (0xF0, "Z", 1)]:
    name = OPCODES[op][0].lower()
    prog = [op, 0x02, 0xA9, 0x11, 0xA0, 0x22]
    case(f"{name} taken", prog, {flag: take}, a=0x00, y=0x22, cycles=3 + 2)
    case(f"{name} not taken", prog, {flag: 1 - take}, a=0x11, y=0x22, cycles=2 + 2 + 2)

# LDX #5 / LDA #0 / loop: CLC / ADC #3 / DEX / BNE loop
case("backward loop", [0xA2, 0x05, 0xA9, 0x00, 0x18, 0x69, 0x03, 0xCA, 0xD0, 0xFA],
     a=15, x=0, Z=1, pc=0x20A, cycles=2 + 2 + 5 * 6 + 4 * 3 + 2)
case("branch forward across a page", [0xD0, 0x10], {"org": 0x02FC, "Z": 0}, pc=0x030E, cycles=4)
case("branch backward across a page", [0xF0, 0xFC], {"org": 0x0300, "Z": 1}, pc=0x02FE, cycles=4)
case("branch -128", [0xD0, 0x80], {"org": 0x0280, "Z": 0}, pc=0x0202, cycles=3)

# --- jumps, subroutines --------------------------------------------------------------

case("jmp abs", [0x4C, 0x00, 0x03], pc=0x0300, cycles=3)
case("jmp (ind)", [0x6C, 0x00, 0x30], {"mem": {0x3000: [0x34, 0x12]}}, pc=0x1234, cycles=5)
case("jmp ($xxFF) wraps in the page", [0x6C, 0xFF, 0x30],
     {"mem": {0x30FF: 0x00, 0x3000: 0x04, 0x3100: 0x05}}, pc=0x0400, cycles=5)
case("jsr pushes the address of its last byte", [0x20, 0x00, 0x03],
     s=0xFD, pc=0x0300, mem={0x1FE: [0x02, 0x02]}, cycles=6)
# JSR $0300 / LDY #$33 / BRK ... $0300: LDA #$44 / RTS
case("jsr/rts", [0x20, 0x00, 0x03, 0xA0, 0x33], {"mem": {0x300: [0xA9, 0x44, 0x60]}},
     a=0x44, y=0x33, s=0xFF, pc=0x0205, mem={0x1FE: [0x02, 0x02]}, cycles=6 + 2 + 6 + 2)
# BRK / pad / LDA #$77 ... handler at $0400: INX / RTI
_brk = {"I": 0, "C": 1, "brk": False,
        "mem": {0xFFFE: [0x00, 0x04], 0x400: [0xE8, 0x40]}}
case("brk pushes PC+2 and P with B", [0x00, 0xEA, 0xA9, 0x77], dict(_brk, stop_at=0x400),
     why="stop", pc=0x0400, s=0xFC, I=1, B=0, C=1, mem={0x1FD: [0x31, 0x02, 0x02]}, cycles=7)
case("brk/rti", [0x00, 0xEA, 0xA9, 0x77], dict(_brk, stop_at=0x204),
     why="stop", a=0x77, x=1, s=0xFF, I=0, C=1, pc=0x204, cycles=7 + 2 + 6 + 2)
case("rti ignores B, no +1", [0x40], {"s": 0xFC, "B": 0, "mem": {0x1FD: [0xFF, 0x34, 0x12]}},
     pc=0x1234, s=0xFF, p=0xEF, cycles=6)

# --- stack, transfers, flags ------------------------------------------------------------

case("pha/pla", [0x48, 0xA9, 0x00, 0x68], {"a": 0x5A}, a=0x5A, s=0xFF, Z=0, mem={0x1FF: 0x5A},
     cycles=3 + 2 + 4)
case("pla sets N", [0xA9, 0x80, 0x48, 0xA9, 0x00, 0x68], a=0x80, N=1, Z=0)
case("pla sets Z", [0x48, 0xA9, 0x01, 0x68], {"a": 0x00}, a=0x00, Z=1)
case("pha wraps $0100 -> $01FF", [0x48, 0x68], {"a": 0x12, "s": 0x00},
     s=0x00, a=0x12, mem={0x100: 0x12})
case("php pushes B set", [0x08], {"N": 1, "C": 1, "B": 0}, s=0xFE, mem={0x1FF: 0xB5}, cycles=3)
case("plp ignores B (clear)", [0x28], {"s": 0xFE, "B": 0, "mem": {0x1FF: 0xFF}},
     s=0xFF, p=0xEF, cycles=4)
case("plp ignores B (set)", [0x28], {"s": 0xFE, "B": 1, "N": 1, "C": 1, "mem": {0x1FF: 0x00}},
     p=0x30)
case("txs (no flags)", [0xA2, 0x00, 0x9A], s=0x00, Z=1)
case("txs/tsx", [0xA2, 0x80, 0x9A, 0xA2, 0x00, 0xBA], x=0x80, s=0x80, N=1, Z=0)
case("tsx zero", [0xBA], {"s": 0x00}, x=0x00, Z=1)
case("tax/tay", [0xAA, 0xA8], {"a": 0x81}, x=0x81, y=0x81, N=1, cycles=4)
case("txa", [0x8A], {"a": 0x55, "x": 0x00}, a=0x00, Z=1)
case("tya", [0x98], {"a": 0x55, "y": 0x7F, "N": 1}, a=0x7F, N=0, Z=0)
case("sec/sed/sei", [0x38, 0xF8, 0x78], {"I": 0}, C=1, D=1, I=1, cycles=6)
case("clc/cld/cli/clv", [0x18, 0xD8, 0x58, 0xB8], {"C": 1, "D": 1, "I": 1, "V": 1},
     C=0, D=0, I=0, V=0, cycles=8)
case("nop", [0xEA], {"a": 1, "x": 2, "y": 3}, a=1, x=2, y=3, s=0xFF, p=0x24, pc=0x201, cycles=2)

# --- programs ------------------------------------------------------------------------------

# 16-bit sum of the 4 words at $3000 into $10/$11:
#   0200 LDA #0 / STA $10 / STA $11 / LDX #0
#   0208 loop: CLC / LDA $10 / ADC $3000,X / STA $10 / LDA $11 / ADC $3001,X / STA $11
#   0217 INX / INX / CPX #8 / BNE loop
_words = [0x1234, 0xFEDC, 0x0F0F, 0x8001]
case("program: 16-bit sum", [
    0xA9, 0x00, 0x85, 0x10, 0x85, 0x11, 0xA2, 0x00,
    0x18, 0xA5, 0x10, 0x7D, 0x00, 0x30, 0x85, 0x10, 0xA5, 0x11, 0x7D, 0x01, 0x30, 0x85, 0x11,
    0xE8, 0xE8, 0xE0, 0x08, 0xD0, 0xEB],
    {"mem": {0x3000: [b for w in _words for b in (w & 0xFF, w >> 8)]}},
    mem={0x10: [0x20, 0xA0]}, x=8, Z=1, C=1, pc=0x21D, cycles=10 + 4 * 28 + 3 * 3 + 2)

# Copy 32 bytes from ($F0) = $30F0 to ($F2) = $4000:
#   0200 LDY #0 / loop: LDA ($F0),Y / STA ($F2),Y / INY / CPY #$20 / BNE loop
_src = [(i * 7 + 3) & 0xFF for i in range(32)]
case("program: block copy with (zp),y", [
    0xA0, 0x00, 0xB1, 0xF0, 0x91, 0xF2, 0xC8, 0xC0, 0x20, 0xD0, 0xF7],
    {"mem": {0xF0: [0xF0, 0x30, 0x00, 0x40], 0x30F0: _src}},
    mem={0x4000: _src, 0x4020: 0x00}, y=0x20, Z=1, C=1, cycles=2 + 32 * 18 + 16 - 1)

# $22/$23 = $20 * $21 (shift and add), as a subroutine:
#   0200 JSR mul / BRK
#   0204 mul: LDA #0 / LDX #8
#   0208 loop: LSR $20 / BCC skip / CLC / ADC $21
#   020F skip: ROR A / ROR $22 / DEX / BNE loop / STA $23 / RTS
case("program: 8x8 multiply", [
    0x20, 0x04, 0x02, 0x00,
    0xA9, 0x00, 0xA2, 0x08,
    0x46, 0x20, 0x90, 0x03, 0x18, 0x65, 0x21,
    0x6A, 0x66, 0x22, 0xCA, 0xD0, 0xF3, 0x85, 0x23, 0x60],
    {"mem": {0x20: [200, 250]}},
    mem={0x20: [0x00, 250, 0x50, 0xC3]}, x=0, s=0xFF, pc=0x203)


def run_case(code, setup, expect):
    cpu = CPU6502()
    org = setup.get("org", ORG)
    for adr, v in setup.get("mem", {}).items():
        cpu.load(adr, v if isinstance(v, list) else [v])
    cpu.load(org, code)
    cpu.reset(org)
    for k, v in setup.items():
        if k not in ("org", "mem", "stop_at", "brk"):
            setattr(cpu, k, v)
    why = cpu.run(10000, setup.get("stop_at"), setup.get("brk", True))
    errs = []
    if why != expect.get("why", "brk"):
        errs.append(f"stopped by {why} at ${cpu.pc:04X}")
    for k, v in expect.items():
        if k == "why":
            continue
        if k == "mem":
            for adr, vals in v.items():
                vals = vals if isinstance(vals, list) else [vals]
                got = list(cpu.mem[adr:adr + len(vals)])
                if got != vals:
                    errs.append(f"mem ${adr:04X}: " + " ".join(f"{b:02X}" for b in got)
                                + ", expected " + " ".join(f"{b:02X}" for b in vals))
        elif getattr(cpu, k) != v:
            errs.append(f"{k} = ${getattr(cpu, k):02X}, expected ${v:02X}")
    return errs


# --- cases that are not one program --------------------------------------------------------

def t_opcode_count():
    errs = []
    if len(OPCODES) != 151:
        errs.append(f"{len(OPCODES)} documented opcodes, expected 151")
    for op in range(256):
        cpu = CPU6502()
        cpu.mem[0x1234] = op
        cpu.reset(0x1234)
        try:
            cpu.step()
            raised = False
        except IllegalOpcode as e:
            raised = True
            if e.opcode != op or e.address != 0x1234 or f"${op:02X}" not in str(e) \
                    or "$1234" not in str(e) or cpu.pc != 0x1234:
                errs.append(f"exception for ${op:02X}: {e} (pc ${cpu.pc:04X})")
        if raised == (op in OPCODES):
            errs.append(f"opcode ${op:02X}: raised={raised}")
    return errs


def t_p_property():
    cpu = CPU6502()
    errs = []
    cpu.p = 0x00
    if cpu.p != 0x20:
        errs.append(f"p = $00 reads ${cpu.p:02X}")
    cpu.p = 0xFF
    if cpu.p != 0xFF or (cpu.N, cpu.V, cpu.B, cpu.D, cpu.I, cpu.Z, cpu.C) != (1,) * 7:
        errs.append(f"p = $FF reads ${cpu.p:02X}")
    cpu.p = 0x81
    if (cpu.N, cpu.V, cpu.B, cpu.D, cpu.I, cpu.Z, cpu.C) != (1, 0, 0, 0, 0, 0, 1):
        errs.append("p = $81: wrong flags")
    return errs


def t_reset():
    cpu = CPU6502()
    cpu.s, cpu.I, cpu.D, cpu.cycles = 0x12, 0, 1, 99
    cpu.reset(0x1234)
    got = (cpu.pc, cpu.s, cpu.I, cpu.D, cpu.cycles)
    return [] if got == (0x1234, 0xFF, 1, 0, 0) else [f"after reset: {got}"]


def t_trace_and_limit():
    cpu = CPU6502()
    seen = []
    cpu.trace = lambda pc, op: seen.append((pc, op))
    cpu.load(0x0200, [0xEA, 0x4C, 0x00, 0x02])  # NOP / JMP $0200
    cpu.reset(0x0200)
    errs = []
    why = cpu.run(5)
    if why != "limit" or cpu.cycles != 3 * 2 + 2 * 3:
        errs.append(f"run(5): {why}, {cpu.cycles} cycles")
    if seen != [(0x200, 0xEA), (0x201, 0x4C)] * 2 + [(0x200, 0xEA)]:
        errs.append(f"trace: {seen}")
    if cpu.run(10, stop_at=[0x0201]) != "stop" or cpu.pc != 0x0201:
        errs.append("stop_at")
    return errs


FUNCS = [t_opcode_count, t_p_property, t_reset, t_trace_and_limit]


def check():
    ok = True
    for name, code, setup, expect in CASES:
        try:
            errs = run_case(code, setup, expect)
        except Exception as e:      # noqa: BLE001 (IllegalOpcode or a model bug)
            errs = [f"{type(e).__name__}: {e}"]
        for e in errs:
            print(f"FAIL: m6502 {name}: {e}")
            ok = False
    for f in FUNCS:
        for e in f():
            print(f"FAIL: m6502 {f.__name__}: {e}")
            ok = False
    if ok:
        print(f"PASS: m6502 ({len(CASES) + len(FUNCS)} cases)")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check() else 1)
