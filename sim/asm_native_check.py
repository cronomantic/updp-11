"""The native assembler (sw/utils/asm, the one that runs on the machine) against
as11, on the PC: the same code, entry address and errors (test "asm_native").

  - every instruction with every operand mode, the directives, expressions,
    local labels and long jumps, in random programs; and others with macros,
    repetitions, conditionals and files included, one inside another;
  - what is at the limits of each thing (edges), right and wrong;
  - the same programs with characters changed at random: the errors are told on
    the same lines, with the same words (the native's messages are shorter);
  - the sources of the repository it can take;
  - programs with sections and externals, with what as11 and ld11 make of them
    and a library: some made at random, and the board's libsys.a (as ar11 s
    leaves it for the machine; ld11 takes it whole).

  python sim/asm_native_check.py [N] [--seed S]
"""
import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))

TWO = "mov cmp bit bic bis add sub movb cmpb bitb bicb bisb".split()
ONE = ("clr com inc dec neg adc sbc tst ror rol asr asl clrb comb incb decb negb adcb sbcb tstb rorb "
       "rolb asrb aslb swab sxt mtps mfps jmp").split()
BRANCH = "br bne beq bge blt bgt ble bpl bmi bhi blos bvc bvs bcc bhis bcs blo".split()
NONE = "halt wait rti bpt iot reset rtt nop clc clv clz cln ccc sec sev sez sen scc".split()
REGS = ["r0", "r1", "r2", "r3", "r4", "r5", "sp", "pc", "R6", "R7"]
# (as11's message -> the native's, where one does not have the other's words)
SAME = [(r"list index out of range", "an operand is missing"), (r"'.*'", "not a register")]


class Gen:
    def __init__(self, r):
        self.r, self.labels, self.consts, self.local = r, [], [], 0

    def case(self, s):
        return s.upper() if self.r.random() < .15 else s

    def number(self):
        r = self.r
        v = r.choice([0, 1, 2, 7, 8, 10, 63, 64, 255, 256, 1000, 32767, 32768, 65535, r.randrange(65536)])
        return r.choice([f"{v:o}", f"{v}.", f"0x{v:X}", f"0x{v:x}", f"'{r.choice('aZ0 ;,(<>.')}", '"' + r.choice(["AB", "a;", "  ", "0'"])])

    def term(self):
        r = self.r
        k = r.random()
        if k < .4 or not (self.labels or self.consts):
            return self.number()
        if k < .45:
            return "."
        return self.case(r.choice(self.labels + self.consts))

    def expr(self, depth=0):
        r = self.r
        s = r.choice(["", "", "", "", "-", "+", "--"]) + self.term()
        for _ in range(r.choice([0, 0, 0, 1, 1, 2, 3])):
            t = f"<{self.expr(depth + 1)}>" if depth < 2 and r.random() < .15 else self.term()
            s += r.choice(["+", "-", "*", "&", "!", "+", "-", " + ", "*-"]) + t
            if r.random() < .08:
                s += f"/{r.randrange(1, 8)}"
        return s

    def operand(self):
        r = self.r
        g = self.case(r.choice(REGS))
        return r.choice([lambda: g, lambda: g, lambda: f"({g})", lambda: f"({g})+", lambda: f"@({g})+", lambda: f"-({g})",
                         lambda: f"@-({g})", lambda: f"@({g})", lambda: f"{self.expr()}({g})", lambda: f"@{self.expr()}({g})",
                         lambda: f"#{self.expr()}", lambda: f"@#{self.expr()}", lambda: self.expr(), lambda: f"@{self.expr()}"])()

    def near(self, k, n):
        """A label not far from line k of n"""
        j = min(max(k + self.r.randrange(-6, 7), 0), n - 1)
        return f"L{j}"

    def line(self, k, n):
        r = self.r
        g = self.case(r.choice(REGS))
        x = r.random()
        if x < .34:
            return f"{r.choice(TWO)} {self.operand()},{r.choice(['', ' '])}{self.operand()}"
        if x < .46:
            return f"{r.choice(ONE)}\t{self.operand()}"
        if x < .54:
            return f"{r.choice(BRANCH)} {self.near(k, n)}"
        if x < .64:
            return f"j{r.choice(BRANCH)[1:] if r.random() < .8 else 'br'} L{r.randrange(n)}"
        if x < .66:
            return f"jsob {g}, L{r.randrange(n)}"
        if x < .67:
            return f"sob {g}, L{max(k - r.randrange(6), 0)}"
        if x < .72:
            return f"{r.choice(['mul', 'div', 'ash', 'ashc'])} {self.operand()}, {g}"
        if x < .76:
            return f"{r.choice(['jsr', 'xor'])} {g}, {self.operand()}"
        if x < .80:
            return r.choice([r.choice(NONE), f"rts {g}", f"mark {self.expr()}", f"spl {r.randrange(8)}", "emt", "trap",
                             f"emt {self.expr()}", f"trap {self.expr()}"])
        if x < .84:
            return ".word " + ", ".join(self.expr() for _ in range(r.randrange(1, 6)))
        if x < .88:
            return ".byte " + ",".join(self.expr() for _ in range(r.randrange(1, 6))) + "\n\t.even"
        if x < .92:
            t = "".join(r.choice("abc XYZ;'\"<>,09") for _ in range(r.randrange(12))).replace("/", "")
            return f"{r.choice(['.ascii', '.asciz'])} {r.choice(['', '<12>', '<12><15.> '])}/{t}/{r.choice(['', '<0>', ' |x;y|'])}\n\t.even"
        if x < .94:
            return f"{r.choice(['.blkb', '.blkw'])} {r.choice(['0', '1', '3', '10.', '64.', '65.'] if r.random() < .5 else ['2'])}\n\t.even"
        if x < .96:
            c = f"K{r.randrange(6)}"
            self.consts = sorted(set(self.consts + [c]))
            return f"{c} = {self.expr()}"
        if x < .97:
            return f". = . + {r.randrange(0, 40, 2)}"
        self.local += 1
        return f"1$: {r.choice(['dec r1', 'nop', ''])}\n\tbne 1$\n\tbr 2$\n2$:\tnop"

    def program(self, n):
        r = self.r
        self.labels = [f"L{k}" for k in range(n)]
        out = ["; a random program", f"\t. = {r.choice(['1000', '1000', '0', '2000', '40000'])}"]
        for k in range(n):
            line = self.line(k, n)
            while len(line) > 140:      # (the native takes 160 characters)
                line = self.line(k, n)
            out.append(f"L{k}:{r.choice([chr(9), ' ', '  '])}{self.case(line) if r.random() < .1 else line}"
                       + r.choice(["", "", "", "\t; 'a comment", " ;"]))
            if r.random() < .05:
                out.append(r.choice(["", "   ", "; alone", f"A{k}: B{k}: C{k}:"]))
        out.append(r.choice([".end", f".end L{r.randrange(n)}", ".end 1000", "", ".end L0+2\nthis is not read"]))
        return "\n".join(out) + r.choice(["", "\n"])


class Gen2(Gen):
    """Programs with macros, repetitions, conditionals and files included"""
    INC = {"one.mac": "ONE = 1\n\t.macro incm a\n\t.word a, ONE\n\t.endm\n; a comment\nIN1:\tnop\n",
           "two.mac": "\t.include \"one.mac\"\nTWO = ONE+1\n\t.if df FLAG\n\t.word 77\n\t.iff\n\t.word 66\n\t.endc\n",
           "bad.mac": "\tnop\n\tmov nothere,r0\n\tfoo\n", "body.mac": "\tinc r1\n\tdec r1\n"}

    def args(self):
        r = self.r
        return r.choice([lambda: "r" + str(r.randrange(6)), lambda: f"#{r.randrange(8)}", lambda: f"<{self.expr()}>", lambda: f"<r1, r2>",
                         lambda: "", lambda: "K1", lambda: f"({r.choice(REGS)})", lambda: f"{r.randrange(100):o}", lambda: "<>", lambda: "< x >"])()

    def cond(self):
        r = self.r
        return r.choice([lambda: f"{r.choice(['eq', 'ne', 'gt', 'lt', 'ge', 'le', 'z', 'nz', 'g', 'l', 'EQ'])} {self.expr()}",
                         lambda: f"{r.choice(['df', 'ndf'])} {r.choice(['L0', 'K1', 'nope', 'ONE', 'K0', 'M'])}",
                         lambda: f"{r.choice(['b', 'nb'])} {r.choice(['', '<>', '<a>', 'x', '< >'])}",
                         lambda: f"{r.choice(['idn', 'dif'])} {r.choice(['a,A', 'a,b', '<a>,a', '<a,b>,<a,b>', 'r0, R0'])}",
                         lambda: f"eq, {r.randrange(2)}"])()

    def block(self, depth, params):
        """Some lines, with params to use in them"""
        r = self.r
        out = []
        for _ in range(r.randrange(1, 5)):
            x = r.random()
            if x < .30 and params:
                q = r.choice(params)
                out.append(r.choice([f"\tmov {q}, r0", f"\tclr {q}", f"\t.word {q}", f"\t.ascii /a {q} b'{q}'c/\n\t.even", f"\t.iif nb <{q}>, .word 1",
                                     f"\t.word 1'{q}", f"v'{q} = 5", f"\t.if b {q}\n\tnop\n\t.iff\n\thalt\n\t.endc", f"\t.asciz |{q}x, x{q}|\n\t.even",
                                     f"\t.irp z,<{q}>\n\t.asciz /z/\n\t.even\n\t.endr", f"\t.if idn <{q}>,r1\n\tinc r1\n\t.endc"]))
            elif x < .45:
                k = r.randrange(1, 90)
                out.append(r.choice([f"{k}$:\tdec r0\n\tbne {k}$", f"\tbr {k}$\n\tnop\n{k}$:", f"\tjne {k}$\n\t.blkw 10\n{k}$:\tnop"])
                           if r.random() < .97 else "lab:")
            elif x < .60 and depth < 3:
                out.append(f"\t.if {self.cond()}\n" + self.block(depth + 1, params) +
                           r.choice(["", "", "\t.iff\n" + self.block(depth + 1, params), "\t.iftf\n\tnop\n\t.ift\n\twait\n"]) + "\t.endc")
            elif x < .68 and depth < 3:
                out.append(f"\t.rept {r.choice(['0', '1', '2', '3', 'K1&3', '-1'])}\n" + self.block(depth + 1, params) + "\t.endr")
            elif x < .76 and depth < 3:
                out.append(f"\t.irp {r.choice([f'q{depth},', f'Q{depth},', f'q{depth} ,', f'q{depth},', 'q'])} {r.choice(['<a,b,r1>', 'r1,r2', '<r1>', '<>', '', '1,<2,3>, 4', '<<1,2>,3>'])}\n" +
                           self.block(depth + 1, params + [f"q{depth}"]) + "\t.endr")
            elif x < .80 and depth < 3:
                out.append(f"\t.irpc c{depth}, {r.choice(['<abc>', '123', '<1 2>', 'a,b', '<>', '< ab >, c'])}\n" + self.block(depth + 1, params + [f"c{depth}"]) + "\t.endr")
            elif x < .86 and self.macros:
                out.append(self.call())
            elif x < .89:
                out.append("\t.if " + self.cond() + "\n\t.mexit\n\t.endc" if depth else "\tnop")
            elif x < .91 and depth < 2:
                out.append(self.define(depth + 1))
            elif x < .94:
                out.append(f"\t.iif {self.cond()}, {r.choice(['nop', '.word 5, 6', 'K2 = 7', 'mov r0,r1', '.byte 1,2'])}")
            else:
                out.append("\t" + r.choice(["mov r0, r1", "nop", ".word .", "add #1, (r2)+", ".word K1, K2"]))
        return "\n".join(out) + "\n"

    def call(self):
        r = self.r
        m, n = r.choice(self.macros)
        return f"\t{self.case(m)} {', '.join(self.args() for _ in range(r.randrange(0, n + 1)))}{r.choice(['', '', ' ; x'])}"

    def define(self, depth=0):
        r = self.r
        n = r.randrange(0, 4)
        ps = r.sample(["a", "b", "xx", "reg", "a1", "Long.name$"], n)
        name = f"mac{r.randrange(5)}"
        head = ", ".join(q + r.choice(["", "", "=r1", "=<1,2>", " = 5"]) for q in ps)
        body = self.block(depth + 1, ps)
        self.macros = [m for m in self.macros if m[0] != name] + [(name, n)]
        return f"\t.macro {name}{r.choice([' ', ', ']) if ps else ''}{head}\n{body}\t.endm"

    def program(self, n):
        r = self.r
        self.labels, self.macros = [f"L{k}" for k in range(n)], []
        self.consts = ["K1", "ab", "a", "b"]
        out = ["\t. = 1000", "K1 = 2", "K2 = 3", "a = 1", "b = 2", "c = 3", "ab = 4", "x = 5"]
        if r.random() < .4:
            out.append(f'\t.include "{r.choice(["one.mac", "two.mac", "one.mac", "dir/one.mac", "bad.mac"])}"' + r.choice(["", " ; x"]))
            if "bad" not in out[-1]:
                self.macros.append(("incm", 1))
        for _ in range(r.randrange(1, 4)):
            out.append(self.define())
        for k in range(n):
            out.append(f"L{k}:\t{self.line(k, n) if r.random() < .3 else r.choice(['nop', 'clr r0', ''])}")
            if r.random() < .6:
                out.append(self.block(0, []).rstrip("\n"))
            if r.random() < .05:
                out.append("\t.rept 2\n\t.include \"body.mac\"\n\t.endr")
        if r.random() < .2:
            out.append("\t.if ne 1\n\t.end L0\n\t.endc" if r.random() < .5 else "\t.macro fin\n\t.end L0\n\t.endm\n\tfin\n\tfoo")
        return "\n".join(x for x in out if max(map(len, x.split("\n"))) <= 120) + "\n"


class Gen3(Gen):
    """Programs with .text, .data, .bss and .globl, and the modules of a library"""
    def ref(self):
        """An address, or a number"""
        r = self.r
        k = r.random()
        if k < .45:
            t = r.choice(self.labels)
        elif k < .75 and self.exts:
            t = r.choice(self.exts)
        elif k < .80:
            t = "."
        elif k < .85:
            return f"{r.choice(self.labels)}-{r.choice(self.labels)}"       # (often an error)
        elif k < .87:
            return self.expr()
        else:
            return r.choice(["K1", "0", "177776", "K1*3", "10."])
        return self.case(t) + r.choice(["", "", "", "+2", "-4", "+K1", "+<K1*2>"])

    def operand(self):
        g = self.r.choice(REGS)
        return self.r.choice([g, g, f"({g})", f"({g})+", f"-({g})", f"{self.ref()}({g})", f"@{self.ref()}({g})", f"#{self.ref()}", f"#{self.ref()}",
                              f"@#{self.ref()}", self.ref(), self.ref(), f"@{self.ref()}"])

    def piece(self, sect, names):
        """Lines of a section, with the labels names"""
        r = self.r
        out = []
        for name in names:
            for _ in range(r.randrange(0, 4)):
                x = r.random()
                if sect == "bss" and x < .97:
                    out.append(r.choice([".blkw 3", ".blkb 1", ".blkb 2", ".even", ". = .+4", ".blkw K1", ".even\n\t.blkw 0"]))
                elif sect == "data" and x < .9:
                    out.append(r.choice([f".even\n\t.word {self.ref()}, {self.ref()}", ".byte 1", ".byte 1, 2", ".asciz /abc/", ".even", ". = .+2",
                                         ".blkb 3", f".even\n\tmov {self.operand()}, {self.operand()}"]))
                elif x < .5:
                    out.append(f"{r.choice(TWO)} {self.operand()}, {self.operand()}")
                elif x < .62:
                    out.append(f"jsr pc, {self.ref()}")
                elif x < .74:
                    out.append(f"j{r.choice(BRANCH)[1:] if r.random() < .7 else 'br'} {r.choice(self.labels + self.exts)}")
                elif x < .78:
                    out.append(f"jsob r2, {r.choice(names)}")
                elif x < .80:
                    out.append(r.choice([f"br {r.choice(names)}", f"bne {r.choice(self.labels)}", f"sob r1, {r.choice(names)}"]))
                elif x < .82:
                    out.append(r.choice(["1$: br 1$", "jbr 2$\n\t.blkw 200\n2$: nop"]))
                elif x < .83:
                    out.append(r.choice([f".blkw {self.ref()}", f".byte {self.ref()}", f".if eq {self.ref()}\n\t.endc", f"emt {self.ref()}",
                                         f".rept {self.ref()}&1\n\t.endr", f". = {self.ref()}", f".ascii <{self.ref()}>\n\t.even"]))
                elif x < .88:
                    out.append(f".blkw {r.choice([1, 5, 100, 177])}")
                else:
                    out.append(r.choice([f".word {self.ref()}", "nop", f"clr {self.operand()}"]))
            out.append(f"{name}:")
        return "".join(x + "\n" if x[-1] == ":" else "\t" + x + "\n" for x in out)

    def module(self, prefix, glob, exts, most=4, consts=()):
        """A source: some of its labels are glob, and it refers to exts"""
        r = self.r
        own = glob + [f"{prefix}{k}" for k in range(r.randrange(1, 5))]
        r.shuffle(own)
        self.labels, self.consts, self.exts = own, ["K1"], exts
        out = ["K1 = 2"]
        g = glob + exts + [c.split()[0] for c in consts]
        r.shuffle(g)
        out += ["\t.globl " + ", ".join(g[k:k + 4]) for k in range(0, len(g), 4)] + list(consts)
        k = 0
        while k < len(own):
            n = r.randrange(1, most)
            sect = r.choice(["text", "text", "data", "bss"])
            out.append(f"\t.{sect}")
            out.append(self.piece(sect, own[k:k + n]).rstrip("\n"))
            k += n
        return "\n".join(out) + "\n"

    def library(self, nmod, good):
        """The modules, which are good, and what they define"""
        r = self.r
        glob = [[f"G{m}{c}" for c in "abc"[:r.randrange(1, 4)]] for m in range(nmod)]
        every = sum(glob, [])
        mods = []
        for m in range(nmod):
            exts = r.sample([g for g in every if g not in glob[m]], min(r.randrange(0, 4), len(every) - len(glob[m])))
            if r.random() < .5:         # (the program's, if it has it)
                exts.append(r.choice(["HOOK"] * 7 + ["NOWHERE"]))
            consts = [f"C{m} = {r.randrange(100)}."] if r.random() < .3 else []
            t = self.module("M", glob[m], exts, consts=consts)
            while not good(t):
                t = self.module("M", glob[m], exts, consts=consts)
            mods.append(t)
            every += [c.split()[0] for c in consts]
        return mods, every

    def program(self, names):
        """A program that uses some of the names"""
        r = self.r
        exts = r.sample(names, min(r.choice([0, 1, 2, 3, 6]), len(names)))
        if r.random() < .1:
            exts.append("nope")
        glob = [x for x in ["HOOK", "MINE", r.choice(names)] if r.random() < (.8 if x == "HOOK" else .05) and x not in exts]
        t = self.module("L", glob, exts, most=r.choice([2, 4]))
        if exts and r.random() < .2:
            t += f"al = {r.choice(exts)}+2\n\t.text\n\tjsr pc, al\n\tmov #al, r0\n" + r.choice(["", "", "\t.globl al\n"])
        if r.random() < .03:
            t += f"\t.{r.choice(['text', 'data', 'bss'])}\n\t.blkb {r.choice(['40000', '57000', '70000', '157000', '177777'])}\n"
        return t + r.choice(["", f"\t.end {r.choice(self.labels)}\n", "\t.end\n"])


def object_edges():
    """Programs with sections, at the limits"""
    out = []
    for body in (".text", ".data", ".bss", ".globl a", ".text\na: .byte 1", ".text\n.byte 1\n.data\n.bss\n", ".bss\n.blkb 1", ".text\n.byte 1\n.data\n.byte 2\n.bss\na: .blkb 1\n.data\n.even\n.word a",
                 "foo:\t.text", "nop\n.data", ".globl", ".globl a,", ".globl 5", ".globl a b", ".globl a\n.word a", ".globl a\n.end a", ".globl a\na = 5\n.word a",
                 ".globl a\na: .word a", ".globl nope", ".text 5", ".bss\n.word 1", ".bss\nnop", ".bss\n.byte 1", ".bss\n.ascii /a/", ".bss\n.blkb 1\n.word 1", ".bss\n.blkb 1\n.blkw 0",
                 ".bss\n.blkb 1\n.blkw 1", ".text\n. = 1000", ".text\n. = .+6\n. = .-4\nnop", ".text\na: nop\n.data\n. = a", ".data\nb: .word 1\n.text\nbr b", ".data\nb: .word 1\n.text\nsob r1,b",
                 ".data\nb: .word 1\n.text\njbr b\njne b\njsob r1,b", ".data\nb: .word 1\n.text\na: .word a+b", ".data\nb: .word 1\n.text\na: .word -b", ".data\nb: .word 1\n.text\na: .word b*2",
                 ".data\nb: .word 1\n.text\na: .word b-a", ".data\nb: .word 1\nc:\n.text\na: .word c-b, b-c, <b-c>*2, 5+b, b+5, +b, --5", ".text\na: .word --a", ".text\na: nop\nb: .word <a+b>-a", ".text\na: nop\nb: .word a/0",
                 ".text\n.word 5/0, 5", ".text\na: mov 177776, r0\n.word .", ".text\nx = a\na: .word x", ".if eq 1\n.text\n.endc\nnop", "; .text\nnop\n.word .", ".macro m\n.data\n.endm\nnop\nm\n.word .",
                 ".irpc x,<t>\n.x'ext\n.endr\nnop", ".text\na: nop\n.data\na: nop", ".text\nx = .\n.data\nx = .\n.word x", "a: .text\nb: .word a, b", ".rept 2\n.text\nnop\n.data\n.byte 5\n.endr",
                 ".text\n.blkb 157000\n", ".text\n.blkb 156777\n", ".text\n.blkb 157001\n", ".bss\n.blkb 157000\n.text\n.byte 1", ".text\n.blkb 177777\n.blkb 2", ".text\n1$: br 1$\n.data\n.word 1$", ".text\n.if df a\nhalt\n.endc\n.globl a",
                 *(f".text\na: {x}" for x in ("emt a", "trap a", "mark a", "spl a", ".byte a", ".blkb a", ".blkw a", "nop\n.if eq a\n.endc", ".iif gt a, nop",
                                              "nop\n.rept a\n.endr", ".ascii <a>\n.even", "emt a-a+5", "nop\n.rept b-a\nnop\n.endr\nb:", "mov a(r1), @a(r2)", "mov @a, @#a")),
                 "TEXT = 5\n.word TEXT", ".TEXT\n.DATA\n.Word 1"):
        out.append("".join((x if re.match(r"\w+:|\w+ =", x) else "\t" + x) + "\n" for x in body.split("\n")))
    return out


def edges():
    """Programs at the limits: the last distance a jump reaches and the first it does not..."""
    out = []
    for op in ("br", "bne", "jbr", "jne", "jlo", "sob r1,", "jsob r1,"):
        for n in (61, 62, 63, 64, 65, 126, 127, 128, 129):
            out.append(f"\t. = 1000\na:\t.blkw {n}.\n\t{op} a\nb:\t.word b, a\n")
            out.append(f"\t. = 1000\n\t{op} a\nb:\t.blkw {n}.\na:\t.word b, a\n")
            out.append(f"\t. = 1000\n\t{op} a+1\nb:\t.blkw {n}.\na:\t.word b, a\n")
    # a jump that becomes long pushes another out of reach, and so on
    for n in (122, 123, 124, 125, 126, 127):
        out.append("\t. = 1000\n" + "".join(f"a{k}:\tjeq a{k + 1}\n\t.blkw {n}.\n" for k in range(6)) +
                   "a6:\tnop\n\tjbr a5\n\tjbr a6\n\t.word a0,a1,a2,a3,a4,a5,a6\n")
        out.append("\t. = 1000\na:\tjeq e\n\tjne e\n\tjbr e\n" + f"\t.blkw {n}.-4\ne:\t.word e\n")
    # a label that moves by 256 bytes between two passes: 64 jumps become long
    out.append("\t. = 1000\n" + "\tjeq far\n" * 64 + "x:\t.word x\n\t.blkw 300\nfar:\t.word x, far\n")
    for line in ("mov a(r1,r2),r0", "mov (r1,r2)", ".word 1,(2,3),4", ".word (1),2", "mov @r1,r2", "mov @(r1),@(r2)+", "clr @2(r1)",
                 "clr @(pc)", "mov #,r0", "mov r0,", "mov ,r0", "mov r0", "mov r0,r1,r2", "mov", "clr", "clr r0,r1", "nop r0", "rts", "rts 5",
                 "rts r8", "jsr r1", "jsr a,r1", "sob r1", "mul r1,a", "mul r1", "br", "jbr", "jsob r0", ".blkb", ".blkw", ".word", ".byte",
                 ".word 1,", ".word ,1", ".ascii", ".ascii /ab", ".ascii <1", ".ascii <x>", ".asciz", ".ascii /a/<5>/b/ <6> ", ".error why",
                 ".even 5", "a=5", "a = 5 = 6", "b = a", "b =", "= 5", ".=", ". = 2000", ".=.+2", ". = x", "1$:", "1$: 1$:", "2$", "br 3$",
                 "jr a", "j", "jmp", "jmp r1", "jmp @a", "jxx a", "jbrr a", "emt 5,6", "emt ,6", "trap a", "spl 9.", "mark 100", "q::", ":",
                 ".word 8", ".word 18", ".word 18.", ".word 0x", ".word 0xg", ".word 0x1FFFF", ".word 1.5", ".word 1a", ".word 0x12.", ".word a b",
                 ".word --5", ".word +-+5", ".word 5-", ".word *5", ".word 5**6", ".word 5*-6", ".word <5", ".word 5>", ".word <>", ".word <<1>+2>*3",
                 ".word 7/2", ".word 177777/2", ".word 5/0", ".word 'a", ".word '", ".word 'ab", '.word "ab', '.word "a', ".word ';, '\\",
                 ".word $", ".word _a$.b", ".word .", ".word .+.", ".word ..", "a.b: .word a.b", "x9_$: nop", "9x: nop", "mov#1,r0", "mov\t#1\t,\tr0 ",
                 "MOV #A,R0", "Mov @#a(r0),r1", "mov -(r1)+,r0", "mov -2(r1),r0", "mov -(2)(r1),r0", "mov (r1)-,r0", "mov @-2(r1),r0", "mov (r1)(r2),r0",
                 "mov (sp)+,-(sp)", "mov pc,sp", "mov r9,r0", "mov @#,r0", "mov @,r0", "mov #-1,@#177776", "add #'a-'A,r0", "cmp r0 , #<1+2>",
                 ".byte 400,-1", ".blkb 65535.", "foo bar", ".foo", "mov r0,r1 r2", "; mov", "a: .word a ;x;y", ".ascii ;x;", ".word 2+3*4!1&7",
                 "xor r1,(r2)", "xor (r2),r1", "ash #-1,r0", "ashc r1", "mtps #340", "swab (r1)", "reset", "wait;", "wait:", ".end 5", ".end zz", ".end 1,2"):
        out.append(f"\t. = 1000\na:\tnop\n\t{line}\nc:\t.word c\n")
    for t in (".macro m a, a\n\t.word a\n\t.endm\n\tm 1, 2\n\tm 3", ".irp x, < a >, b , <c>\n\t.asciz /x/\n\t.endr",
              ".irp x, < a , b >\n\t.asciz /x/\n\t.endr", ".macro m a\n\t.asciz |'a'a''a a'b|\n\t.endm\n\tm 5\n\tm <x y>",
              # (what the expansions take is let go)
              f".macro m a\n\t.iif nb a, x = x + 1\n\t.endm\nx = 0\n\t.rept 3000.\n\tm <{'1+' * 40}1>\n\t.endr\n\t.word x",
              ".macro m n\n\t.if ne n\n\t.word n\n\tm n-1\n\t.endc\n\t.endm\n\tm 10.", ".macro m n\n\tm n+1\n\t.endm\n\tm 1\n\tnop",
              ".macro m\n\t.macro k\n\t.word 5\n\t.endm\n\t.endm\n\tm\n\tk\n\tm\n\tk", ".rept 3\n\t.rept 2\n1$:\tbr 1$\n\t.endr\n1$:\tbr 1$\n\t.endr",
              ".macro m\n\t.if eq 0\n\t.mexit\n\t.endc\n\tnop\n\t.endm\n\tm\n\thalt", ".rept 3\n\t.if ne 0\n\t.iff\n\tnop\n\t.mexit\n\t.endc\n\thalt\n\t.endr",
              ".if eq 0\n\tnop\n\t.macro m\n\t.endc\n\t.endm\n\tm\n\thalt\n\t.endc", ".if eq 0\n\tnop", ".macro m\n\t.if eq 0\n\tnop\n\t.endm\n\tm\n\thalt",
              ".irp a,<1,2>\n\t.irp b,<a,3>\n\t.word a,b\n\t.endr\n\t.word a\n\t.endr", ".irpc a,12\n\t.irpc b,34\n\t.word a'b\n\t.endr\n\t.word a\n\t.endr",
              ".macro mov a\n\tnop\n\t.endm\n\tmov r0,r1", ".macro jne a\n\t.endm", ".macro m.x$ a\n\t.word a\n\t.endm\n\tM.X$ 7\n\tm.x 7",
              ".if df x\n\tnop\n\t.endc\nx = 1\n\t.if df x\n\thalt\n\t.endc", ".include \"one.mac\"\n\t.include \"two.mac\"\n\tincm 6",
              ".macro m\n\t.include \"body.mac\"\n\t.endm\n\tm\n\tm", ".macro m\n\t.end\n\t.endm\n\tm\n\tfoo", ".macro m\n\t.if eq 0\n\t.end\n\t.endc\n\t.endm\n\tm"):
        out.append("\t. = 1000\n\t" + t + "\n")
    out.append("\t.macro m\n\tnop\n\t.endm\na:\n1$:\tnop\n 1: x\n\t1$ x\n\tm\n")  # (no macro begins so)
    out += ["", "\n", "nop", "\t.word 1", ".end", ". = 1\n.byte 1\n", ". = 177776\n.word 1", "x = y\ny = z\nz = 5\n.word x\n", "w = x\nx = y\ny = z\nz = 400\n.word w\n",
            "x = x+1\n.word x\n", "x = 1\n.word x\nx = 2\n.word x\n", "a: nop\na = 5\n", "a = 5\na: nop\n", "a:\nA:\n",
            "a: 1$: br 1$\nb: br 1$\n", "a: 1$: br 1$\nb: 1$: br 1$\n", "v: .blkb e-v\ne: .word e\n", "\t.word " + ",".join("1" for _ in range(70))]
    return out


def spoil(r, text):
    """text with some characters changed, gone or doubled"""
    t = list(text)
    for _ in range(r.choice([1, 2, 3, 6])):
        k = r.randrange(len(t))
        t[k] = r.choice(["", t[k] * 2, r.choice("()+-#@,.;:<>'\"0189$_aR %?=&!*/ \t\n"), r.choice("()+-#@,.;:<>=")])
    return "".join(t)


def flat(path, dirs, depth=0):
    """A source with its .include's in their place"""
    out = []
    for line in open(path, encoding="utf-8"):
        m = re.match(r'\s*\.include\s+"([^"]+)"', line, re.I)
        if not m or depth > 8:
            out.append(line.rstrip("\n"))
            continue
        f = next(p for p in (os.path.join(d, m.group(1)) for d in [os.path.dirname(path)] + dirs) if os.path.isfile(p))
        out.append("; " + line.strip())
        out += flat(f, dirs, depth + 1)
    return out


def sources():
    """(name, text) of the repository's absolute sources without what it has not yet"""
    out = []
    files = subprocess.run(["git", "ls-files", "sw/*.s"], cwd=ROOT, capture_output=True, text=True).stdout.split()
    dirs = [os.path.join(ROOT, "sw", *d.split("/")) for d in ("socs/tang9k", "libsys", "basic", "include", "include/conv6502", "monitor")]
    for f in files:
        try:
            t = "\n".join(flat(os.path.join(ROOT, f), dirs)) + "\n"
        except (StopIteration, UnicodeDecodeError):
            continue
        code = "\n".join(x.split(";")[0] for x in t.split("\n")).lower()
        if re.search(r"^\s*(\w+:\s*)?\.(text|data|bss|psect|globl|weak|case)\b", code, re.M):
            continue
        if not t.isascii() or max(map(len, t.split("\n"))) > 160 or len(t) > 65000:
            continue
        out.append((f, t))
    return out


def as11(d, name):
    import asm11
    r = subprocess.run([asm11.tool("as11"), "--dump", name], cwd=d, capture_output=True, text=True, encoding="latin-1")
    if r.returncode:
        errs = []
        for line in r.stderr.splitlines():
            m = re.match(r"([\w.]+):(\d+)(?: \([\w.$]+\))*: (.*)$", line)
            if m:
                errs.append(("" if m.group(1) == name else m.group(1), int(m.group(2)), m.group(3)))
            elif re.match(r"\.\.\. and \d+ more|\.if without|the sizes", line):
                errs.append(("", 0, line))      # (of no line)
            elif not errs:
                return "odd", r.stderr
        return "err", errs
    entry, code = None, {}
    for line in r.stdout.splitlines():
        if line == "L":
            break
        p = line.split()
        if p[0] == "E" and p[1] != "-":
            entry = int(p[1], 8)
        elif p[0] == "B":
            for k, b in enumerate(bytes.fromhex(p[2])):
                code[int(p[1], 8) + k] = b
    low, high = (min(code), max(code) + 1) if code else (0, 0)
    return "ok", (low if entry is None else entry, low, high, bytes(code.get(a, 0) for a in range(low, high)))


def native(exe, d, names):
    out = {}
    for k in range(0, len(names), 100):
        r = subprocess.run([exe] + names[k:k + 100], cwd=d, capture_output=True, text=True, encoding="latin-1")
        if r.returncode:
            raise RuntimeError(f"asm_native: exit {r.returncode}: {r.stdout[-300:]}{r.stderr[-300:]}")
        for part in r.stdout.split("FILE ")[1:]:
            lines = part.split("\n")
            head = lines[1].split()
            if head[0] == "OK":
                low, n, size = map(int, head[3:6])
                out[lines[0]] = "ok", (int(head[2]), low, low + n, bytes.fromhex(lines[2])), size
            else:
                e = [x.split("|") for x in lines[2:] if x]
                out[lines[0]] = "err", [(x[0], int(x[1]), x[2]) for x in e], [x[3] for x in e]
    return out


# (what only the native says: its limits)
LIMITS = ("the line is over 160 characters", "the arguments are too long", "the name is too long", "the macros are too long",
          ".if nested too deeply")


def compare(want, got):
    """What is different, None, or "limit" if the program is too much for the native"""
    if got[0] == "err" and any(e[2] in LIMITS for e in got[1]):
        return "limit"
    if want[0] != got[0]:
        return f"as11 {want[0]} {str(want[1])[:300]}; native {got[0]} {str(got[1])[:300]}"
    if want[0] == "ok":
        if want[1] != got[1]:
            (e1, l1, h1, c1), (e2, l2, h2, c2) = want[1], got[1]
            k = next((i for i in range(min(len(c1), len(c2))) if c1[i] != c2[i]), None)
            return f"entry {e1:o} {e2:o}, {l1:o}-{h1:o} {l2:o}-{h2:o}, the code from {k if k is None else oct(l1 + k)}"
        return None
    if re.match("cannot find|.include nested", want[1][0][2]):  # (as11 stops there, before anything else)
        f, line, msg = want[1][0]
        if "/" in msg:                  # (the machine has no directories)
            return None
        return None if any(e[:2] == (f, line) and e[2] in msg for e in got[1]) else f"as11 {want[1][0]}; native {got[1][:3]}"
    for k, (f, line, msg) in enumerate(got[1]):
        if k >= len(want[1]):
            return f"one more error: {f}:{line}: {msg}"
        f1, line1, msg1 = want[1][k]
        if line1 and (f1, line1) != (f, line) or not (msg in msg1 or any(b == msg and re.match(a, msg1) for a, b in SAME)):
            return f"error {k + 1}: as11 {f1}:{line1}: {msg1}; native {f}:{line}: {msg}"
    if len(got[1]) < 20 and len(got[1]) != len(want[1]):
        return f"{len(want[1])} errors, the native {len(got[1])}"
    return None


# (the native's errors that are ld11's)
LINK = {"not here nor in LIBSYS.A": "undefined: {}", "LIBSYS.A needs it": "undefined: {}", "it is in LIBSYS.A too": "{}: defined in",
        "LIBSYS.A goes past 117777": "past 117777", "the program goes past 157777": "the program goes past"}


WHOLE = ("a global cannot be another's", "the entry must be in this source")


def linked(d, name, lib):
    """What as11 and ld11 make of a program with sections -> ("ok", (entry, low, high, code), size),
    as11's ("err", errors) or ld11's ("link", its text)"""
    import asm11
    o, px = name[:-2] + ".o", name[:-2] + ".px"
    r = subprocess.run([asm11.tool("as11"), "-o", o, name], cwd=d, capture_output=True, text=True, encoding="latin-1")
    if r.returncode:
        if r.stderr.startswith("as11: "):       # (of the whole object)
            return "whole", r.stderr
        return as11(d, name)
    with open(os.path.join(d, o), "rb") as f:
        if f.read(4) != b"uPO1":                # (without sections, after all)
            w = as11(d, name)
            return w + (w[1][2] - w[1][1],) if w[0] == "ok" else w
    r = subprocess.run([asm11.tool("ld11"), "-o", px, o, lib], cwd=d, capture_output=True, text=True, encoding="latin-1")
    if r.returncode:
        return "link", r.stderr
    with open(os.path.join(d, px), "rb") as f:
        b = f.read()
    w = [b[k] | b[k + 1] << 8 for k in range(0, 28, 2)]
    return "ok", (w[4], w[8], w[8] + w[9], b[28:]), w[10]


def compare_linked(want, got):
    if got[0] == "err" and want[0] != "link":           # (as11 stops before linking, or looking at it all)
        k = [i for i, e in enumerate(got[1]) if e[2] not in LINK and e[2] not in WHOLE]
        got = ("err", [got[1][i] for i in k]) if k else got
    if want[0] == "whole":
        return None if got[0] == "err" and any(e[2] in WHOLE or e[2] in LINK for e in got[1]) else f"as11: {want[1]}; the native takes it"
    if want[0] != "link":
        if want[0] == got[0] == "ok" and want[2] != got[2]:
            return f"in memory {want[2]} bytes, the native {got[2]}"
        return compare(want, got)
    if got[0] != "err" or any(e[2] not in LINK for e in got[1]):
        return f"ld11: {want[1][:200]}; native {got[0]} {str(got[1])[:200]}"
    # (with two things wrong, each may tell another first: ld11 looks for what is
    # defined twice, for what is undefined, and only then at the sizes)
    told = [LINK[e[2]].format(what) for e, what in zip(got[1], got[2])]
    if any(t in want[1] for t in told) or ("needs it" in got[1][0][2] and "defined in" in want[1]):
        return None
    return f"{got[1][0][2]} {got[2][0]}; ld11: {want[1][:300]}"


def libraries(d, r, n):
    """Directories with a library each, LIBSYS.A, and the names in it: n made at random, and the boards'"""
    import asm11
    import images
    out = []

    def run(cmd, where):
        x = subprocess.run(cmd, cwd=where, capture_output=True, text=True)
        if x.returncode:
            raise RuntimeError(f"{' '.join(cmd)}: {x.stderr}")
    for k in range(n):
        x = os.path.join(d, f"lib{k}")
        os.makedirs(x, exist_ok=True)
        made = []

        def good(t):
            m = f"mod{len(made)}"
            with open(os.path.join(x, m + ".s"), "w", newline="\n") as f:
                f.write(t)
            if subprocess.run([asm11.tool("as11"), "-o", m + ".o", m + ".s"], cwd=x, capture_output=True).returncode:
                return False
            made.append(m)
            return True
        mods, names = Gen3(r).library(r.choice([1, 2, 5, 9]), good)
        os.makedirs(os.path.join(x, "whole"), exist_ok=True)        # (ld11 knows libsys by its name)
        run([asm11.tool("ar11"), "c", "whole/libsys.a"] + [f"mod{m}.o" for m in range(len(mods))], x)
        out.append((x, "whole/libsys.a", [m for m in names if m not in ("HOOK", "NOWHERE")]))
    for b in ("tang9k", "tang20k"):
        x = os.path.join(d, b)
        os.makedirs(x, exist_ok=True)
        images.build(b)
        lib = os.path.join(ROOT, "build", b, "cc11", "libsys.a")
        t = subprocess.run([asm11.tool("ar11"), "t", lib], capture_output=True, text=True).stdout
        out.append((x, lib, re.findall(r"(?m)^    (\S+)$", t)))
    for x, lib, _ in out:
        run([asm11.tool("ar11"), "s", "LIBSYS.A", lib], x)
    return out


def check_linked(d, exe, n, seed):
    """-> (the differences, how many programs of each kind)"""
    r = random.Random(seed)
    bad, count, jobs = [], {"ok": 0, "err": 0, "link": 0, "whole": 0, "odd": 0}, []
    edge = object_edges()
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        for k, (x, lib, names) in enumerate(libraries(d, r, max(n // 20, 4))):
            tests = [Gen3(r).program(names) for _ in range(20)] + (edge if not k else [])
            if names:                           # libsys below page 5, or not, or the whole too long
                tests += [f"\t.globl {names[0]}\n\t.{s}\n\t.blkb {v:o}\n\t.text\n\tjsr pc,{names[0]}\n"
                          for s in ("text", "data") for v in (0o100000, 0o114770, 0o116776, 0o150000)]
                # (it is used in the second pass, but not in the last)
                tests.append(f"\t.globl {names[0]}\n\t.text\n\tnop\n\t.if eq y\n\t.word {names[0]}\n\t.endc\ny = x\nx = 1\n")
            files = [f"t{i}.s" for i in range(len(tests))]
            for f, t in zip(files, tests):
                with open(os.path.join(x, f), "w", newline="\n") as h:
                    h.write(t)
            jobs.append((x, files, native(exe, x, files), [ex.submit(linked, x, f, lib) for f in files]))
        for x, files, got, want in jobs:
            for f, w in zip(files, want):
                w = w.result()
                e = compare_linked(w, got[f])
                count[w[0]] += 1
                if e:
                    bad.append(f"{os.path.basename(x)}/{f}: {e}")
    return bad, count


def check(d, n=400, seed=1):
    import asm11
    import emu
    os.makedirs(d, exist_ok=True)
    asm11.tool("as11")
    exe = os.path.join(d, "asm_native" + (".exe" if os.name == "nt" else ""))
    u = os.path.join(ROOT, "sw", "utils")
    cmd = [emu.compiler(), "-O1", "-std=c11", "-Wall", "-Wextra", "-o", exe, os.path.join(HERE, "asm_native.c")]
    cmd += [os.path.join(u, "asm", f) for f in ("asm_sym.c", "asm_expr.c", "asm_ins.c", "asm_line.c", "asm_src.c", "asm_mac.c", "asm_link.c")]
    cmd += [os.path.join(u, "edit", "text.c")] + sum([["-I", os.path.join(u, x)] for x in ("common", "edit", "asm")], ["-I", os.path.join(ROOT, "toolchain", "src")])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode or r.stderr.strip():
        print(f"FAIL: the native assembler does not build:\n{r.stderr}")
        return False
    r = random.Random(seed)
    for name, text in Gen2.INC.items():
        for path in (d, os.path.join(d, "dir")):
            os.makedirs(path, exist_ok=True)
            with open(os.path.join(path, name), "w", newline="\n") as f:
                f.write(text)
    tests = [(f"p{k}.s", Gen(r).program(r.choice([3, 10, 40, 150, 400]))) for k in range(n)]
    tests += [(f"m{k}.s", Gen2(r).program(r.choice([1, 2, 4, 10, 30]))) for k in range(2 * n)]
    tests += [(f"q{k}.s", t) for k in range(3 * n)
              for t in [spoil(r, Gen2(r).program(r.choice([1, 3, 8])) if k % 3 else Gen(r).program(r.choice([3, 10, 30])))]
              if not re.search(r"(?i)\.(text|data|bss|psect|globl|weak|case)\b", t)
              and max(map(len, t.split("\n"))) <= 160]
    tests += [(f"e{k}.s", t) for k, t in enumerate(edges())]
    real = sources()
    tests += [(f"r{k}.s", t) for k, (_, t) in enumerate(real)]
    for name, text in tests:
        with open(os.path.join(d, name), "w", encoding="latin-1", newline="\n") as f:
            f.write(text)
    names = [t[0] for t in tests]
    got = native(exe, d, names)
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        want = list(ex.map(lambda x: as11(d, x), names))
    bad, count = [], {"ok": 0, "err": 0, "odd": 0, "limit": 0}
    for name, w in zip(names, want):
        e = compare(w, got[name]) if w[0] != "odd" else None
        if e == "limit" and name[0] == "e":
            e = f"too much for the native: {got[name][1][:2]}"
        count["limit" if e == "limit" else w[0]] += 1
        if e and e != "limit":
            bad.append(f"{real[int(name[1:-2])][0] if name[0] == 'r' else name}: {e}")
    more, kinds = check_linked(d, exe, n, seed)
    bad += more
    for b in bad[:20]:
        print("  " + b)
    if bad:
        print(f"FAIL: the native assembler, unlike as11 in {len(bad)} of {len(tests) + sum(kinds.values())} programs (in {d})")
    else:
        print(f"PASS: the native assembler as as11: {count['ok']} programs with the same code, {count['err']} with the same "
              f"errors ({len(real)} sources of the repository; {count['limit']} too long for it); with "
              f"sections and a library {kinds['ok']} linked as ld11, {kinds['err'] + kinds['whole']} with as11's errors, {kinds['link']} with ld11's")
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    s = int(a[a.index("--seed") + 1]) if "--seed" in a else 1
    sys.exit(0 if check(os.path.join(HERE, "build", "asm_native"), int(a[0]) if a and a[0].isdigit() else 400, s) else 1)
