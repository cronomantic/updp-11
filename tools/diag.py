"""The uPDP-11's own diagnostics: generation and execution.

Usage:
  python tools/diag.py list                        groups and number of cases
  python tools/diag.py model [GROUP...]            on the ISA model (with console)
  python tools/diag.py board [GROUP...] [-p COMn]  on the board, through the debugger
                                                   (plus "interrupts", board only)
  python tools/diag.py source GROUP out.s          the program in assembler

See docs/diag.md. Each group is a program: the engine (sw/diag/engine.s) plus
a table of cases. The cases are generated with a fixed seed and the expected
results are computed with the ISA model (model/pdp11_isa.py); cases that
would read or write outside the data window are discarded (on the board the
program itself lives there).

Groups: double, doubleb, single, branches, eis, traps, sequences (and
interrupts, board only). The case generator is still seeded with the groups'
original names (SEED_NAMES), so the cases are the same as before the rename.
"""
import argparse
import os
import random
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402
from asm11 import assemble  # noqa: E402

ENGINE = os.path.join(ROOT, "sw", "diag", "engine.s")
SLOT, RET, WIN, WINT = 0o3000, 0o3100, 0o4000, 0o4100
WINW = 32
SLOTMAX = 30                            # words in the slot (plus the JMP @#RET)
NXM = (0o170000, 0o172000)              # no memory: bus error (160000-167777: screen)
TABLE_END = 0o157000                    # the table must end below this (56 KB of RAM)
VECTORS = {0o4: 1, 0o10: 2, 0o14: 3, 0o20: 4, 0o24: 5, 0o30: 6, 0o34: 7, 0o114: 0o10}
VEC_ADDRS = {a for v in VECTORS for a in (v, v + 1, v + 2, v + 3)}
MAX_STEPS = 400
XCSR, XBUF, DISP = 0o177564, 0o177566, 0o177570
M16 = 0xFFFF


# --------------------------------------------------------------------------
# One case on the model
# --------------------------------------------------------------------------
class Disallowed(Exception):
    pass


def window(seed):
    w, d = [], seed & M16
    for _ in range(WINW):
        w.append(d)
        d = ((((d >> 8) | (d << 8)) & M16) + 0o12345) & M16
    return w


def memsum(words):
    s = 0
    for w in words:
        s = ((s << 1) | (s >> 15)) & M16
        s = (s + w) & M16
    return s


class CaseCPU(pdp11_isa.CPU):
    """The model with the slot rules: only the window, the slot and the vectors.

    It also discards the cases where the core and the model differ on purpose
    (docs/isa.md §8): a MOV whose store faults (the core does not change the
    flags) and a fault inside a trap sequence."""

    def __init__(self, slot_hi):
        super().__init__(psw_mmio=True, odd_trap=True, nxm=NXM, eis=True)
        self.slot_hi = slot_hi
        self.ir = 0
        self.in_trap = False

    def step(self):
        pc = self.r[7]
        self.ir = self.mem[pc] | (self.mem[(pc + 1) & M16] << 8)
        super().step()

    def trap(self, vec, pc):
        self.in_trap = True
        try:
            super().trap(vec, pc)
        except (pdp11_isa.OddAddress, pdp11_isa.NXM):
            raise Disallowed("fault inside a trap")
        finally:
            self.in_trap = False

    def _ok(self, a, write, word):
        a &= M16
        fault = (word and a & 1) or NXM[0] <= a < NXM[1]
        if fault and (self.in_trap or (write and (self.ir & 0o70000) == 0o10000)):
            raise Disallowed("MOV with a faulting store, or fault in a trap")
        if word and a & 1:
            return                                      # odd address trap
        if self.is_psw(a) or NXM[0] <= a < NXM[1] or WIN <= a < WIN + 2 * WINW:
            return
        if not write and (SLOT <= a < self.slot_hi or a in VEC_ADDRS):
            return
        raise Disallowed(f"{'writes' if write else 'reads'} {a:06o}")

    def rw(self, a):
        self._ok(a, False, True)
        return super().rw(a)

    def ww(self, a, v):
        self._ok(a, True, True)
        super().ww(a, v)

    def rb(self, a):
        self._ok(a, False, False)
        return super().rb(a)

    def wb(self, a, v):
        self._ok(a, True, False)
        super().wb(a, v)


class Case:
    def __init__(self, slot, regs, psw=0, seed=None, patches=(), rnd=None):
        self.slot = [w & M16 for w in slot]
        self.regs = [r & M16 for r in regs] + [0] * (6 - len(regs))
        self.psw = psw & 0o357                          # no T nor high byte
        self.seed = (rnd.randrange(65536) if seed is None else seed) & M16
        self.patches = [(a & M16, v & M16) for a, v in patches]
        self.expect = None

    def run(self):
        """Run the case on the model. Return the expected values or raise Disallowed."""
        if not 1 <= len(self.slot) <= SLOTMAX:
            raise Disallowed("slot")
        for a, _ in self.patches:
            if not WIN <= a < WIN + 2 * WINW - 4 or a & 1:
                raise Disallowed("patch")            # the last two: the engine's RTI
        code = self.slot + [0o137, RET]
        cpu = CaseCPU(SLOT + 2 * len(code))
        for v, c in VECTORS.items():
            for a, w in ((v, RET), (v + 2, 0o340 | c)):
                cpu.mem[a], cpu.mem[a + 1] = w & 0xFF, w >> 8
        for i, w in enumerate(code):
            cpu.mem[SLOT + 2 * i], cpu.mem[SLOT + 2 * i + 1] = w & 0xFF, w >> 8
        win = window(self.seed)
        for a, v in self.patches:
            win[(a - WIN) // 2] = v
        win[WINW - 2], win[WINW - 1] = SLOT, self.psw   # the engine starts with RTI
        for i, w in enumerate(win):
            cpu.mem[WIN + 2 * i], cpu.mem[WIN + 2 * i + 1] = w & 0xFF, w >> 8
        cpu.r[:6] = self.regs
        cpu.r[6], cpu.r[7] = WINT, SLOT
        cpu.psw = self.psw
        for _ in range(MAX_STEPS):
            pc = cpu.r[7]
            if pc == RET:
                break
            if not (SLOT <= pc < SLOT + 2 * len(code)) and not (pc & 1 or NXM[0] <= pc < NXM[1]):
                raise Disallowed(f"PC {pc:06o}")
            if cpu.halted or cpu.waiting:
                raise Disallowed("HALT or WAIT")
            cpu.step()
        else:
            raise Disallowed("too many steps")
        mem = [cpu.mem[WIN + 2 * i] | (cpu.mem[WIN + 2 * i + 1] << 8) for i in range(WINW)]
        self.expect = cpu.r[:7] + [cpu.psw, memsum(mem)]
        return self.expect

    def words(self):
        p = [len(self.patches)]
        for a, v in self.patches:
            p += [a, v]
        return [len(self.slot)] + self.slot + self.regs + [self.psw, self.seed] + p + self.expect


# --------------------------------------------------------------------------
# Generation
# --------------------------------------------------------------------------
EDGE = [0, 1, 2, 0o77777, 0o100000, 0o100001, 0o177777, 0o177776, 0o125252, 0o52525,
        0o377, 0o200, 0o177400, 0o177600, 0o100377, 0o177, 0o400, 0o77776]

# Operand modes: (mode, "pointer" register or PC)
MODES = [(0, None), (1, None), (2, None), (3, None), (4, None), (5, None), (6, None), (7, None),
         (2, 7), (3, 7), (6, 7), (7, 7)]
PSW_FLAGS = [0, 1, 2, 4, 8, 3, 5, 9, 12, 15, 6, 10]


class Gen:
    """Builds operands: registers, pointers into the window and patches."""

    def __init__(self, rnd):
        self.rnd = rnd

    def value(self):
        r = self.rnd.random()
        return self.rnd.choice(EDGE) if r < 0.5 else self.rnd.randrange(65536)

    def waddr(self, byte, lo=0, hi=WINW * 2):
        a = WIN + self.rnd.randrange(lo, hi)
        return a if byte else a & ~1

    def operand(self, mode, preg, byte, regs, used, patches, exts):
        """Return the 6-bit field; append extension words to exts as (kind, value)."""
        if preg == 7:                                   # #n, @#a, a, @a
            if mode == 2:
                exts.append(("lit", self.value() if not byte else self.rnd.randrange(65536)))
            elif mode == 3:
                exts.append(("lit", self.waddr(byte)))
            elif mode == 6:
                exts.append(("rel", self.waddr(byte)))
            else:
                p = self.waddr(False, 0, WINW * 2 - 2)
                patches.append((p, self.waddr(byte)))
                exts.append(("rel", p))
            return (mode << 3) | 7
        free = [r for r in range(6) if r not in used]
        r = self.rnd.choice(free)
        used.add(r)
        if mode == 0:
            regs[r] = self.value()
            return r
        step = 1 if byte and mode in (2, 4) else 2
        if mode in (1, 2):
            regs[r] = self.waddr(byte if mode == 1 or step == 1 else False, 0, WINW * 2 - 2)
        elif mode == 4:
            regs[r] = self.waddr(byte if step == 1 else False, 2, WINW * 2)
        elif mode in (3, 5):
            p = self.waddr(False, 2, WINW * 2 - 2)
            regs[r] = p if mode == 3 else p + 2
            patches.append((p, self.waddr(byte)))
        else:                                           # 6, 7: X(R), @X(R)
            regs[r] = self.rnd.choice([self.waddr(False), self.rnd.randrange(65536) & ~1])
            target = self.waddr(byte if mode == 6 else False, 0, WINW * 2 - 2)
            if mode == 7:
                patches.append((target, self.waddr(byte)))
            exts.append(("lit", (target - regs[r]) & M16))
        return (mode << 3) | r

    @staticmethod
    def place(ir, exts, at=SLOT):
        """Words of the instruction at address at (resolves the PC-relative modes)."""
        out = [ir]
        for i, (kind, v) in enumerate(exts):
            pc_after = at + 2 * (i + 2)
            out.append(v if kind == "lit" else (v - pc_after) & M16)
        return out


def make(rnd, build, tries=40):
    """Try to build a valid case with build(gen) -> Case."""
    g = Gen(rnd)
    for _ in range(tries):
        c = build(g)
        if c is None:
            continue
        try:
            c.run()
            return c
        except Disallowed:
            continue
    return None


def double_op(op, byte, opbyte=None):
    """Double-operand case: op is the 3-bit code; opbyte, bit 15 of the opcode
    (SUB has it although it is a word instruction); byte, whether the operands
    are bytes."""
    opbyte = byte if opbyte is None else opbyte

    def build_for(smode, dmode):
        def build(g):
            regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
            s = g.operand(*smode, byte, regs, used, patches, exts)
            d = g.operand(*dmode, byte, regs, used, patches, exts)
            ir = (opbyte << 15) | (op << 12) | (s << 6) | d
            return Case(Gen.place(ir, exts), regs, g.rnd.choice(PSW_FLAGS), rnd=g.rnd,
                        patches=patches)
        return build
    return build_for


def single_op(base, byte):
    def build_for(dmode):
        def build(g):
            regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
            d = g.operand(*dmode, byte, regs, used, patches, exts)
            ir = (base | (0o100000 if byte else 0)) | d
            return Case(Gen.place(ir, exts), regs, g.rnd.choice(PSW_FLAGS + [0o340, 0o347]),
                        rnd=g.rnd, patches=patches)
        return build
    return build_for


def same_reg_cases(rnd, ops):
    """OPR R,(R)+ and OPR R,-(R) (docs/isa.md: the source is the initial value of R)."""
    out = []
    for op in ops:
        for dm in (2, 4):
            for r in range(6):
                def build(g, op=op, dm=dm, r=r):
                    regs = [g.value() for _ in range(6)]
                    regs[r] = g.waddr(False, 2, WINW * 2 - 2)
                    ir = (op << 12) | (r << 6) | (dm << 3) | r
                    return Case([ir], regs, g.rnd.choice(PSW_FLAGS), rnd=g.rnd)
                c = make(rnd, build)
                if c:
                    out.append(c)
    return out


def g_double(rnd, byte):
    ops = [1, 2, 3, 4, 5, 6] if not byte else [1, 2, 3, 4, 5]
    names = {1: "MOV", 2: "CMP", 3: "BIT", 4: "BIC", 5: "BIS", 6: "ADD"}
    cases = []
    for op in ops + ([] if byte else [0o16]):          # SUB is 16 (with bit 15)
        if op == 0o16:
            bf = double_op(6, 0, opbyte=1)              # SUB: word
        else:
            bf = double_op(op, byte)
        reg = (0, None)
        for m in MODES:                                 # every source and destination mode
            for c in (make(rnd, bf(m, reg)), make(rnd, bf(reg, m))):
                if c:
                    cases.append(c)
        for _ in range(16):                             # values and flags (registers)
            c = make(rnd, bf(reg, reg))
            if c:
                cases.append(c)
        for _ in range(8):                              # random modes
            c = make(rnd, bf(rnd.choice(MODES), rnd.choice(MODES)))
            if c:
                cases.append(c)
    if not byte:
        cases += same_reg_cases(rnd, [1, 2, 6])
        for _ in range(60):                             # XOR R,dst
            def build(g):
                regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
                r = g.rnd.randrange(6)
                used.add(r)
                d = g.operand(*g.rnd.choice(MODES), False, regs, used, patches, exts)
                return Case(Gen.place(0o74000 | (r << 6) | d, exts), regs,
                            g.rnd.choice(PSW_FLAGS), rnd=g.rnd, patches=patches)
            c = make(rnd, build)
            if c:
                cases.append(c)
    return cases


SINGLE = [0o5000, 0o5100, 0o5200, 0o5300, 0o5400, 0o5500, 0o5600, 0o5700,   # CLR..TST
          0o6000, 0o6100, 0o6200, 0o6300]                                    # ROR..ASL


def g_single(rnd):
    cases = []
    reg = (0, None)
    for byte in (0, 1):
        for base in SINGLE:
            bf = single_op(base, byte)
            for m in MODES:
                if m[1] == 7 and m[0] == 2:
                    continue                            # #n as destination: writes into the slot
                c = make(rnd, bf(m))
                if c:
                    cases.append(c)
            for _ in range(10):
                c = make(rnd, bf(reg))
                if c:
                    cases.append(c)
    for base in (0o300, 0o6700):                        # SWAB, SXT (word only)
        bf = single_op(base, 0)
        for m in MODES + [reg] * 12:
            if m[1] == 7 and m[0] == 2:
                continue
            c = make(rnd, bf(m))
            if c:
                cases.append(c)
    for _ in range(40):                                 # MTPS src, MFPS dst
        def build(g, mt=True):
            regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
            if g.rnd.random() < 0.5:
                s = g.operand(*g.rnd.choice(MODES), True, regs, used, patches, exts)
                ir = 0o106400 | s
            else:
                m = g.rnd.choice([x for x in MODES if not (x[1] == 7 and x[0] == 2)])
                d = g.operand(*m, True, regs, used, patches, exts)
                ir = 0o106700 | d
            return Case(Gen.place(ir, exts), regs, g.rnd.choice(PSW_FLAGS + [0o340, 0o140]),
                        rnd=g.rnd, patches=patches)
        c = make(rnd, build)
        if c:
            cases.append(c)
    return cases


BRANCHES = [0o000400, 0o001000, 0o001400, 0o002000, 0o002400, 0o003000, 0o003400,
            0o100000, 0o100400, 0o101000, 0o101400, 0o102000, 0o102400, 0o103000, 0o103400]


def br(op, frm, to):
    """Branch at word frm (index) to word to."""
    return op | ((to - frm - 1) & 0o377)


def g_branches(rnd):
    cases = []
    inc = lambda r: 0o5200 | r          # noqa: E731
    for op in BRANCHES:
        for cc in range(16):
            # Forward: skips INC R0
            cases.append(Case([br(op, 0, 2), inc(0)], [0] * 6, cc, rnd=rnd))
            # Backward: BR to word 3; INC R1; BR to the end; Bxx to word 1
            cases.append(Case([br(0o400, 0, 3), inc(1), br(0o400, 2, 4), br(op, 3, 1)],
                              [0] * 6, cc, rnd=rnd))
    for r in range(6):                                  # SOB
        for n in (1, 2, 5):
            cases.append(Case([inc((r + 1) % 6), 0o77000 | (r << 6) | 1], [n if i == r else 0
                              for i in range(6)], 0, rnd=rnd))
    for _ in range(30):                                 # JMP in every mode (to RET)
        def build(g):
            regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
            m = g.rnd.choice([(1, None), (2, None), (3, None), (6, None), (7, None), (3, 7),
                              (6, 7), (7, 7), (0, None)])
            d = g.operand(*m, False, regs, used, patches, exts)
            ir = 0o100 | d
            # the jump target: RET (in the pointer, the patch or the extension)
            if m == (1, None) or m == (2, None):
                regs[d & 7] = RET
            elif m == (6, None):
                exts[-1] = ("lit", (RET - regs[d & 7]) & M16)
            elif m == (3, 7):
                exts[-1] = ("lit", RET)
            elif m == (6, 7):
                exts[-1] = ("lit", (RET - (SLOT + 4)) & M16)
            elif m[0] in (3, 7):
                patches[-1] = (patches[-1][0], RET)
            return Case(Gen.place(ir, exts), regs, g.rnd.choice(PSW_FLAGS), rnd=g.rnd,
                        patches=patches)
        c = make(rnd, build)
        if c:
            cases.append(c)
    for r in list(range(6)) + [7]:                      # JSR R,@#RET and JSR R,(Rn)
        for _ in range(3):
            def build(g, r=r):
                regs = [g.value() for _ in range(6)]
                if g.rnd.random() < 0.5:
                    return Case([0o4000 | (r << 6) | 0o37, RET], regs, 0, rnd=g.rnd)
                n = g.rnd.choice([x for x in range(6) if x != r])
                regs[n] = RET
                return Case([0o4000 | (r << 6) | (1 << 3) | n], regs, 0, rnd=g.rnd)
            c = make(rnd, build)
            if c:
                cases.append(c)
    for r in list(range(6)) + [7]:                      # RTS: MOV #RET to R, value to the stack
        def build(g, r=r):
            regs = [g.value() for _ in range(6)]
            if r == 7:
                return Case([0o12746, RET, 0o207], regs, 0, rnd=g.rnd)   # MOV #RET,-(SP); RTS PC
            v = g.value()
            return Case([0o12700 | r, RET, 0o12746, v, 0o200 | r], regs, 0, rnd=g.rnd)
        c = make(rnd, build)
        if c:
            cases.append(c)
    for nn in (0, 1, 3):                                # MARK NN: SP = PC + 2NN; PC = R5; R5 = stack
        regs = [0] * 6
        regs[5] = RET
        slot = [0o6400 | nn] + [rnd.randrange(65536) for _ in range(nn)] + [rnd.randrange(65536)]
        cases.append(Case(slot, regs, 0, rnd=rnd))
    for psw in (0, 0o17, 0o340, 0o357, 0o20, 0o377, 0o125):    # RTI and RTT
        for rt in (2, 6):
            cases.append(Case([0o12746, psw, 0o12746, RET, rt], [0] * 6, 0, rnd=rnd))
    for v in range(0o240, 0o300):                       # CCC, SCC, NOP, SPL
        cases.append(Case([v], [0] * 6, rnd.choice(PSW_FLAGS + [0o340]), rnd=rnd))
    for n in range(8):
        cases.append(Case([0o230 | n], [0] * 6, rnd.choice(PSW_FLAGS + [0o340]), rnd=rnd))
    out = []
    for c in cases:
        try:
            c.run()
            out.append(c)
        except Disallowed:
            pass
    return out


EIS_EDGE = [0, 1, 2, 3, 0o77777, 0o100000, 0o177777, 0o177776, 0o100001, 0o40000, 0o140000,
            0o12, 0o177766, 0o377, 0o177400]


def g_eis(rnd):
    cases = []
    for op in (0o70000, 0o71000, 0o72000, 0o73000):    # MUL, DIV, ASH, ASHC
        n = 0
        while n < 110:
            def build(g, op=op):
                regs, used, patches, exts = [g.value() for _ in range(6)], set(), [], []
                r = g.rnd.randrange(6)
                if op in (0o71000,):
                    r &= ~1
                    r = min(r, 4)
                used.update({r, r | 1})
                for i in {r, r | 1}:
                    regs[i] = g.rnd.choice(EIS_EDGE) if g.rnd.random() < 0.6 else g.value()
                m = g.rnd.choice(MODES[:2] + MODES[2:] if g.rnd.random() < 0.3 else [(0, None)])
                s = g.operand(*m, False, regs, used, patches, exts)
                if m == (0, None):
                    if op in (0o72000, 0o73000):
                        regs[s] = g.rnd.choice(list(range(-33, 34)) + [0o77, 0o40, 0o37]) & M16
                    elif g.rnd.random() < 0.5:
                        regs[s] = g.rnd.choice(EIS_EDGE)
                return Case(Gen.place(op | (r << 6) | s, exts), regs, g.rnd.choice(PSW_FLAGS),
                            rnd=g.rnd, patches=patches)
            c = make(rnd, build)
            if c:
                cases.append(c)
            n += 1
    return cases


RESERVED = ([0o7] + list(range(0o10, 0o100, 3)) + list(range(0o210, 0o230)) +
            [0o6500, 0o6600, 0o106500, 0o106600, 0o7000, 0o7577, 0o75000, 0o75177,
             0o76000, 0o76700, 0o170000, 0o172345, 0o177777, 0o106437 & 0o177700 | 0o7, 0o104000 - 1])


def g_traps(rnd):
    cases = []
    for ir in (0o3, 0o4) + tuple(0o104000 | n for n in (0, 1, 0o177, 0o200, 0o377)) + \
            tuple(0o104400 | n for n in (0, 1, 0o177, 0o200, 0o377)):
        for psw in (0, 0o17, 0o340):
            cases.append(Case([ir], [rnd.randrange(65536) for _ in range(6)], psw, rnd=rnd))
    for ir in RESERVED:                                 # reserved instructions (trap to 010)
        cases.append(Case([ir], [rnd.randrange(65536) for _ in range(6)], 0o5, rnd=rnd))
    for r in range(6):                                  # JMP R, JSR PC,R: trap to 004 (mode 0)
        cases.append(Case([0o100 | r], [0] * 6, 0, rnd=rnd))
        cases.append(Case([0o4700 | r], [0] * 6, 0, rnd=rnd))
    # Odd address and non-existent memory (read and write, word and byte)
    for _ in range(80):
        def build(g):
            regs = [g.value() for _ in range(6)]
            r = g.rnd.randrange(6)
            nx = g.rnd.random() < 0.5
            a = (NXM[0] + g.rnd.randrange(NXM[1] - NXM[0])) if nx else (WIN + 1 + 2 * g.rnd.randrange(WINW - 1))
            m = g.rnd.choice([1, 6])
            o = g.rnd.randrange(6) if r == 0 else 0
            ext = []
            if m == 1:
                regs[r] = a
            else:
                regs[r] = (a - 0o20) & M16
                ext = [0o20]
            byte = nx and g.rnd.random() < 0.4
            write = g.rnd.random() < 0.5
            s = (m << 3) | r
            o = (r + 1) % 6
            if write:
                ir = ((0o110000 if byte else 0o10000) | (o << 6) | s)
            else:
                ir = ((0o110000 if byte else 0o10000) | (s << 6) | o)
            return Case([ir] + ext, regs, g.rnd.choice(PSW_FLAGS), rnd=g.rnd)
        c = make(rnd, build)
        if c:
            cases.append(c)
    # The PSW mapped at 177776: word and byte writes, BIS and BIC
    for ir in (0o12737, 0o52737, 0o42737, 0o112737):
        for v in (0, 0o17, 0o340, 0o357, 0o20, 0o177777, 0o100):
            cases.append(Case([ir, v, 0o177776], [0] * 6, rnd.choice(PSW_FLAGS), rnd=rnd))
    cases.append(Case([0o112737, 0o377, 0o177777], [0] * 6, 0o5, rnd=rnd))   # high byte
    cases.append(Case([0o13700, 0o177776], [0] * 6, 0o13, rnd=rnd))           # read it
    cases.append(Case([0o113700, 0o177777], [0] * 6, 0o13, rnd=rnd))
    out = []
    for c in cases:
        try:
            c.run()
            out.append(c)
        except Disallowed:
            pass
    return out


def g_sequences(rnd):
    """Sequences of 2 to 5 instructions with dependencies between registers."""
    cases = []
    g = Gen(rnd)
    while len(cases) < 400:
        regs, patches = [g.value() for _ in range(6)], []
        slot = []
        for _ in range(rnd.randrange(2, 6)):
            k = rnd.random()
            a, b = rnd.randrange(6), rnd.randrange(6)
            if k < 0.45:
                op = rnd.choice([0o010000, 0o020000, 0o030000, 0o040000, 0o050000, 0o060000,
                                 0o160000, 0o110000, 0o150000])
                slot.append(op | (a << 6) | b)
            elif k < 0.7:
                slot.append(rnd.choice(SINGLE + [0o300, 0o6700]) | b |
                            (0o100000 if rnd.random() < 0.2 else 0) * (0 if rnd.random() < 1 else 1))
            elif k < 0.8:
                slot.append(0o74000 | (a << 6) | b)
            elif k < 0.9:
                slot += [0o12700 | b, g.value()]
            else:
                slot.append(rnd.choice([0o070000, 0o072000, 0o073000]) | ((a & 6) << 6) | b)
        c = Case(slot, regs, rnd.choice(PSW_FLAGS), rnd=rnd, patches=patches)
        try:
            c.run()
            cases.append(c)
        except Disallowed:
            pass
    return cases


GROUPS = {
    "double":     ("double operand, word (MOV CMP BIT BIC BIS ADD SUB XOR)", lambda r: g_double(r, 0)),
    "doubleb":    ("double operand, byte (MOVB CMPB BITB BICB BISB)", lambda r: g_double(r, 1)),
    "single":     ("single operand, word and byte; SWAB SXT MTPS MFPS", g_single),
    "branches":   ("branches, SOB, JMP, JSR, RTS, MARK, RTI, RTT, condition codes, SPL",
                   g_branches),
    "eis":        ("MUL, DIV, ASH, ASHC", g_eis),
    "traps":      ("TRAP, EMT, BPT, IOT, reserved, odd address, bus error, PSW",
                   g_traps),
    "sequences":  ("sequences of dependent instructions", g_sequences),
}
SEED = 2026


# The seed still uses the groups' original (Spanish) names, so the generated
# cases stay exactly the same as before the rename
SEED_NAMES = {"double": "dos", "doubleb": "dosb", "single": "uno", "branches": "saltos",
              "sequences": "secuencias"}


def cases(name):
    rnd = random.Random(f"{SEED}-{SEED_NAMES.get(name, name)}")
    return GROUPS[name][1](rnd)


def source(name, cs=None):
    """Assembler program of the group: the engine and its table of cases."""
    cs = cases(name) if cs is None else cs
    lines = [open(ENGINE, encoding="utf-8").read(), "",
             f"grpname: .asciz /{name}/", "        .even", f"ncases: .word {len(cs)}.", "cases:"]
    for k, c in enumerate(cs):
        w = c.words()
        lines.append(f"; case {k + 1}")
        for i in range(0, len(w), 8):
            lines.append("        .word " + ", ".join(f"{x:o}" for x in w[i:i + 8]))
    lines.append("        .word 0")
    return "\n".join(lines) + "\n"


def program(name):
    """(words {address: value}, number of cases)."""
    cs = cases(name)
    words, _ = assemble(source(name, cs))
    top = max(words)
    if top >= TABLE_END:
        raise SystemExit(f"{name}: the program reaches {top:06o}; too many cases")
    return words, len(cs)


# --------------------------------------------------------------------------
# Execution on the model (with console)
# --------------------------------------------------------------------------
class ConsoleCPU(pdp11_isa.CPU):
    def __init__(self):
        super().__init__(psw_mmio=True, odd_trap=True, nxm=NXM, eis=True)
        self.out = bytearray()

    def rb(self, a):
        if (a & M16) == XCSR:
            return 0o200
        return super().rb(a)

    def rw(self, a):
        if (a & 0xFFFE) == XCSR:
            return 0o200
        return super().rw(a)

    def wb(self, a, v):
        if (a & M16) == XBUF:
            self.out.append(v & 0x7F)
            return
        super().wb(a, v)

    def ww(self, a, v):
        if (a & 0xFFFE) == XBUF:
            self.out.append(v & 0x7F)
            return
        super().ww(a, v)


def run_model(name, max_steps=20_000_000):
    words, n = program(name)
    cpu = ConsoleCPU()
    for a, w in words.items():
        cpu.mem[a], cpu.mem[a + 1] = w & 0xFF, w >> 8
    cpu.r[6], cpu.r[7], cpu.psw = 0o3000, 0o1000, 0o340
    steps = 0
    while not cpu.halted and steps < max_steps:
        cpu.step()
        steps += 1
    return cpu.r[0] if cpu.halted else None, cpu.out.decode("latin-1"), steps, n


# --------------------------------------------------------------------------
# Execution on the board (debugger)
# --------------------------------------------------------------------------
INTR = os.path.join(ROOT, "sw", "diag", "interrupts.s")
BOARD_ONLY = {"interrupts": "line clock and console: priorities, WAIT, RESET, RTI, SPL"}
LKS, RCSR = 0o177546, 0o177560


def board_program(name):
    """(words, cases, initial SP) of a group for the board."""
    if name == "interrupts":
        words, _ = assemble(open(INTR, encoding="utf-8").read(), INTR)
        return words, 10, 0o1000
    words, n = program(name)
    return words, n, 0o3000


def run_board(dbg, name, log=print, timeout=120.0):
    """Load through the debugger, run with the console released and wait for HALT.

    Return (R0 or None if it does not stop, cases, load seconds, run seconds,
    console text)."""
    words, n, sp = board_program(name)
    t0 = time.time()
    dbg.halt()
    for a in (LKS, RCSR, XCSR):                 # peripherals without interrupts
        dbg.wmem(a, 0)
    dbg.wmem_block(sorted(words.items()))
    for r in range(6):
        dbg.wreg(r, 0)
    dbg.wreg(8, 0o340)
    dbg.wreg(6, sp)
    dbg.wreg(7, 0o1000)
    tl = time.time() - t0
    dbg.run()
    dbg.exit()                                  # the console goes back to the program
    ser, out, t1 = dbg.ser, b"", time.time()
    while time.time() - t1 < timeout:
        out += ser.read(256)
        if b"ok:" in out or b"ERROR" in out:
            end = time.time() + 1.0             # the rest of the report
            while time.time() < end:
                out += ser.read(256)
            break
    tr = time.time() - t1
    dbg.enter()
    st = dbg.status()
    if not st.halted:
        dbg.halt()
        return None, n, tl, tr, out.decode("latin-1")
    return dbg.rreg(0), n, tl, tr, out.decode("latin-1")


def main(argv=None):
    ap = argparse.ArgumentParser(description="The uPDP-11's own diagnostics")
    ap.add_argument("command", choices=["list", "model", "board", "source"])
    ap.add_argument("groups", nargs="*")
    ap.add_argument("-p", "--port")
    a = ap.parse_args(argv)
    known = list(GROUPS) + (list(BOARD_ONLY) if a.command == "board" else [])
    names = a.groups or known
    for g in names if a.command != "source" else names[:1]:
        if g not in known:
            ap.error(f"unknown group: {g} (available: {', '.join(known)})")

    if a.command == "list":
        for g in names:
            words, n = program(g)
            print(f"{g:11s} {n:4d} cases, up to {max(words):06o}  {GROUPS[g][0]}")
        return 0
    if a.command == "source":
        if len(a.groups) != 2:
            ap.error("source GROUP out.s")
        open(a.groups[1], "w", encoding="utf-8").write(source(a.groups[0]))
        return 0
    bad = 0
    if a.command == "model":
        for g in names:
            r0, out, steps, n = run_model(g)
            ok = r0 == 0
            bad += not ok
            print(f"{g:11s} {'ok' if ok else 'ERROR'}: {n} cases, {steps} instructions")
            if not ok:
                print(out)
        return 1 if bad else 0
    from updp11dbg import Debugger
    import load
    with Debugger(a.port or load.find_port()) as dbg:
        for g in names:
            r0, n, tl, tr, out = run_board(dbg, g)
            what = "tests" if g in BOARD_ONLY else "cases"
            if r0 == 0:
                print(f"{g:15s} ok: {n} {what} (load {tl:.1f} s, run {tr:.1f} s)")
            else:
                bad += 1
                print(f"{g:15s} ERROR" + (f" in {r0} of {n} {what}" if r0 else ": does not reach HALT"))
                print(out.strip())
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
