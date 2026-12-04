"""Test as11: the toolchain's assembler (toolchain/src/as11.c) against asm11.

Both must give the same for every source: the bytes, the symbols (and the order
they were defined in), the entry address, the listing, or the same errors.
  1. every source of the project (sw/, sim/, and private/ if it is there), with
     each set of include directories (none, and each SoC's symbols);
  2. the cases of sim/asm_check.py;
  3. random programs, valid and not, from a grammar of the syntax.

  python sim/as11_check.py [N]       (N random programs: 3000)
"""
import glob
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, HERE)
import as11  # noqa: E402
import asm11  # noqa: E402


def result(mod, text, path, inc):
    """What an assembler gives: ('ok', bytes, symbols, entry, listing) or ('error', text)."""
    a = mod.Assembler(inc)
    try:
        a.run(text, path)
    except mod.AsmError as e:
        return ("error", str(e))
    except Exception as e:                      # (asm11 itself fails: say so)
        return ("crash", f"{type(e).__name__}: {e}")
    return ("ok", dict(sorted(a.bytes.items())), list(a.sym.items()), a.entry, a.listing())


def diff(a, b):
    """The first difference between two results, as text."""
    if a[0] != b[0]:
        return f"asm11 {a[0]} ({str(a[1])[:300]}), as11 {b[0]} ({str(b[1])[:300]})"
    if a[0] != "ok":
        return None if a[1] == b[1] else f"errors:\n  asm11: {a[1][:600]}\n  as11:  {b[1][:600]}"
    names = ("bytes", "symbols", "entry", "listing")
    for k, (x, y) in enumerate(zip(a[1:], b[1:])):
        if x == y:
            continue
        if names[k] == "listing":
            xl, yl = x.split("\n"), y.split("\n")
            for i, (p, q) in enumerate(zip(xl + [""] * 9, yl + [""] * 9)):
                if p != q:
                    return f"listing line {i + 1}:\n  asm11: {p!r}\n  as11:  {q!r}"
        if names[k] == "bytes":
            for adr in sorted(set(x) | set(y)):
                if x.get(adr) != y.get(adr):
                    return f"byte {adr:06o}: asm11 {x.get(adr)}, as11 {y.get(adr)}"
        if names[k] == "symbols":
            for i, (p, q) in enumerate(zip(x + [None] * 9, y + [None] * 9)):
                if p != q:
                    return f"symbol {i}: asm11 {p}, as11 {q}"
        return f"{names[k]}: asm11 {str(x)[:200]}, as11 {str(y)[:200]}"
    return None


def compare(text, path=None, inc=(), what=""):
    a = result(asm11, text, path, list(inc))
    b = result(as11, text, path, list(inc))
    d = diff(a, b)
    if d:
        print(f"DIFF {what}: {d}")
        return False, a[0]
    return True, a[0]


# ------------------------------------------------------------------ 1. the sources
def sources():
    files = []
    for top in ("sw", "sim", "private"):
        for ext in ("s", "mac"):
            files += glob.glob(os.path.join(ROOT, top, "**", "*." + ext), recursive=True)
    files = [f for f in files if os.sep + "build" + os.sep not in f]
    incs = [[]] + [[d] for d in sorted(glob.glob(os.path.join(ROOT, "sw", "socs", "*")))]
    ok, n, kinds = True, 0, {}
    for f in sorted(files):
        try:
            text = open(f, encoding="utf-8").read()
        except UnicodeDecodeError:
            continue
        uses_soc = "updp11_soc.mac" in text or ".include" in text
        for inc in (incs if uses_soc else [[]]):
            good, kind = compare(text, f, inc, f"{os.path.relpath(f, ROOT)} {inc}")
            ok &= good
            n += 1
            kinds[kind] = kinds.get(kind, 0) + 1
    print(f"{'ok' if ok else 'FAIL'}  sources: {len(files)} files, {n} assemblies {kinds}")
    return ok


# ------------------------------------------------------------------ 2. asm_check's cases
class Twin:
    """asm11's Assembler that also runs as11 and checks that it gives the same."""
    bad = []

    def __init__(self, include_dirs=()):
        self.inc = list(include_dirs)
        self.a = asm11.Assembler(self.inc)

    def run(self, text, path=None):
        good, _ = compare(text, path, self.inc, "asm_check")
        if not good:
            Twin.bad.append(text)
        return self.a.run(text, path)

    def __getattr__(self, k):
        return getattr(self.a, k)


def cases():
    import asm_check
    asm_check.Assembler = Twin
    n = 0
    for f in asm_check.CASES:
        try:
            f()
        except asm11.AsmError:
            pass
        n += 1
    ok = not Twin.bad
    print(f"{'ok' if ok else 'FAIL'}  asm_check: {n} cases")
    return ok


# ------------------------------------------------------------------ 3. random programs
REGS = ["r0", "r1", "R2", "r3", "r4", "r5", "sp", "pc", "R7"]
DOUBLE = ["mov", "movb", "cmp", "cmpb", "bit", "bitb", "bic", "bicb", "bis", "bisb", "add", "sub",
          "MOV"]
SINGLE = ["clr", "clrb", "com", "inc", "dec", "neg", "adc", "sbc", "tst", "tstb", "ror", "rol",
          "asr", "asl", "swab", "sxt", "jmp", "mtps", "mfps"]
BRANCHES = ["br", "bne", "beq", "bge", "blt", "bgt", "ble", "bpl", "bmi", "bhi", "blos", "bvc",
            "bvs", "bcc", "bcs", "bhis", "blo"]
JUMPS = ["jbr", "jne", "jeq", "jge", "jlt", "jgt", "jle", "jpl", "jmi", "jhi", "jlos", "jcc",
         "jcs", "jhis", "jlo", "jvc", "jvs"]


class Gen:
    def __init__(self, rnd):
        self.r = rnd
        self.labels = []
        self.consts = ["k1", "K2", "big", "x.y", "$z"]

    def num(self):
        r = self.r
        return r.choice([f"{r.randrange(8)}", f"{r.randrange(0o200000):o}", f"{r.randrange(1000)}.",
                         f"0x{r.randrange(65536):X}", f"'{r.choice('AZaz09 ;<>,')}",
                         f'"{r.choice("ABab")}{r.choice("CDcd")}', "-1", "177777", "89"])

    def term(self):
        r = self.r
        k = r.random()
        if k < 0.35:
            return self.num()
        if k < 0.55 and self.labels:
            return r.choice(self.labels)
        if k < 0.65:
            return r.choice(self.consts)
        if k < 0.72:
            return "."
        if k < 0.78:
            return f"{r.randrange(1, 4)}$"
        if k < 0.85:
            return "<" + self.expr(1) + ">"
        if k < 0.87:
            return "undefd"
        return self.num()

    def expr(self, depth=0):
        r = self.r
        e = self.term()
        for _ in range(r.randrange(3) if depth < 2 else 0):
            e += r.choice(["+", "-", "*", "/", "&", "!", " + ", "-"]) + self.term()
        if r.random() < 0.05:
            e = "-" + e
        if r.random() < 0.02:
            e = r.choice(["", "+", "1+", "<1", "1>", "1 2", "@"])
        return e

    def operand(self):
        r = self.r
        g = r.choice(REGS)
        return r.choice([g, g, f"({g})", f"({g})+", f"@({g})+", f"-({g})", f"@-({g})",
                         f"{self.expr()}({g})", f"@{self.expr()}({g})", f"#{self.expr()}",
                         f"@#{self.expr()}", self.expr(), "@" + self.expr(), f"({g}", "r8",
                         f"(  {g} )"])

    def instr(self):
        r = self.r
        k = r.random()
        if k < 0.3:
            return f"{r.choice(DOUBLE)} {self.operand()}, {self.operand()}"
        if k < 0.5:
            return f"{r.choice(SINGLE)} {self.operand()}"
        if k < 0.6:
            t = r.choice(self.labels + [".", ".+4", "1$", "2$"]) if self.labels else "."
            return f"{r.choice(BRANCHES)} {t}"
        if k < 0.7:
            t = r.choice(self.labels + ["1$"]) if self.labels else "."
            return f"{r.choice(JUMPS)} {t}"
        return r.choice([
            f"sob {r.choice(REGS)}, {r.choice(self.labels or ['.'])}",
            f"jsr pc, {self.operand()}", f"jsr r5, {self.operand()}", f"xor r1, {self.operand()}",
            f"mul {self.operand()}, r2", f"div {self.operand()}, r0", f"ash #{r.randrange(-8, 8)}, r1",
            f"ashc {self.operand()}, r3", "rts pc", f"rts {r.choice(REGS)}", "rts",
            f"mark {self.num()}", f"spl {r.randrange(8)}", "emt", f"emt {self.num()}", f"trap {self.num()}",
            r.choice(["halt", "wait", "rti", "bpt", "iot", "reset", "rtt", "nop", "clc", "sec", "ccc",
                      "scc", "sev", "sez", "sen", "clv", "clz", "cln"]),
            "mov r0", "clr", "sob r9, .", "frob r1", "mul r1"])

    def directive(self):
        r = self.r
        return r.choice([
            f".word {self.expr()}, {self.expr()}", f".word {self.expr()}", f".byte {self.expr()}, {self.num()}",
            f".blkw {r.randrange(4)}", f".blkb {r.randrange(5)}", ".even",
            f".ascii /{self.txt()}/", f".asciz \"{self.txt()}\"", f".ascii <{self.num()}>/{self.txt()}/<15><12>",
            f".ascii |a;b|", ".asciz //", ".ascii", f". = .+{r.randrange(0, 6)}",
            f"{r.choice(self.consts)} = {self.expr()}", f".= {self.expr()}", ".word", ".byte",
            ".blkw", ".word ,", ".error bad", f".iif ne {self.expr()}, .word 7",
            f".iif df {r.choice(self.consts)}, .byte 1", f".iif idn <a>,<A>, .word 3",
            ".iif b <>, .word 4", ".iif nb , .word 5", ".iif zz 1, .word 6", ".iif eq 0", ".endc",
            ".mexit", ".endm", ".endr", ".include \"nothere.mac\""])

    def txt(self):
        return "".join(self.r.choice("abc XYZ 0;'\"<>,") for _ in range(self.r.randrange(6)))

    def block(self, n, depth=0):
        r = self.r
        out = []
        for _ in range(n):
            k = r.random()
            pre = ""
            if r.random() < 0.25:
                name = r.choice(["start", "loop", "l2", "L3", "a.b", "_x", "$y", "next", "loop"])
                self.labels.append(name)
                pre = f"{name}: "
            elif r.random() < 0.15:
                pre = f"{r.randrange(1, 4)}$: "
            if r.random() < 0.05:
                pre += pre
            if k < 0.55:
                s = self.instr()
            elif k < 0.8:
                s = self.directive()
            elif k < 0.87 and depth < 2:
                s = f".if {r.choice(['eq', 'ne', 'gt', 'lt', 'ge', 'le', 'df', 'ndf', 'b', 'nb', 'idn', 'dif', 'zz'])} " \
                    f"{r.choice([self.expr(), r.choice(self.consts), '<>', '<a>,<b>', 'a,a', ''])}\n"
                s += "\n".join(self.block(r.randrange(3), depth + 1))
                if r.random() < 0.5:
                    s += "\n" + r.choice([".iff", ".ift", ".iftf"]) + "\n" + "\n".join(self.block(r.randrange(2), depth + 1))
                if r.random() < 0.95:
                    s += "\n.endc"
            elif k < 0.92 and depth < 2:
                kind = r.choice([".rept 2", f".rept {r.randrange(4)}", ".irp x, <1, 2, 3>", ".irp q, a, b",
                                 ".irpc c, <ab1>", ".irp", ".rept"])
                body = "\n".join(self.block(r.randrange(3), depth + 1))
                if "irp" in kind:
                    body += "\n.word " + kind.split()[1].rstrip(",") if len(kind.split()) > 1 else ""
                s = f"{kind}\n{body}\n" + (".endr" if r.random() < 0.95 else "")
            elif depth < 2:
                name = r.choice(["m1", "push", "M2", "mov", "dbl"])
                s = f".macro {name} a, b=7, c\n.word a, b'1\n" + "\n".join(self.block(r.randrange(3), depth + 1))
                s += "\n" + r.choice(["", ".mexit\n.word 99", ".if b c\n.mexit\n.endc"]) + "\n.endm\n"
                s += f"{name} {self.expr()}\n{name} <1,2>, , 3\n{name}\n{name} 1,2,3,4"
            else:
                s = self.instr()
            if r.random() < 0.3:
                s += "\t; " + self.txt()
            out.append(pre + s)
        return out

    def program(self):
        r = self.r
        lines = [f"\t. = {r.choice(['1000', '0', '177770', '2000'])}"]
        lines += self.block(r.randrange(4, 25))
        if r.random() < 0.7:
            lines.append(f"\t.end {r.choice(self.labels + ['.', '1000', ''])}")
        lines.append(r.choice(["", "after the end: anything", "\tmov"]))
        return "\n".join(lines) + "\n"


class Clean:
    """Valid programs: what assembles (the bytes and the listing get compared)."""

    def __init__(self, rnd):
        self.r = rnd
        self.n = 0
        self.labels = [f"l{k}" for k in range(rnd.randrange(3, 12))]
        self.used = 0

    def term(self):
        r = self.r
        return r.choice([f"{r.randrange(0o200000):o}", f"{r.randrange(300)}.", f"0x{r.randrange(65536):x}",
                         f"'{r.choice('AZaz09 ;,')}", f'"{r.choice("AB")}{r.choice("cd")}', "K1", "k2",
                         r.choice(self.labels), ".", f"<{r.randrange(8)}*K1-k2>", "-1"])

    def expr(self):
        r = self.r
        e = self.term()
        for _ in range(r.randrange(3)):
            e += r.choice(["+", "-", "*", "&", "!", " + "]) + self.term()
        if r.random() < 0.1:
            e += "/3"
        return e

    def operand(self):
        r = self.r
        g = r.choice(REGS)
        return r.choice([g, f"({g})", f"({g})+", f"@({g})+", f"-({g})", f"@-({g})", f"{self.expr()}({g})",
                         f"@{self.expr()}({g})", f"#{self.expr()}", f"@#{self.expr()}",
                         r.choice(self.labels), "@" + r.choice(self.labels), f"@({g})"])

    def stmt(self, depth=0):
        r = self.r
        k = r.random()
        if k < 0.3:
            return f"{r.choice(DOUBLE)} {self.operand()}, {self.operand()}"
        if k < 0.45:
            return f"{r.choice(SINGLE)} {self.operand()}"
        if k < 0.55:
            return f"{r.choice(JUMPS)} {r.choice(self.labels)}"
        if k < 0.6:
            self.n += 1
            return f"{self.n}$: dec r0\n\t{r.choice(BRANCHES)} {self.n}$\n\tsob r1, {self.n}$"
        if k < 0.68:
            return r.choice([f".word {self.expr()}, {self.expr()}", f".byte {self.expr()}, 7\n\t.even",
                             f".ascii /{self.txt()}/<15>\n\t.even", f".asciz \"{self.txt()}\"\n\t.even",
                             f".blkw {r.randrange(12):o}", f".blkb {r.randrange(30):o}\n\t.even",
                             f"mul {self.operand()}, r2", f"ashc #{r.randrange(-5, 5)}, r3", "rts pc",
                             f"emt {r.randrange(256):o}", f"trap {r.randrange(256):o}", f"mark {r.randrange(9):o}",
                             f"jsr pc, {self.operand()}", f"xor r2, {self.operand()}", "halt", "nop"])
        if k < 0.76 and depth < 2:
            c = r.choice([f"eq {self.expr()}", f"ne k2-{r.randrange(4)}", "df K1", "ndf nope", "b <>",
                          "nb x", "idn <a>,<A>", "dif a,b", f"gt {self.expr()}", f"le {self.expr()}"])
            s = f".if {c}\n\t" + self.stmt(depth + 1)
            if r.random() < 0.5:
                s += f"\n\t{r.choice(['.iff', '.ift', '.iftf'])}\n\t" + self.stmt(depth + 1)
            return s + "\n\t.endc"
        if k < 0.84 and depth < 2:
            return r.choice([f".rept {r.randrange(4)}\n\t{self.stmt(depth + 1)}\n\t.endr",
                             f".irp x{depth}, <1, K1, 3>\n\t.word x{depth}\n\t{self.stmt(depth + 1)}\n\t.endr",
                             ".irpc c, <a1Z>\n\t.ascii /c/\n\t.endr\n\t.even"])
        if k < 0.9 and depth < 1:
            self.n += 1
            m = f"mac{self.n}"
            body = self.stmt(depth + 1)
            return (f".macro {m} pa, pb=7\n\t.word pb'1\n\t{body}\n"
                    f"\t.if b <pa>\n\t.mexit\n\t.endc\n\t.word pa\n\t.endm\n"
                    f"\t{m} {self.expr()}\n\t{m}\n\t{m} <1+2>, 5")
        if k < 0.95:
            return f".iif {r.choice(['eq 0', 'ne 1', 'df K1', 'idn <a>,<a>'])}, .word {self.expr()}"
        return f"{r.choice(['x.y', 'Z1', '$q'])} = {self.expr()}"

    def txt(self):
        return "".join(self.r.choice("abc XYZ 0;'<>,") for _ in range(self.r.randrange(6)))

    def program(self):
        r = self.r
        lines = [f"\t. = {r.choice(['1000', '2000', '40000'])}", "K1 = 12", "k2 = <K1*3>+'A"]
        for _ in range(r.randrange(10, 60)):
            pre = ""
            if self.used < len(self.labels) and r.random() < 0.3:
                pre = f"{self.labels[self.used]}:\n\t"
                self.used += 1
            s = pre + self.stmt()
            if r.random() < 0.2:
                s += "\t; " + self.txt()
            lines.append("\t" + s)
        while self.used < len(self.labels):
            lines.append(f"{self.labels[self.used]}:\thalt")
            self.used += 1
        lines.append(f"\t.end {self.labels[0]}")
        return "\n".join(lines) + "\n"


def fuzz(n, seed=1):
    rnd = random.Random(seed)
    ok, kinds = True, {}
    for k in range(n):
        text = (Clean(rnd) if k % 2 else Gen(rnd)).program()
        good, kind = compare(text, None, [], f"random program {k}")
        kinds[kind] = kinds.get(kind, 0) + 1
        if not good:
            ok = False
            print(text)
            break
    print(f"{'ok' if ok else 'FAIL'}  random: {n} programs {kinds}")
    return ok


def check(n=3000):
    as11.build()
    results = [sources(), cases(), fuzz(n)]
    ok = all(results)
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check(int(sys.argv[1]) if len(sys.argv) > 1 else 3000) else 1)
