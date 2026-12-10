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


def run_both(src, name, org=0x0400, dialect="ca65", expect=None, cfg=None, real=False,
             zp_wrap=True):
    """-> list of differences ([] if the same). expect: {6502 address: byte} that the
    6502 must leave (the comparison alone would not see the source misread)."""
    d = tempfile.mkdtemp(prefix="conv6502_")
    files = src if isinstance(src, list) else [(name, src)]
    paths = []
    for n, text in files:                       # (several: ca65 modules, linked)
        paths.append(os.path.join(d, n + ".s"))
        with open(paths[-1], "w", encoding="utf-8") as f:
            f.write(text)
    path = paths if len(paths) > 1 else paths[0]
    cfgpath = None
    if cfg:
        cfgpath = os.path.join(d, name + ".cfg")
        with open(cfgpath, "w", encoding="utf-8") as f:
            f.write(cfg)
    text, stmts, sym, t = conv6502.convert(path, org=org, dialect=dialect, cfg=cfgpath,
                                           real_returns=real, zp_wrap=zp_wrap)
    run_both.sym, run_both.stmts, run_both.t = sym, stmts, t
    if VERBOSE:
        print(text)
    # the 6502
    cpu = m6502.CPU6502()
    for s in stmts:
        b = s.code if s.kind == "ins" else s.data
        cpu.mem[s.addr:s.addr + len(b)] = b
    cpu.reset(t.entry if t.entry is not None else t.ins[0].addr)
    cpu.I = 0                                   # (as the translation starts)
    why = cpu.run(200000)
    if why != "brk":
        return [f"the 6502 did not reach BRK ({why})"]
    bad = [f"${a:04X} = {cpu.mem[a]:02X}, expected {v:02X}" for a, v in (expect or {}).items()
           if cpu.mem[a] != v]
    if bad:
        return ["the source was read wrong: " + ", ".join(bad)]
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
    "decimal": """
        sed
        clc
        lda #$19
        adc #$28
        sta $10
        lda #$99
        adc #$01
        sta $11
        lda #$00
        adc #$00
        sta $12
        sec
        lda #$50
        sbc #$25
        sta $13
        lda #$10
        sbc #$01
        sta $14
        clc
        lda #$00
        sbc #$01
        sta $15
        lda #0
        rol a
        sta $16
        cld
        clc
        lda #$45
        adc #$45
        sta $17
        sed
        clc
        lda #1
        php
        pla
        sta $18
        cld
        lda #1
        clc
        brk
""",
    "zp_wrap": """
        lda #$AB
        sta $00
        lda #$CD
        sta $7F
        ldx #$FF
        lda $01,x
        sta $10
        ldy #$80
        ldx $FF,y
        stx $11
        ldx #$F0
        lda #$EE
        sta $20,x
        inc $20,x
        brk
""",
    "jmp_bug": """
        lda #<target
        sta $02FF
        lda #>target
        sta $0200
        lda #0
        sta $0300
        jmp ($02FF)
        brk
target: lda #$77
        sta $10
        brk
""",
    "code_read": """
        lda patch+1
        sta $10
patch:  lda #$12
        sta $11
        brk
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
    # flags across JSR and RTS (what a routine leaves, what passes through it)
    "call_flags": """
        jsr setc        ; C = 1 from a compare in the routine
        lda #0
        adc #0
        sta $10
        sec
        jsr keepc       ; C goes through a routine that does not touch it
        lda #0
        adc #0
        sta $11
        clc
        jsr keepc
        lda #5
        adc #0
        sta $12
        jsr cmpit       ; Z and C from inside
        beq z1
        lda #$EE
        sta $13
z1:     bcc c1
        lda #$CC
        sta $14
c1:     ldx #3
        jsr dec2        ; N and Z of a DEX inside
        bne n1
        lda #$11
        sta $15
n1:     jsr outer       ; nested: C from the inner routine
        lda #0
        rol a
        sta $16
        ldx #$80
        jsr keepc       ; N from before the call
        bmi m1
        lda #$22
        sta $17
m1:     jsr cmplt       ; a compare and BCC inside a routine, C wanted after it
        bcs e1
        lda #$33
        sta $18
e1:     brk
setc:   lda #$80
        cmp #$10
        rts
keepc:  ldy #7
        rts
cmpit:  lda #$42
        cmp #$42
        rts
dec2:   dex
        dex
        rts
outer:  jsr inner
        rts
inner:  sec
        lda #1
        sbc #2
        rts
cmplt:  lda #3
        cmp #5
        bcc l1
        lda #9
l1:     rts
""",
}


# The other dialects: what is theirs, with the same comparison
DIALECT_PROGRAMS = {
    "dasm": ("dasm", r"""
        processor 6502
        seg code
        org $0400
CHAR    equ 'A
TABLE   = $0300
start   ldx #0
.loop   lda msg,x
        beq .done
        sta TABLE,x
        inx
        bne .loop
.done   SUBROUTINE
        jsr double
        sta $10
        lda #[2+3]*4
        sta $11
        lda #>words
        sta $12
        lda #<words
        sta $13
        REPEAT 3
        inc $14
        REPEND
        IF CHAR == $41
        lda #1
        ELSE
        lda #2
        ENDIF
        sta $15
        MAC store
        lda #{1}
        sta {2}
        ENDM
        store $5A, $16
        lda.w $0010             ; forced absolute
        sta $17
        lda #017                ; octal
        sta $18
        brk
double  SUBROUTINE
        asl
.x      rts
msg     dc.b "HI",0
words   dc.w $1234, start
        hex 01 02 FF
        ds 3, $EE
""", {0x10: 0, 0x11: 0x14, 0x12: 0x04, 0x13: 0x3B, 0x14: 3, 0x15: 1, 0x16: 0x5A,
          0x18: 0x0F, 0x300: 0x48, 0x301: 0x49, 0x43B: 0x34, 0x43C: 0x12, 0x43E: 0x04,
          0x43F: 1, 0x441: 0xFF, 0x442: 0xEE}),
    "beebasm": ("beebasm", r"""
\ beebasm test
ORG &0400
.start
    LDX #0
.loop LDA msg,X : BEQ done : STA &0300,X : INX : BNE loop
.done
    JSR double : STA &10
    LDA #LO(words) : STA &11
    LDA #HI(words) : STA &12
    FOR n, 0, 2
      INC &13
    NEXT
    FOR n, 1, 3 : LDA #n*2 : STA &20+n : NEXT
    { .x : LDA #7 : STA &14 : JMP x2 : .x2 }
    IF 3*2 = 6
      LDA #1
    ELSE
      LDA #2
    ENDIF
    STA &15                  ; a comment
    LDA #P% AND &FF : STA &16
    LDA #ASC("Z") : STA &17
    BRK
.double ASL A : RTS
.msg EQUS "HI", 0
.words EQUW &1234, start
    EQUB 1, 2, &FF
    SKIP 3
SAVE "TEST", start, P%
""", {0x11: 0x45, 0x12: 0x04, 0x13: 3, 0x14: 7, 0x15: 1, 0x17: 0x5A, 0x21: 2, 0x22: 4,
          0x23: 6, 0x300: 0x48, 0x301: 0x49, 0x445: 0x34, 0x446: 0x12, 0x449: 1}),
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


COMMENTS = {   # dialect: (source, comments that the output must keep)
    "ca65": ("""; the header
CHROUT = $FFD2          ; print a character

; a routine
start:                  ; the entry
        lda #1          ; one
        brk
msg:    .byte 1         ; data
""", ["; the header", "_CHROUT = 0xFFD2", "; print a character", "; a routine",
      "; start:                  ; the entry", "; lda #1          ; one",
      "; msg:    .byte 1         ; data"]),
    "dasm": ("""; the header
        org $0400
start   lda #1          ; one
        ; indented
        brk
""", ["; the header", "        ; indented", "; start   lda #1          ; one"]),
    "beebasm": (r"""\ the header
ORG &0400
.start          \ the entry
    LDA #1 : BRK  ; done
""", ["; the header", "; the entry", "; done"]),
}


# The values that show each fix (the comparison alone would also pass a
# front-end that read the source wrong)
EXPECT = {"decimal": {0x10: 0x47, 0x11: 0x00, 0x12: 0x01, 0x13: 0x25, 0x14: 0x09, 0x15: 0x98,
                      0x16: 0x00, 0x17: 0x8A},
          "zp_wrap": {0x10: 0xEF, 0x11: 0xCD},
          "jmp_bug": {0x10: 0x77},
          "code_read": {0x10: 0x12, 0x11: 0x12}}


CFG = """# a PET style configuration
MEMORY {
    ZP:       file = "", start = $0002, size = $001A, define = yes;
    LOADADDR: file = %O, start = %S - 2, size = $0002;
    MAIN:     file = %O, start = %S, size = $8000 - %S;
}
SEGMENTS {
    ZEROPAGE: load = ZP,       type = zp;
    LOADADDR: load = LOADADDR, type = ro;
    EXEHDR:   load = MAIN,     type = ro, optional = yes;
    CODE:     load = MAIN,     type = rw;
    RODATA:   load = MAIN,     type = ro, optional = yes;
    BSS:      load = MAIN,     type = bss, define = yes;
}
"""

CFG_SRC = """
        .segment "ZEROPAGE"
ptr:    .res 2
cnt:    .res 1
        .segment "LOADADDR"
        .word $0401
        .segment "EXEHDR"
        .word next, 10
        .byte $9E, "1037", 0    ; SYS 1037
next:   .word 0
        .segment "CODE"
start:  lda #<msg
        sta ptr
        lda #>msg
        sta ptr+1
        ldy #0
:       lda (ptr),y
        sta buf,y
        beq :+
        iny
        bne :-
:       sty cnt
        lda #<__BSS_SIZE__
        sta $10
        brk
        .segment "RODATA"
msg:    .byte "HELLO", 0
        .segment "BSS"
buf:    .res 16
"""


def check_cfg():
    """Segments placed by an ld65 configuration."""
    errs = run_both(CFG_SRC, "cfg", org=0x0401, cfg=CFG,
                    expect={0x02: 0x28, 0x03: 0x04, 0x04: 5, 0x10: 16})
    sym = run_both.sym
    want = {"ptr": 0x02, "cnt": 0x04, "start": 0x040D, "msg": 0x0428, "buf": 0x042E,
            "__BSS_RUN__": 0x042E, "__BSS_SIZE__": 16, "__ZP_START__": 2}
    for k, v in want.items():
        if sym.get(k) != v:
            errs.append(f"{k} = {sym.get(k)}, expected {v:#x}")
    return errs


PET_SRC = """
; the PET support library (sw/include/conv6502/pet.s)
CHROUT = $FFD2
GETIN  = $FFE4
start:  ldx #0
@p:     lda msg,x
        beq @k
        jsr CHROUT
        inx
        bne @p
@k:     jsr GETIN
        beq @k
        jsr CHROUT              ; the key, echoed
        lda #$51                ; a ball, into the screen memory
        sta $8000+120
        lda #$D1                ; reversed
        sta $8000+121
        lda #$0C
        sta $E84C               ; the graphics set
        rts
msg:    .byte 147, "HELLO", 13, 0
"""


PET_IRQ_SRC = """
CINV = $0090
start:  sei
        lda CINV
        sta old
        lda CINV+1
        sta old+1
        lda #<irq
        sta CINV
        lda #>irq
        sta CINV+1
        cli
        ldx #$33                ; X must survive the interrupts
wait:   lda count
        cmp #5
        bcc wait
        sei
        lda old                 ; the vector back
        sta CINV
        lda old+1
        sta CINV+1
        cli
        stx $11
        lda #$51
        sta $8000
        rts
irq:    inc count               ; the program's interrupt routine
        lda #$EE                ; (A comes back from the stack)
        jmp (old)
count:  .byte 0
old:    .word 0
"""


def run_pet(src, keys=b"", steps=(300000, 400000), platform="pet", dialect="ca65",
            real=False):
    """A program with --support on the Tang Nano 9K model -> (model, symbols, 6502 symbols)."""
    import tang9k_model
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, "prog.s")
    with open(path, "w", encoding="utf-8") as f:
        f.write(src)
    text, _, sym6, _ = conv6502.convert(path, platform=platform, support=True,
                                        dialect=dialect, real_returns=real)
    a = Assembler()
    words, sym = a.run(text)
    m = tang9k_model.Tang9K()
    m.load(words, a.entry)
    m.run_for(steps[0])
    if keys:
        m.type_keys(keys)
    m.run_for(steps[1])
    return m, sym, sym6


def ends_in_exit(m, sym):
    ex, pcs = sym["SUP_EXIT"], set()
    for _ in range(30000):
        m.tick()
        pcs.add(m.r[7])
    return any(ex <= pc <= ex + 4 for pc in pcs)


def check_support_irq():
    """The program's interrupt routine (CINV), chained with JMP (old)."""
    m, sym, sym6 = run_pet(PET_IRQ_SRC)
    errs = []
    if m.mem[0x5000 + sym6["count"]] < 5:
        errs.append(f"the routine ran {m.mem[0x5000 + sym6['count']]} times")
    if m.mem[0x5000 + 0x11] != 0x33:
        errs.append(f"X after the interrupts: {m.mem[0x5000 + 0x11]:02X}")
    if m.screen()[2][0] != 0x0A09:
        errs.append("no ball at the end")
    if not ends_in_exit(m, sym):
        errs.append("the program does not end in sup_exit")
    return errs


PET_KBD_SRC = """
; the keyboard read through the PIA matrix, as games do
start:  lda #4                  ; row 4
        sta $E810
        lda $E812
        and #$01                ; A: row 4, bit 0 (0 = pressed)
        bne start
        lda #$01                ; A, into the screen
        sta $8000
@up:    lda $E812               ; until it is released
        and #$01
        beq @up
        lda #9                  ; row 9: STOP is bit 4
        sta $E810
        lda $E812
        sta $10
        rts
"""


def check_support_kbd():
    """The PET keyboard matrix from the PS/2 keys."""
    import firmware_check as fc
    m, sym, _ = run_pet(PET_KBD_SRC, keys=fc.text("a"))
    errs = []
    if m.screen()[2][0] != 0x0A01 | 0x40:
        errs.append(f"the A pressed was not seen: {m.screen()[2][0]:04X}")
    if m.mem[0x5000 + 0x10] != 0xFF:
        errs.append(f"row 9 with no key: {m.mem[0x5000 + 0x10]:02X}")
    if not ends_in_exit(m, sym):
        errs.append("the program does not end in sup_exit")
    return errs


BBC_SRC = r"""
\ the BBC support library (sw/include/conv6502/bbc.s)
oswrch = &FFEE
osbyte = &FFF4
osword = &FFF1
ORG &1900
.start
    LDA #22 : JSR oswrch : LDA #7 : JSR oswrch      \ MODE 7
    LDX #0
.loop LDA msg,X : BEQ done : JSR oswrch : INX : BNE loop
.done
    LDA #19 : JSR osbyte                            \ the vertical sync
    LDA #&81 : STA &7C00+80                         \ red
    LDA #ASC("R") : STA &7C00+81
    LDA #&92 : STA &7C00+82                         \ green graphics
    LDA #&7F : STA &7C00+83
    LDA #&35 : STA &7C00+84
.wk LDA #129 : LDX #(-98 AND &FF) : LDY #&FF : JSR osbyte : CPX #&FF : BNE wk
    LDA #ASC("Z") : JSR oswrch                      \ INKEY-98 is Z
    LDX #LO(snd) : LDY #HI(snd) : LDA #7 : JSR osword
    RTS
.msg EQUS "HELLO", 13, 10, 0
.snd EQUW 1, -15, 89, 20
SAVE "T", start, P%
"""

BBC_EV_SRC = r"""
\ the vertical sync event, the system VIA and its keyboard
osbyte = &FFF4
evntv = &220
ORG &1900
.start
    LDA #LO(event) : STA evntv : LDA #HI(event) : STA evntv+1
    LDA #14 : LDX #4 : JSR osbyte                   \ the event on
.w  LDA count : CMP #5 : BCC w
    LDA #13 : LDX #4 : JSR osbyte                   \ and off
    LDA #2 : STA &FE4D                              \ CA1: the vertical sync
.v  LDA &FE4D : AND #2 : BEQ v
    LDA #&61 : STA &FE4F                            \ the Z key, at the VIA
.k  LDA &FE4F : BPL k
    LDA #1 : STA &70
    RTS
.event INC count : RTS
.count EQUB 0
SAVE "E", start, P%
"""


BBC_IRQ_SRC = r"""
\ the user VIA timers and IRQ1V, *FX, OSBYTE 4 and 132, BRK and BRKV
osbyte = &FFF4 : oscli = &FFF7
irq1v = &204 : brkv = &202
ORG &1900
.start
    SEI
    LDA irq1v : STA old : LDA irq1v+1 : STA old+1
    LDA #LO(irq) : STA irq1v : LDA #HI(irq) : STA irq1v+1
    CLI
    LDA #&40 : STA &FE6B                       \ T1 free running
    LDA #LO(10000) : STA &FE64 : LDA #HI(10000) : STA &FE65
    LDA #&C0 : STA &FE6E                       \ T1's interrupt on
.w  LDA count : CMP #10 : BCC w
    LDA #&40 : STA &FE6E                       \ and off
    LDA #LO(30000) : STA &FE68 : LDA #HI(30000) : STA &FE69
.t2 LDA &FE6D : AND #&20 : BEQ t2              \ T2, once
    LDA #1 : STA &71
    LDX #LO(fx) : LDY #HI(fx) : JSR oscli      \ *FX 4,1
    LDA #4 : LDX #0 : LDY #0 : JSR osbyte : STX &72
    LDA #132 : JSR osbyte : STY &73            \ HIMEM
    LDA #LO(brk) : STA brkv : LDA #HI(brk) : STA brkv+1
    BRK : EQUB 42 : EQUS "Oops" : EQUB 0
.brk LDY #0 : LDA (&FD),Y : STA &74
    LDX #&FD : TXS : RTS                       \ the stack as at the start: back
.irq LDA &FE64 : INC count : LDA &FC : RTI
.count EQUB 0
.old EQUW 0
.fx EQUS "*FX 4,1", 13
SAVE "T2", start, P%
"""

BBC_BRK_SRC = r"""
\ BRK with nobody in BRKV: the message, and the end
ORG &1900
.start
    BRK : EQUB 1 : EQUS "No room" : EQUB 0
SAVE "B", start, P%
"""


def check_support_bbc_irq():
    """The user VIA's T1 (the board's timer) and T2 with IRQ1V, *FX in OSCLI,
    OSBYTE 4 and 132, BRK through BRKV and without it."""
    errs = []
    m, sym, sym6 = run_pet(BBC_IRQ_SRC, platform="bbc", dialect="beebasm",
                           steps=(600000, 600000))
    got = [m.mem[0x6000 + a] for a in (0x71, 0x72, 0x73, 0x74)]
    if m.mem[0x6000 + sym6["count"]] < 10:
        errs.append(f"T1 interrupts: {m.mem[0x6000 + sym6['count']]}")
    if got != [1, 1, 0x7C, 42]:
        errs.append(f"T2, *FX 4,1, HIMEM, BRK: {[hex(x) for x in got]}")
    if not ends_in_exit(m, sym):
        errs.append("the program does not end in sup_exit")
    m, sym, _ = run_pet(BBC_BRK_SRC, platform="bbc", dialect="beebasm")
    row = "".join(chr(c & 0x7F) for c in m.screen()[3][:7])
    if row != "No room":
        errs.append(f"BRK without BRKV: {row!r}")
    if not ends_in_exit(m, sym):
        errs.append("BRK without BRKV does not end in sup_exit")
    return errs


BBC_DISK_SRC = r"""
\ the BBC's files: OSFILE, OSFIND, OSBPUT, OSBGET, OSARGS, OSGBPB, OSBYTE &7F,
\ *SAVE, *LOAD, *DELETE and a filing system error through BRKV
osfile = &FFDD : osfind = &FFCE : osbget = &FFD7 : osbput = &FFD4
osargs = &FFDA : osgbpb = &FFD1 : oscli = &FFF7 : osbyte = &FFF4
ORG &1900
.start
    LDX #0
.f  TXA : STA &3000,X : INX : CPX #16 : BNE f
    LDX #LO(blk) : LDY #HI(blk) : LDA #0 : JSR osfile       \ save &3000-&300F
    LDA #0 : LDX #15
.z  STA &3000,X : DEX : BPL z
    LDA #1 : STA blk+6                                      \ at its own address
    LDX #LO(blk) : LDY #HI(blk) : LDA #&FF : JSR osfile
    LDA blk+10 : STA len : LDA blk+2 : STA ld : LDA blk+3 : STA ld+1
    LDX #LO(blk2) : LDY #HI(blk2) : LDA #5 : JSR osfile : STA miss
    LDX #LO(ntext) : LDY #HI(ntext) : LDA #&80 : JSR osfind : STA h
    TAY : LDA #ASC("A") : JSR osbput : LDA #ASC("B") : JSR osbput
    LDA #ASC("C") : JSR osbput
    LDA #0 : LDY h : JSR osfind                             \ close
    LDX #LO(ntext) : LDY #HI(ntext) : LDA #&40 : JSR osfind : STA h
    LDY h : LDX #&70 : LDA #2 : JSR osargs                  \ EXT at &70
    LDX #0
.g  LDY h : JSR osbget : BCS ge : STA rd,X : INX : BNE g
.ge STX nrd : STA eofa
    LDX h : LDA #&7F : JSR osbyte : STX eofx
    LDA #1 : STA &74 : LDA #0 : STA &75 : STA &76 : STA &77
    LDY h : LDX #&74 : LDA #1 : JSR osargs                  \ PTR = 1
    LDY h : JSR osbget : STA again
    LDA #0 : LDY h : JSR osfind
    LDX #LO(ntext) : LDY #HI(ntext) : LDA #&40 : JSR osfind : STA h
    STA gblk
    LDX #LO(gblk) : LDY #HI(gblk) : LDA #4 : JSR osgbpb    \ read 5 (there are 3)
    PHP : PLA : AND #1 : STA gc
    LDA #0 : LDY h : JSR osfind
    LDX #LO(csave) : LDY #HI(csave) : JSR oscli             \ *SAVE MEM 3000 +4
    LDX #LO(cload) : LDY #HI(cload) : JSR oscli             \ *LOAD MEM 3100
    LDX #LO(cdel) : LDY #HI(cdel) : JSR oscli               \ *DELETE TEXT
    LDX #LO(blk3) : LDY #HI(blk3) : LDA #5 : JSR osfile : STA gone
    LDX #LO(blkr) : LDY #HI(blkr) : LDA #0 : JSR osfile     \ RAM:R
    LDA #0 : STA &3000 : STA &3001
    LDX #LO(blkr) : LDY #HI(blkr) : LDA #&FF : JSR osfile
    LDA &3001 : STA ramok
    LDX #LO(nmiss) : LDY #HI(nmiss) : LDA #&40 : JSR osfind : STA h0
    LDA #LO(handler) : STA &202 : LDA #HI(handler) : STA &203
    LDX #LO(blk2) : LDY #HI(blk2) : LDA #&FF : JSR osfile   \ File not found
    LDA #&EE : STA errn                                     \ (not here)
    RTS
.handler
    LDY #0 : LDA (&FD),Y : STA errn
    RTI
.blk   EQUW ndata : EQUD &3000 : EQUD &3456 : EQUD &3000 : EQUD &3010
.blk2  EQUW nmiss : EQUD 0 : EQUD 0 : EQUD 0 : EQUD 0
.blk3  EQUW ntext : EQUD 0 : EQUD 0 : EQUD 0 : EQUD 0
.blkr  EQUW nram : EQUD &3000 : EQUD 0 : EQUD &3000 : EQUD &3004
.nram  EQUS "RAM:R", 13
.ramok EQUB 0
.gblk  EQUB 0 : EQUD &3200 : EQUD 5 : EQUD 0
.ndata EQUS "DATA", 13
.ntext EQUS ":0.$.TEXT", 13
.nmiss EQUS "NOPE", 13
.csave EQUS "SAVE MEM 3000 +4", 13
.cload EQUS "LOAD MEM 3100", 13
.cdel  EQUS "DELETE TEXT", 13
.len   EQUB 0
.ld    EQUW 0
.miss  EQUB &AA
.h     EQUB 0
.h0    EQUB &AA
.nrd   EQUB 0
.eofa  EQUB 0
.eofx  EQUB 0
.again EQUB 0
.gc    EQUB 0
.gone  EQUB &AA
.errn  EQUB 0
.rd    SKIP 8
"""


def check_support_bbcdisk():
    """The BBC's files on the model's flash (bbcdisk.s)."""
    m, sym, sym6 = run_pet(BBC_DISK_SRC, platform="bbc", dialect="beebasm",
                           steps=(300000, 3000000))
    b = 0x6000
    mem = m.mem

    def at(name, n=1):
        return bytes(mem[b + sym6[name]:b + sym6[name] + n])
    errs = []
    if not ends_in_exit(m, sym):
        errs.append(f"the program does not end in sup_exit (PC {m.r[7]:06o})")
    if bytes(mem[b + 0x3000:b + 0x3010]) != bytes(range(16)) or at("len") != b"\x10" \
            or at("ld", 2) != b"\x00\x30":
        errs.append(f"OSFILE save and load: {bytes(mem[b + 0x3000:b + 0x3010])!r} "
                    f"length {at('len')!r} load {at('ld', 2)!r}")
    if at("miss") != b"\x00" or at("gone") != b"\x00" or at("h0") != b"\x00":
        errs.append(f"not there: OSFILE 5 {at('miss')!r}, after *DELETE {at('gone')!r}, "
                    f"OSFIND {at('h0')!r}")
    if at("h") != b"\x11" or at("rd", 3) != b"ABC" or at("nrd") != b"\x03" \
            or at("eofa") != b"\xfe" or at("eofx") != b"\xff":
        errs.append(f"OSFIND/OSBGET: handle {at('h')!r}, {at('rd', 3)!r} ({at('nrd')!r}), "
                    f"end A {at('eofa')!r} EOF# {at('eofx')!r}")
    if bytes(mem[b + 0x70:b + 0x74]) != b"\x03\x00\x00\x00" or at("again") != b"B":
        errs.append(f"OSARGS: EXT {bytes(mem[b + 0x70:b + 0x74])!r}, after PTR=1 {at('again')!r}")
    if bytes(mem[b + 0x3200:b + 0x3203]) != b"ABC" or at("gc") != b"\x01":
        errs.append(f"OSGBPB: {bytes(mem[b + 0x3200:b + 0x3203])!r}, C {at('gc')!r}")
    if bytes(mem[b + 0x3100:b + 0x3104]) != bytes(range(4)):
        errs.append(f"*SAVE and *LOAD: {bytes(mem[b + 0x3100:b + 0x3104])!r}")
    if at("ramok") != b"\x01" or bytes(mem[b + 0x3000:b + 0x3001]) != b"\x00":
        errs.append(f"RAM: {at('ramok')!r} {bytes(mem[b + 0x3000:b + 0x3002])!r}")
    if at("errn") != b"\xd6":
        errs.append(f"the error through BRKV: {at('errn')!r}")
    return errs


def check_support_bbc():
    """--support for the BBC on the Tang Nano 9K model: mode 7, OSWRCH, INKEY, SOUND,
    the vertical sync event and the system VIA."""
    import firmware_check as fc
    errs = []
    m, sym, _ = run_pet(BBC_SRC, keys=fc.text("z"), platform="bbc", dialect="beebasm")
    p = m.screen()
    want = {(2, k): 0x0F00 | ord(c) for k, c in enumerate("HELLO")}
    want.update({(3, 0): 0x0F5A, (4, 0): 0x0F20, (4, 1): 0x0C52, (4, 2): 0x0C20,
                 (4, 3): 0x0AFF, (4, 4): 0x0AD5, (4, 5): 0x0AC0})
    for (r, c), v in want.items():
        if p[r][c] != v:
            errs.append(f"VGA row {r} column {c}: {p[r][c]:04X}, expected {v:04X}")
    if (3550, 15) not in [(f, v) for _, f, v in m.sounds]:
        errs.append(f"SOUND: {m.sounds[-3:]}")
    if not ends_in_exit(m, sym):
        errs.append("the program does not end in sup_exit")
    m, sym, sym6 = run_pet(BBC_EV_SRC, keys=fc.text("z"), platform="bbc", dialect="beebasm")
    if m.mem[0x6000 + sym6["count"]] < 5:
        errs.append(f"the event ran {m.mem[0x6000 + sym6['count']]} times")
    if m.mem[0x6000 + 0x70] != 1:
        errs.append("the system VIA: the vertical sync or the Z key not seen")
    if not ends_in_exit(m, sym):
        errs.append("the event program does not end in sup_exit")
    return errs


PET_DISK_SRC = """
; the PET's files: OPEN, CHKOUT, CHROUT, CLOSE, CHKIN, CHRIN with ST, channel
; 15, SAVE and LOAD, S0: and the directory "$" (parameters at TXTPTR)
TXTPTR = $77
ST     = $96
TXTTAB = $28
VARTAB = $2A
EAL    = $C9
OPEN   = $FFC0
CLOSE  = $FFC3
CHKIN  = $FFC6
CHKOUT = $FFC9
CLRCHN = $FFCC
CHRIN  = $FFCF
CHROUT = $FFD2
LOAD   = $FFD5
SAVE   = $FFD8
        .macro  params addr
        lda #<addr
        sta TXTPTR
        lda #>addr
        sta TXTPTR+1
        .endmacro

start:  params o_w              ; OPEN 2,8,2,"0:DATA,S,W"
        jsr OPEN
        ldx #2
        jsr CHKOUT
        ldy #0
@w:     lda msg,y
        beq @wd
        jsr CHROUT
        iny
        bne @w
@wd:    jsr CLRCHN
        params c_2              ; CLOSE 2
        jsr CLOSE
        params o_r              ; OPEN 3,8,3,"DATA"
        jsr OPEN
        ldx #3
        jsr CHKIN
        ldy #0
@r:     jsr CHRIN
        sta buf,y
        iny
        lda ST
        beq @r
        sty count
        sta stend
        jsr CHRIN               ; after the end: a return, ST kept
        sta after
        lda ST
        sta after+1
        jsr CLRCHN
        params c_3
        jsr CLOSE
        params o_x              ; OPEN 4,8,4,"NOPE": 62
        jsr OPEN
        params o_15             ; OPEN 15,8,15
        jsr OPEN
        ldx #15
        jsr CHKIN
        ldy #0
@s:     jsr CHRIN
        sta stat,y
        iny
        lda ST
        beq @s
        jsr CLRCHN
        params c_4
        jsr CLOSE
        params c_15
        jsr CLOSE
        ldx #15                 ; SAVE "PRG",8 from TXTTAB to VARTAB
@f:     txa
        sta $3000,x
        dex
        bpl @f
        lda #$00
        sta TXTTAB
        sta VARTAB
        lda #$30
        sta TXTTAB+1
        lda #$30
        sta VARTAB+1
        lda #$10
        sta VARTAB
        params p_save
        jsr SAVE
        ldx #15
        lda #0
@z:     sta $3000,x
        dex
        bpl @z
        params p_load           ; LOAD "PRG",8
        jsr LOAD
        lda EAL
        sta eal
        lda EAL+1
        sta eal+1
        params o_sc             ; OPEN 15,8,15,"S0:DATA"
        jsr OPEN
        params c_15
        jsr CLOSE
        params o_r              ; "DATA" is gone
        jsr OPEN
        params o_15
        jsr OPEN
        ldx #15
        jsr CHKIN
        jsr CHRIN
        sta gone
        jsr CHRIN
        sta gone+1
        jsr CLRCHN
        params c_15
        jsr CLOSE
        params c_3
        jsr CLOSE
        lda #$30                ; SAVE "CARD",9 and LOAD it back
        sta TXTTAB+1
        lda #$31
        sta VARTAB+1
        params p_save9
        jsr SAVE
        ldx #15
        lda #0
@y:     sta $3000,x
        dex
        bpl @y
        params p_load9
        jsr LOAD
        params p_dir            ; LOAD "$",8: at $0401
        jsr LOAD
        rts

msg:    .byte "HELLO, DISK", 13, 0
o_w:    .byte "2,8,2,", 34, "0:DATA,S,W", 34, 0
o_r:    .byte "3,8,3,", 34, "DATA", 34, 0
o_x:    .byte "4,8,4,", 34, "NOPE", 34, 0
o_15:   .byte "15,8,15", 0
o_sc:   .byte "15,8,15,", 34, "S0:DATA", 34, 0
c_2:    .byte "2", 0
c_3:    .byte "3", 0
c_4:    .byte "4", 0
c_15:   .byte "15", 0
p_save: .byte 34, "PRG", 34, ",8", 0
p_load: .byte 34, "PRG", 34, ", 8", 0
p_dir:  .byte 34, "$", 34, ",8", 0
p_save9: .byte 34, "CARD", 34, ",9", 0
p_load9: .byte 34, "CARD", 34, ",9", 0
count:  .byte 0
stend:  .byte 0
after:  .byte 0, 0
eal:    .byte 0, 0
gone:   .byte 0, 0
buf:    .res 32
stat:   .res 40
"""


def check_support_petdisk():
    """The PET's files on the model's flash (petdisk.s)."""
    m, sym, sym6 = run_pet(PET_DISK_SRC, steps=(300000, 3000000))
    b = 0x5000
    mem = m.mem

    def at(name, n):
        return bytes(mem[b + sym6[name]:b + sym6[name] + n])
    errs = []
    if not ends_in_exit(m, sym):
        errs.append(f"the program does not end in sup_exit (PC {m.r[7]:06o})")
    if at("buf", 12) != b"HELLO, DISK\r" or at("count", 1) != b"\x0c":
        errs.append(f"read back: {at('buf', 12)!r}, {at('count', 1)[0]} bytes")
    if at("stend", 1) != b"\x40" or at("after", 2) != b"\r\x40":
        errs.append(f"ST at the end {at('stend', 1)!r}, then {at('after', 2)!r}")
    if not at("stat", 24).startswith(b"62,FILE NOT FOUND,00,00\r"):
        errs.append(f"channel 15: {at('stat', 24)!r}")
    if bytes(mem[b + 0x3000:b + 0x3010]) != bytes(range(16)) or at("eal", 2) != b"\x10\x30":
        errs.append(f"SAVE and LOAD: {bytes(mem[b + 0x3000:b + 0x3010])!r}, EAL {at('eal', 2)!r}")
    if at("gone", 2) != b"62":
        errs.append(f"S0:DATA did not scratch it: {at('gone', 2)!r}")
    card = bytes(m.sd.data.get(0, b""))[:9]
    if card != b"uPD1CARD\0":
        errs.append(f"device 9: the card's slot 0 is {card!r}")
    d = bytes(mem[b + 0x401:b + 0x4C0])
    if b"\"PRG\"" not in d or b"PRG" not in d[d.index(b"\"PRG\"") + 5:] or b"FLASH" not in d:
        errs.append(f"the directory: {d!r}")
    return errs


PET_SOUND_SRC = """
; the PET's sound: the VIA shift register on CB2, free running under T2
start:  lda #125
        sta $E848               ; T2
        lda #15
        sta $E84A               ; one wave a byte
        lda #16
        sta $E84B               ; ACR: shift out under T2: 1 MHz / 16 / 127
        lda #51
        sta $E84A               ; two waves: an octave up
        lda #85
        sta $E84A               ; four
        lda $E84A
        sta back
        lda #0
        sta $E84B               ; silence
        rts
back:   .byte 0
"""


def check_support_petsound():
    """The PET's CB2 sound on the board's voice: FRQ = 25 (T2 + 2) / waves - 1."""
    m, sym, sym6 = run_pet(PET_SOUND_SRC)
    errs = []
    frqs = [f for _, f, v in m.sounds]
    want = [25 * 127 // w - 1 for w in (1, 2, 4)]
    k = 0
    for f in frqs:
        if k < len(want) and f == want[k]:
            k += 1
    if k < len(want):
        errs.append(f"the notes: {frqs}, expected {want} in order")
    if not any(v == 12 for _, _, v in m.sounds) or m.vol != 0:
        errs.append(f"the volume: {[v for _, _, v in m.sounds]}, at the end {m.vol}")
    if m.mem[0x5000 + sym6["back"]] != 85:
        errs.append(f"SR reads {m.mem[0x5000 + sym6['back']]}")
    return errs


def check_support_pet():
    """--support on the Tang Nano 9K model: the screen, CHROUT, GETIN with the
    keyboard, the jiffy clock and the return to sup_exit."""
    import firmware_check as fc
    import tang9k_model
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, "pet.s")
    with open(path, "w", encoding="utf-8") as f:
        f.write(PET_SRC)
    text = conv6502.convert(path, platform="pet", support=True)[0]
    a = Assembler()
    words, sym = a.run(text)
    m = tang9k_model.Tang9K()
    m.load(words, a.entry)
    m.run_for(300000)
    m.type_keys(fc.text("a"))
    m.run_for(400000)
    p = m.screen()
    errs = []
    want = {(2, k): 0x0A00 | ord(c) for k, c in enumerate("HELLO")}
    want.update({(2, 5): 0x0A20, (3, 0): 0x0A41, (5, 0): 0x0A09, (5, 1): 0xA009})
    for (r, c), v in want.items():
        if p[r][c] != v:
            errs.append(f"VGA row {r} column {c}: {p[r][c]:04X}, expected {v:04X}")
    if m.mem[0x5000 + 0x8F] < 20:
        errs.append("the jiffy clock does not go")
    ex, pcs = sym["SUP_EXIT"], set()
    for _ in range(30000):
        m.tick()
        pcs.add(m.r[7])
    if not any(ex <= pc <= ex + 4 for pc in pcs):
        errs.append("the program does not end in sup_exit")
    return errs


MODULES = [("main", """
; a project of two modules, linked as ld65 would
        .importzp ptr                   ; in lib.s, zero page
        .import print, count, ZVAL
        .export msg
start:  lda #<msg
        sta ptr
        lda #>msg
        sta ptr+1
        jsr print
loop:   inc count                       ; (lib.s has a loop too)
        lda count
        cmp #3
        bne loop
        lda ZVAL                        ; imported, not zero page: absolute
        sta $0310
        brk
        .rodata
msg:    .byte "HI", 0
"""), ("lib", """
        .exportzp ptr
        .export print, count
        .export ZVAL = $10
        .import msg
        .zeropage
ptr:    .res 2
        .code
print:  ldy #0
loop:   lda (ptr),y
        beq done
        sta $0300,y
        iny
        bne loop
done:   rts
        .bss
count:  .res 1
""")]


def check_modules():
    """Two ca65 modules: exports, imports (zero page and absolute), each its own
    local names, the segments one after the other."""
    errs = run_both(MODULES, "modules", expect={0x300: ord("H"), 0x301: ord("I")})
    sym = run_both.sym
    st = run_both.stmts
    modes = {x.text.split(";")[0].strip(): x.mode for x in st if x.kind == "ins"}
    if modes.get("sta ptr") != "zp":
        errs.append(f"sta ptr (.importzp): {modes.get('sta ptr')}")
    if modes.get("lda ZVAL") != "abs":
        errs.append(f"lda ZVAL (.import, value $10): {modes.get('lda ZVAL')}")
    if sym.get("m1/loop") is None or sym.get("m2/loop") is None or             sym["m1/loop"] == sym["m2/loop"]:
        errs.append("the two loops are not each their own")
    if not sym["print"] > sym["m1/start"] or not sym["msg"] > sym["print"] or             not sym["count"] > sym["msg"]:
        errs.append("the segments are not one after the other (CODE, RODATA, BSS)")
    return errs


INLINE_SRC = """
; a routine that prints the text after its JSR (it reads its return address)
start:  jsr print
        .byte "HI", 0
        jsr print
        .byte "THERE", 0
        lda #1
        sta $20
        brk
print:  pla                     ; the return address: the JSR's last byte
        sta $F0
        pla
        sta $F1
        ldy #1
@l:     lda ($F0),y
        beq @d
        sta $0300,x
        inx
        iny
        bne @l
@d:     tya                         ; return past the 0
        clc
        adc $F0
        sta $F0
        lda #0
        adc $F1
        pha
        lda $F0
        pha
        rts
"""


def check_real_returns():
    """--real-returns: a routine that reads the text after its JSR; without the
    option it is marked; and every hand-written program also in this mode."""
    errs = run_both(INLINE_SRC, "inline", real=True,
                    expect={0x300 + k: ord(c) for k, c in enumerate("HITHERE")} | {0x20: 1})
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, "inline.s")
    with open(path, "w", encoding="utf-8") as f:
        f.write(INLINE_SRC)
    text, _, _, t = conv6502.convert(path)
    if "convert with --real-returns" not in text or not any("PLA" in n for n in t.notes):
        errs.append("without --real-returns, the routine is not marked")
    for name, src in PROGRAMS.items():
        errs += [f"{name}: {e}" for e in run_both(src, name, expect=EXPECT.get(name), real=True)]
    m, sym, sym6 = run_pet(PET_IRQ_SRC, real=True)
    if m.mem[0x5000 + sym6["count"]] < 5 or not ends_in_exit(m, sym):
        errs.append("the PET interrupt routine with --real-returns")
    m, sym, sym6 = run_pet(BBC_IRQ_SRC, platform="bbc", dialect="beebasm",
                           steps=(600000, 600000), real=True)
    got = [m.mem[0x6000 + a] for a in (0x71, 0x72, 0x73, 0x74)]
    if m.mem[0x6000 + sym6["count"]] < 10 or got != [1, 1, 0x7C, 42] or             not ends_in_exit(m, sym):
        errs.append(f"the BBC interrupts and BRK with --real-returns: {got}")
    return errs


def check_no_zp_wrap():
    """--no-zp-wrap: every program but the one about the wrap gives the same, and zp,X
    is one indexed instruction."""
    errs = []
    for name, src in PROGRAMS.items():
        if name == "zp_wrap":
            continue
        errs += [f"{name}: {e}" for e in run_both(src, name, expect=EXPECT.get(name),
                                                   zp_wrap=False)]
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, "w.s")
    with open(path, "w", encoding="utf-8") as f:
        f.write("        lda $10,x\n        sta $20,y\n        brk\n")
    text = conv6502.convert(path, zp_wrap=False)[0]
    if "B6+0x10(r1)" not in text or "B6+0x20(r2)" not in text:
        errs.append("zp,X / zp,Y are not one indexed instruction")
    return errs


def check_selfmod():
    """A store into the code is marked (the translation cannot follow it)."""
    d = tempfile.mkdtemp(prefix="conv6502_")
    path = os.path.join(d, "m.s")
    with open(path, "w", encoding="utf-8") as f:
        f.write("        lda #$34\n        sta patch+1\npatch:  lda #$12\n        brk\n")
    text, _, _, t = conv6502.convert(path)
    errs = []
    if "*** it writes into the code ($0406)" not in text or not t.notes:
        errs.append("a store into the code is not marked")
    return errs


def check_comments():
    errs = []
    for dialect, (src, want) in COMMENTS.items():
        d = tempfile.mkdtemp(prefix="conv6502_")
        path = os.path.join(d, "c.s")
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)
        text = conv6502.convert(path, dialect=dialect)[0]
        lines = text.splitlines()
        for w in want:
            if not any(w in ln for ln in lines):
                errs.append(f"{dialect}: lost {w!r}")
    return errs


def check(seed=1, nrandom=40):
    ok = True
    for e in check_comments():
        print(f"FAIL: conv6502 comments: {e}")
        ok = False
    for e in check_real_returns():
        print(f"FAIL: conv6502 real returns: {e}")
        ok = False
    for e in check_modules():
        print(f"FAIL: conv6502 modules: {e}")
        ok = False
    for e in check_cfg():
        print(f"FAIL: conv6502 cfg: {e}")
        ok = False
    for e in check_support_pet():
        print(f"FAIL: conv6502 support pet: {e}")
        ok = False
    for e in check_support_irq():
        print(f"FAIL: conv6502 support irq: {e}")
        ok = False
    for e in check_support_kbd():
        print(f"FAIL: conv6502 support keyboard: {e}")
        ok = False
    for e in check_support_bbc():
        print(f"FAIL: conv6502 support bbc: {e}")
        ok = False
    for e in check_support_bbc_irq():
        print(f"FAIL: conv6502 support bbc irq: {e}")
        ok = False
    for e in check_selfmod():
        print(f"FAIL: conv6502 selfmod: {e}")
        ok = False
    for e in check_support_petdisk():
        print(f"FAIL: conv6502 PET disk: {e}")
        ok = False
    for e in check_support_bbcdisk():
        print(f"FAIL: conv6502 BBC disk: {e}")
        ok = False
    for e in check_support_petsound():
        print(f"FAIL: conv6502 PET sound: {e}")
        ok = False
    for e in check_no_zp_wrap():
        print(f"FAIL: conv6502 --no-zp-wrap: {e}")
        ok = False
    for name, src in PROGRAMS.items():
        try:
            errs = run_both(src, name, expect=EXPECT.get(name))
        except Exception as e:                  # noqa: BLE001
            errs = [f"{type(e).__name__}: {e}"]
        for e in errs:
            print(f"FAIL: conv6502 {name}: {e}")
            ok = False
    for name, (dialect, src, expect) in DIALECT_PROGRAMS.items():
        try:
            errs = run_both(src, name, dialect=dialect, expect=expect)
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
        print(f"PASS: conv6502 ({len(PROGRAMS)} ca65 programs, "
              f"{len(DIALECT_PROGRAMS)} in other dialects, {nrandom} random)")
    return ok


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "-v"]
    VERBOSE = "-v" in sys.argv
    sys.exit(0 if check(int(args[0]) if args else 1) else 1)
