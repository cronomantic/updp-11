"""The native assembler (sw/utils/asm, the one that runs on the machine) against
as11, on the PC: the same code, entry address and errors (test "asm_native").

  - every instruction with every operand mode, the directives, expressions,
    local labels and long jumps, in random programs;
  - what is at the limits of each thing (edges), right and wrong;
  - the same programs with characters changed at random: the errors are told on
    the same lines, with the same words (the native's messages are shorter);
  - the sources of the repository it can take.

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
        if re.search(r"^\s*(\w+:\s*)?\.(text|data|bss|psect|globl|weak|case|if|iif|macro|rept|irp|irpc)\b", code, re.M):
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
            m = re.match(rf"{re.escape(name)}:(\d+): (.*)$", line)
            if m:
                errs.append((int(m.group(1)), m.group(2)))
            elif re.match(r"\.\.\. and \d+ more", line):
                errs.append((0, line))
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
                out[lines[0]] = "ok", (int(head[2]), int(head[3]), int(head[3]) + int(head[4]), bytes.fromhex(lines[2]))
            else:
                out[lines[0]] = "err", [(int(x.split("|")[0]), x.split("|")[1]) for x in lines[2:] if x]
    return out


def compare(want, got):
    """What is different, or None"""
    if want[0] != got[0]:
        return f"as11 {want[0]} {str(want[1])[:300]}; native {got[0]} {str(got[1])[:300]}"
    if want[0] == "ok":
        if want[1] != got[1]:
            (e1, l1, h1, c1), (e2, l2, h2, c2) = want[1], got[1]
            k = next((i for i in range(min(len(c1), len(c2))) if c1[i] != c2[i]), None)
            return f"entry {e1:o} {e2:o}, {l1:o}-{h1:o} {l2:o}-{h2:o}, the code from {k if k is None else oct(l1 + k)}"
        return None
    for k, (line, msg) in enumerate(got[1]):
        if k >= len(want[1]):
            return f"one more error: {line}: {msg}"
        line1, msg1 = want[1][k]
        if line1 != line or not (msg in msg1 or any(b == msg and re.match(a, msg1) for a, b in SAME)):
            return f"error {k + 1}: as11 {line1}: {msg1}; native {line}: {msg}"
    if len(got[1]) < 20 and len(got[1]) != len(want[1]):
        return f"{len(want[1])} errors, the native {len(got[1])}"
    return None


def check(d, n=400, seed=1):
    import asm11
    import emu
    os.makedirs(d, exist_ok=True)
    asm11.tool("as11")
    exe = os.path.join(d, "asm_native" + (".exe" if os.name == "nt" else ""))
    u = os.path.join(ROOT, "sw", "utils")
    cmd = [emu.compiler(), "-O1", "-std=c11", "-Wall", "-Wextra", "-o", exe, os.path.join(HERE, "asm_native.c")]
    cmd += [os.path.join(u, "asm", f) for f in ("asm_sym.c", "asm_expr.c", "asm_ins.c", "asm_line.c")]
    cmd += [os.path.join(u, "edit", "text.c")] + sum([["-I", os.path.join(u, x)] for x in ("common", "edit", "asm")], [])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode or r.stderr.strip():
        print(f"FAIL: the native assembler does not build:\n{r.stderr}")
        return False
    r = random.Random(seed)
    tests = [(f"p{k}.s", Gen(r).program(r.choice([3, 10, 40, 150, 400]))) for k in range(n)]
    tests += [(f"q{k}.s", t) for k in range(2 * n) for t in [spoil(r, Gen(r).program(r.choice([3, 10, 30])))]
              if not re.search(r"(?i)\.(text|data|bss|psect|globl|weak|case|if|iff|endc|iif|macro|endm|mexit|rept|irp|irpc|endr|include)\b", t)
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
    bad, count = [], {"ok": 0, "err": 0, "odd": 0}
    for name, w in zip(names, want):
        count[w[0]] += 1
        e = compare(w, got[name]) if w[0] != "odd" else None
        if e:
            bad.append(f"{real[int(name[1:-2])][0] if name[0] == 'r' else name}: {e}")
    for b in bad[:20]:
        print("  " + b)
    if bad:
        print(f"FAIL: the native assembler, unlike as11 in {len(bad)} of {len(tests)} programs (in {d})")
    else:
        print(f"PASS: the native assembler as as11: {count['ok']} programs with the same code, {count['err']} with the same "
              f"errors ({len(real)} sources of the repository)")
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    s = int(a[a.index("--seed") + 1]) if "--seed" in a else 1
    sys.exit(0 if check(os.path.join(HERE, "build", "asm_native"), int(a[0]) if a and a[0].isdigit() else 400, s) else 1)
