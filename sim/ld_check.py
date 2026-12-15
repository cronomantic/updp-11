"""Test ld: the toolchain's objects (as11 -o), linker (ld11) and librarian (ar11).

  1. split programs: random programs in 2 to 4 modules (.text, .data, .bss,
     .globl, references between them as symbol +- constant in every addressing
     mode, .word, jmp/jsr), assembled as objects and linked by ld11, against the
     same program in one piece assembled absolute: the same bytes, symbols, size;
  2. long jumps (Jxx) between modules and calls, run on the ISA model;
  3. a library: only the members that define something needed go in;
  4. the errors of as11 (what an object cannot do) and of ld11 and ar11;
  5. the .px: header, segment and sum; ld11 --bin;
  6. banks (--bank): their segments, the stubs of the calls between banks and
     of the addresses taken, direct calls inside a bank, and their errors (they
     run in the emulator: tests exec and cc11px).

  python sim/ld_check.py [N]          (N split programs: 300)
"""
import os
import random
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "model"))
import asm11  # noqa: E402

D = os.path.join(HERE, "build", "ld")
REGS = ["r0", "r1", "r2", "r3", "r4", "r5"]


def run(cmd, cwd=None):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    return r.returncode, r.stdout, r.stderr


def write(path, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    return path


def u16(b, k):
    return b[k] | b[k + 1] << 8


def read_px(path):
    """(header fields, [segments], the file) of an executable."""
    b = open(path, "rb").read()
    if b[:4] != b"uPX1":
        raise ValueError(f"{path}: not uPX1")
    head = dict(version=u16(b, 4), flags=u16(b, 6), entry=u16(b, 8), stack=u16(b, 10),
                nseg=u16(b, 12), sum=u16(b, 14))
    segs = []
    for i in range(head["nseg"]):
        k = 16 + 12 * i
        segs.append(dict(addr=u16(b, k), fsize=u16(b, k + 2), msize=u16(b, k + 4),
                         bank=u16(b, k + 6), offset=u16(b, k + 8) | u16(b, k + 10) << 16))
    return head, segs, b


def symbols(path):
    out = {}
    for line in open(path, encoding="utf-8"):
        name, v = line.split()
        out[name] = int(v, 8)
    return out


def assemble_objects(mods, d):
    """Each module source to an object; returns the paths (or raises with the errors)."""
    objs = []
    for i, src in enumerate(mods):
        s = write(os.path.join(d, f"m{i}.s"), src)
        o = os.path.join(d, f"m{i}.o")
        rc, _, err = run([asm11.tool("as11"), "-o", o, "-l", os.path.join(d, f"m{i}.lst"), s])
        if rc:
            raise RuntimeError(f"as11 m{i}.s: {err}")
        objs.append(o)
    return objs


# ------------------------------------------------------------------ 1. split programs
class Split:
    """A random program in modules; each module has .text, .data and .bss pieces."""

    def __init__(self, rnd, nmod):
        self.r = rnd
        self.nmod = nmod
        self.loc = 0
        self.labels = []                        # (name, module, section)
        for m in range(nmod):
            for sect, n in (("text", rnd.randrange(1, 5)), ("data", rnd.randrange(1, 4)),
                            ("bss", rnd.randrange(0, 3))):
                for k in range(n):
                    self.labels.append((f"M{m}{sect[0]}{k}", m, sect))

    def addr(self):
        """An address: a label +- a constant (any module), or the difference of two of
        one section of the module being written (a number)."""
        r = self.r
        if r.random() < 0.15:
            same = {}
            for name, mm, sect in self.labels:
                if mm == self.cur:
                    same.setdefault(sect, []).append(name)
            pairs = [v for v in same.values() if len(v) > 1]
            if pairs:
                a, b = r.sample(r.choice(pairs), 2)
                return f"{a}-{b}"
        name = r.choice(self.labels)[0]
        k = r.randrange(5)
        return name if k == 0 else f"{name}+{2 * k:o}" if k < 3 else f"{name}-{2 * k:o}"

    def number(self):
        r = self.r
        return r.choice([f"{r.randrange(8)}", f"{r.randrange(0o200000):o}", f"{r.randrange(300)}.",
                         "'A", "-1"])

    def operand(self, dst=False):
        r = self.r
        g = r.choice(REGS)
        forms = [g, f"({g})", f"({g})+", f"-({g})", f"@({g})+", f"@-({g})", f"{self.addr()}({g})",
                 f"@{self.addr()}({g})", f"@#{self.addr()}", self.addr(), "@" + self.addr(),
                 f"{self.number()}({g})"]
        if not dst:
            forms += [f"#{self.addr()}", f"#{self.number()}"]
        return r.choice(forms)

    def text_stmt(self, m, local_text):
        r = self.r
        k = r.random()
        if k < 0.35:
            op = r.choice(["mov", "cmp", "bit", "bic", "bis", "add", "sub", "movb", "cmpb"])
            return f"{op} {self.operand()}, {self.operand(True)}"
        if k < 0.5:
            op = r.choice(["clr", "inc", "dec", "tst", "com", "neg", "asl", "ror", "clrb", "tstb"])
            return f"{op} {self.operand(True)}"
        if k < 0.6:
            return r.choice([f"jsr pc, {self.addr()}", f"jsr r5, @#{self.addr()}",
                             f"jmp {self.addr()}", f"jmp @{self.addr()}"])
        if k < 0.68:
            self.loc += 1
            return f"{self.loc}$: dec r0\n\tbne {self.loc}$\n\tsob r1, {self.loc}$"
        if k < 0.74 and local_text:
            return f"{r.choice(['jbr', 'jeq', 'jne', 'jcs'])} {r.choice(local_text)}"
        if k < 0.84:
            return r.choice([f".word {self.addr()}, {self.number()}", f".word {self.addr()}",
                             f".byte {self.number()}, 7\n\t.even", ".ascii /ab;c/<15>\n\t.even",
                             f".blkw {r.randrange(5)}"])
        return r.choice(["nop", "halt", "rts pc", f"mul {self.operand()}, r2", "emt 12"])

    def data_stmt(self):
        r = self.r
        return r.choice([f".word {self.addr()}", f".word {self.number()}, {self.addr()}",
                         f".byte {self.number()}\n\t.even", ".asciz /text/\n\t.even",
                         f".blkw {r.randrange(4)}"])

    def bss_stmt(self):
        r = self.r
        return r.choice([f".blkw {r.randrange(1, 6)}", f".blkb {r.randrange(1, 7)}\n\t.even"])

    def pieces(self, m, sect):
        """The lines of a module's section, with its labels somewhere in it."""
        r = self.r
        self.cur = m
        mine = [n for n, mm, s in self.labels if mm == m and s == sect]
        local_text = [n for n, mm, s in self.labels if mm == m and s == "text"]
        n = r.randrange(len(mine), len(mine) + 8)
        stmts = [(self.text_stmt(m, local_text) if sect == "text" else
                  self.data_stmt() if sect == "data" else self.bss_stmt()) for _ in range(n)]
        if sect == "bss" and not stmts:
            stmts = [".blkw 1"]
        at = sorted(r.sample(range(len(stmts) + 1), len(mine))) if mine else []
        out = []
        for i in range(len(stmts) + 1):
            while at and at[0] == i:
                out.append(f"{mine[len(mine) - len(at)]}:")
                at.pop(0)
            if i < len(stmts):
                out.append("\t" + stmts[i])
        return out

    def program(self):
        """(the module sources, the same program in one piece, the entry label)."""
        body = {(m, s): self.pieces(m, s) for m in range(self.nmod) for s in ("text", "data", "bss")}
        entry = [n for n, mm, s in self.labels if mm == 0 and s == "text"][0]
        names = sorted({n for n, _, _ in self.labels})
        mods = []
        for m in range(self.nmod):
            src = [f"\t.globl {', '.join(names)}"]
            for s in ("text", "data", "bss"):
                src += [f"\t.{s}"] + body[(m, s)]
            if m == 0:
                src.append(f"\t.end {entry}")
            mods.append("\n".join(src) + "\n")
        one = ["\t. = 1000"]
        for s in ("text", "data", "bss"):
            for m in range(self.nmod):
                one += ["\t.even"] + body[(m, s)]
            if s == "data":
                one.append("DATA.END:")
        one += ["ALL.END:", f"\t.end {entry}"]
        return mods, "\n".join(one) + "\n", entry


def split_programs(n, d):
    rnd = random.Random(5)
    bad = 0
    for k in range(n):
        g = Split(rnd, rnd.randrange(2, 5))
        mods, one, entry = g.program()
        dd = os.path.join(d, "split")
        shutil.rmtree(dd, ignore_errors=True)
        os.makedirs(dd)
        try:
            objs = assemble_objects(mods, dd)
        except RuntimeError as e:
            print(f"ERROR split {k}: {str(e)[:600]}")
            bad += 1
            break
        px, syms = os.path.join(dd, "p.px"), os.path.join(dd, "p.sym")
        rc, _, err = run([asm11.tool("ld11"), "-o", px, "--sym", syms] + objs)
        if rc:
            print(f"ERROR split {k}: ld11: {err}")
            bad += 1
            break
        a = asm11.Assembler()
        try:
            a.run(one)
        except asm11.AsmError as e:
            print(f"ERROR split {k}: the program in one piece: {str(e)[:400]}")
            bad += 1
            break
        head, segs, b = read_px(px)
        seg = segs[0]
        data = b[seg["offset"]:seg["offset"] + seg["fsize"]]
        whole = bytes(a.bytes.get(x, 0) for x in range(0o1000, a.sym["DATA.END"]))
        got = symbols(syms)
        errs = []
        if data != whole:
            i = next(i for i in range(max(len(data), len(whole)))
                     if i >= len(data) or i >= len(whole) or data[i] != whole[i])
            errs.append(f"byte {0o1000 + i:06o}: linked {data[i:i + 2].hex() if i < len(data) else '-'}, "
                        f"one piece {whole[i:i + 2].hex() if i < len(whole) else '-'}")
        if seg["addr"] != 0o1000 or seg["msize"] != a.sym["ALL.END"] - 0o1000:
            errs.append(f"segment {seg}, one piece ends at {a.sym['ALL.END']:06o}")
        if head["entry"] != a.sym[entry.upper()]:
            errs.append(f"entry {head['entry']:06o}, one piece {a.sym[entry.upper()]:06o}")
        for name, _, _ in g.labels:
            if got.get(name.upper()) != a.sym[name.upper()]:
                errs.append(f"{name}: linked {got.get(name.upper())}, one piece {a.sym[name.upper()]}")
        if errs:
            print(f"ERROR split {k}: {errs[0]}\n  (sources in {dd})")
            bad += 1
            break
    print(f"{'ok' if not bad else 'FAIL'}  split: {n} programs in 2-4 modules, the same as in one piece")
    return not bad


# ------------------------------------------------------------------ 2. run on the model
RUN_MODS = ["""
        .globl  start, twice, add3, far, table, total, done, back
        .text
start:  mov     #stack, sp
        mov     #7, r0
        jsr     pc, twice               ; m1: r0 = 14.
        mov     r0, r4
        mov     #table, r1
        jsr     pc, add3                ; m1: r0 = sum of the table = 6
        add     r0, r4                  ; 20.
        mov     r4, total               ; m2's data
        cmp     r4, #20.
        jeq     far                     ; m2: a long jump to another module
        halt
back:   mov     #123, r5
        jbr     done                    ; m2
        .bss
        .blkw   20
stack:
        .end    start
""", """
        .globl  twice, add3, table
        .text
twice:  asl     r0
        rts     pc
add3:   clr     r0
        mov     #3, r2
1$:     add     (r1)+, r0
        sob     r2, 1$
        rts     pc
        .data
table:  .word   1, 2, 3
""", """
        .globl  far, total, back, done
        .text
far:    mov     total, r3               ; its own data
        jmp     back                    ; m0
done:   halt
        .data
total:  .word   0
"""]


def on_model(d):
    import pdp11_isa
    dd = os.path.join(d, "run")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    objs = assemble_objects(RUN_MODS, dd)
    px = os.path.join(dd, "p.px")
    rc, _, err = run([asm11.tool("ld11"), "-o", px] + objs)
    if rc:
        print(f"ERROR run: ld11: {err}")
        return False
    head, segs, b = read_px(px)
    cpu = pdp11_isa.CPU()
    s = segs[0]
    cpu.mem[s["addr"]:s["addr"] + s["fsize"]] = b[s["offset"]:s["offset"] + s["fsize"]]
    cpu.r[7] = head["entry"]
    cpu.r[6] = head["stack"]
    for _ in range(10000):
        if cpu.halted:
            break
        cpu.step()
    want = {0: 6, 3: 20, 4: 20, 5: 0o123}
    got = {k: cpu.r[k] for k in want}
    if got != want or not cpu.halted:
        print(f"ERROR run: registers {got}, expected {want} (halted: {cpu.halted})")
        return False
    print("ok  run: calls, data and long jumps between three modules, on the ISA model")
    return True


# ------------------------------------------------------------------ 3. libraries
LIB_MODS = {
    "a": "\t.globl fa\n\t.text\nfa:\tmov #1, r0\n\trts pc\n",
    "b": "\t.globl fb, fc\n\t.text\nfb:\tjsr pc, fc\n\trts pc\n",
    "c": "\t.globl fc\nonly_here = 3\n\t.text\nfc:\tmov #only_here, r1\nback:\trts pc\n",
    "d": "\t.globl fd\n\t.text\nfd:\thalt\n",
}


def library(d):
    dd = os.path.join(d, "lib")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    objs = []
    for name, src in LIB_MODS.items():
        s = write(os.path.join(dd, name + ".s"), src)
        o = os.path.join(dd, name + ".o")
        rc, _, err = run([asm11.tool("as11"), "-o", o, s])
        if rc:
            print(f"ERROR lib: as11 {name}.s: {err}")
            return False
        objs.append(o)
    lib = os.path.join(dd, "lib.a")
    rc, _, err = run([asm11.tool("ar11"), "c", lib] + objs)
    rc2, listing, _ = run([asm11.tool("ar11"), "t", lib])
    main = assemble_objects(["\t.globl fa, fb\n\t.text\nstart:\tjsr pc, fa\n\tjsr pc, fb\n\thalt\n"
                             "\t.end start\n"], dd)
    mp = os.path.join(dd, "p.map")
    rc3, _, err3 = run([asm11.tool("ld11"), "-o", os.path.join(dd, "p.px"), "-M", mp] + main + [lib])
    errs = []
    if rc or rc2 or rc3:
        errs.append(f"{err} {err3}")
    else:
        m = open(mp, encoding="utf-8").read()
        for name in ("a.o", "b.o", "c.o"):
            if f"lib.a({name})" not in m:
                errs.append(f"{name} not linked")
        if "d.o" in m or "FD" in m:
            errs.append("d.o linked (nothing needs it)")
        if "fc" not in listing.lower() or "d.o" not in listing:
            errs.append(f"ar11 t: {listing!r}")
        os.makedirs(os.path.join(dd, "x"), exist_ok=True)
        run([asm11.tool("ar11"), "x", lib, "c.o"], cwd=os.path.join(dd, "x"))
        if open(os.path.join(dd, "x", "c.o"), "rb").read() != open(objs[2], "rb").read():
            errs.append("ar11 x: c.o is not the same")
        # ar11 s: smaller, and the same program with it
        rc, _, err = run([asm11.tool("ar11"), "s", os.path.join(dd, "s.a"), lib])
        rc2, _, err2 = run([asm11.tool("ld11"), "-o", os.path.join(dd, "s.px")] + main + [os.path.join(dd, "s.a")])
        if rc or rc2:
            errs.append(f"ar11 s: {err} {err2}")
        elif open(os.path.join(dd, "s.px"), "rb").read() != open(os.path.join(dd, "p.px"), "rb").read():
            errs.append("ar11 s: another program with it")
        else:
            a, b = (open(os.path.join(dd, f), "rb").read() for f in ("lib.a", "s.a"))
            if any(n not in a or n in b for n in (b"ONLY_HERE", b"BACK")) or b"FC" not in b or len(b) >= len(a):
                errs.append("ar11 s: the local symbols are still there, or a global is not")
    for e in errs:
        print(f"ERROR lib: {e}")
    if not errs:
        print("ok  lib: a library, its index, extract, strip; only the members needed (a, b and c for b)")
    return not errs


# ------------------------------------------------------------------ 4. errors
AS_ERRORS = [
    ("\t.globl x\n\t.text\n\tbr x\n", "a branch to another section"),
    ("\t.text\n\tbr y\n\t.data\ny:\t.word 0\n", "a branch to another section"),
    ("\t.globl x\n\t.text\n\tsob r0, x\n", "use DEC and JNE"),
    ("\t.globl x\n\t.text\n\t.byte x\n", "an address where a number goes"),
    ("\t.globl x\n\t.text\n\tmov #x*2, r0\n", "not relocatable"),
    ("\t.globl x\n\t.text\nh:\t.word x-h\n", "not relocatable"),
    ("\t.globl x\n\t.text\n\t.word -x\n", "not relocatable"),
    ("\t.globl x\n\t.text\n\t.blkw x\n", "an address where a number goes"),
    ("\t.bss\n\t.word 1\n", "a bss section holds only"),
    ("\t.text\n\t. = 100\n", "in a section, . takes an address of the same section"),
    ("\t.globl x\n\t.text\n\t.end x\n", "the entry must be in this source"),
    ("\t.text\n\tmov #nothere, r0\n", "undefined symbol: nothere"),
    ("\t.psect a, code\n\t.psect a, data\n", "section a: it was code"),
]

LD_ERRORS = [
    (["\t.globl f\n\t.text\n\tjsr pc, f\n"], "undefined: F"),
    (["\t.globl f\n\t.text\nf:\thalt\n", "\t.globl f\n\t.text\nf:\tnop\n"], "F: defined in"),
    (["\t.text\ns:\thalt\n\t.end s\n", "\t.text\nt:\thalt\n\t.end t\n"], "another .end"),
    (["\t.bss\n\t.blkw 30000.\n"], "page 7 is the I/O page"),
]


def errors(d):
    dd = os.path.join(d, "err")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    bad = []
    for k, (src, want) in enumerate(AS_ERRORS):
        s = write(os.path.join(dd, f"a{k}.s"), src)
        rc, _, err = run([asm11.tool("as11"), "-o", os.path.join(dd, f"a{k}.o"), s])
        if rc == 0 or want not in err:
            bad.append(f"as11 {src!r}: {err.strip()!r}, expected {want!r}")
    for k, (srcs, want) in enumerate(LD_ERRORS):
        objs = []
        for i, src in enumerate(srcs):
            s = write(os.path.join(dd, f"l{k}_{i}.s"), src)
            o = os.path.join(dd, f"l{k}_{i}.o")
            run([asm11.tool("as11"), "-o", o, s])
            objs.append(o)
        rc, _, err = run([asm11.tool("ld11"), "-o", os.path.join(dd, f"l{k}.px")] + objs)
        if rc == 0 or want not in err:
            bad.append(f"ld11 {srcs!r}: {err.strip()!r}, expected {want!r}")
    two = [write(os.path.join(dd, f"r{i}.s"), "\t.globl g\n\t.text\ng:\thalt\n") for i in range(2)]
    objs = []
    for i, s in enumerate(two):
        o = os.path.join(dd, f"r{i}.o")
        run([asm11.tool("as11"), "-o", o, s])
        objs.append(o)
    rc, _, err = run([asm11.tool("ar11"), "c", os.path.join(dd, "r.a")] + objs)
    if rc == 0 or "defined in" not in err:
        bad.append(f"ar11: a global in two members: {err!r}")
    for b in bad:
        print(f"ERROR errors: {b}")
    if not bad:
        print(f"ok  errors: {len(AS_ERRORS)} of as11, {len(LD_ERRORS)} of ld11, 1 of ar11")
    return not bad


# ------------------------------------------------------------------ 5. the .px and --bin
def formats(d):
    dd = os.path.join(d, "fmt")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    objs = assemble_objects(["\t.globl s\n\t.text\ns:\tmov #d, r0\n\thalt\n\t.data\nd:\t.word 1, 2, 3\n"
                             "\t.bss\n\t.blkw 10\n\t.end s\n"], dd)
    px, bin_ = os.path.join(dd, "p.px"), os.path.join(dd, "p.bin")
    errs = []
    rc, _, err = run([asm11.tool("ld11"), "-o", px, "--stack", "140000"] + objs)
    rc2, _, err2 = run([asm11.tool("ld11"), "--bin", "-o", bin_, "--base", "174000", "--size", "1000"]
                       + objs)
    if rc or rc2:
        errs.append(f"{err} {err2}")
    else:
        head, segs, b = read_px(px)
        s = segs[0]
        data = b[s["offset"]:s["offset"] + s["fsize"]]
        total = sum(u16(data + b"\0", i) for i in range(0, len(data), 2)) & 0xFFFF
        if (head["version"], head["nseg"], head["entry"], head["stack"]) != (1, 1, 0o1000, 0o140000):
            errs.append(f"header {head}")
        if (s["addr"], s["fsize"], s["msize"], s["bank"], s["offset"]) != (0o1000, 0o14, 0o34, 0, 28):
            errs.append(f"segment {s}")
        if total != head["sum"]:
            errs.append(f"sum {head['sum']:06o}, the data give {total:06o}")
        if data[:4] != bytes([0o12700 & 0xFF, 0o12700 >> 8, 0o1006 & 0xFF, 0o1006 >> 8]):
            errs.append(f"mov #d, r0: {data[:4].hex()}")
        img = open(bin_, "rb").read()
        if len(img) != 0o1000 or img[2:4] != bytes([0o174006 & 0xFF, 0o174006 >> 8]):
            errs.append(f"--bin at 174000: {len(img)} bytes, {img[:8].hex()}")
    for e in errs:
        print(f"ERROR formats: {e}")
    if not errs:
        print("ok  formats: the .px (header, segment, BSS, sum) and --bin at 174000")
    return not errs


# ------------------------------------------------------------------ 6. names: .case, .weak, --defsym
def link(dd, tag, mods, libs=(), opts=()):
    """mods (sources) assembled in dd/tag and linked with the libraries: (rc, err,
    the symbols of --sym, the map, the program's words from the base)."""
    d = os.path.join(dd, tag)
    os.makedirs(d, exist_ok=True)
    objs = assemble_objects(mods, d)
    px, sym, mp = (os.path.join(d, "p" + x) for x in (".px", ".sym", ".map"))
    rc, _, err = run([asm11.tool("ld11"), "-o", px, "--sym", sym, "-M", mp] + list(opts) + objs
                     + list(libs))
    if rc:
        return rc, err, {}, "", []
    head, segs, b = read_px(px)
    s = segs[0]
    data = b[s["offset"]:s["offset"] + s["fsize"]]
    return rc, err, symbols(sym), open(mp, encoding="utf-8").read(), \
        [u16(data + b"\0", i) for i in range(0, len(data), 2)]


def make_lib(dd, name, mods):
    objs = []
    for m, src in mods.items():
        o = os.path.join(dd, m + ".o")
        rc, _, err = run([asm11.tool("as11"), "-o", o, write(os.path.join(dd, m + ".s"), src)])
        if rc:
            raise RuntimeError(f"as11 {m}.s: {err}")
        objs.append(o)
    lib = os.path.join(dd, name)
    if os.path.exists(lib):
        os.remove(lib)
    rc, _, err = run([asm11.tool("ar11"), "c", lib] + objs)
    if rc:
        raise RuntimeError(f"ar11 {name}: {err}")
    return lib


def names(d):
    dd = os.path.join(d, "names")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    errs = []

    def expect(what, cond, info=""):
        if not cond:
            errs.append(f"{what} {info}".rstrip())

    # .case: Foo and foo are two; a source without it sees FOO only
    rc, err, sym, _, w = link(dd, "case", [
        "\t.case\n\t.globl Foo, foo, FOO\n\t.text\nst:\tmov #Foo, r0\n\tmov #foo, r1\n"
        "\tmov #FOO, r2\n\thalt\n\t.end st\n",
        "\t.case\n\t.globl Foo, foo\n\t.text\nFoo:\t.word 1\nfoo:\t.word 2\n",
        "\t.globl foo\n\t.text\nfoo:\t.word 3\n"])        # (FOO: no .case)
    expect(".case:", rc == 0 and {"Foo", "foo", "FOO"} <= set(sym) and
           w[1] == sym["Foo"] and w[3] == sym["foo"] and w[5] == sym["FOO"] and
           len({sym["Foo"], sym["foo"], sym["FOO"]}) == 3, f"{err} {sym}")
    s = write(os.path.join(dd, "twice.s"), "\t.text\nab:\thalt\nAB:\thalt\n")
    rc, _, err = run([asm11.tool("as11"), "-o", os.path.join(dd, "twice.o"), s])
    expect("without .case, ab and AB are one:", rc and "defined twice" in err, err)

    # .weak definitions: a strong one wins, whatever the order; two weak ones: the first
    weak = "\t.weak f\n\t.text\nf:\t.word 1\n"
    strong = "\t.globl f\n\t.text\nf:\t.word 2\n"
    main = "\t.globl f\n\t.text\nst:\tmov #f, r0\n\thalt\n\t.end st\n"
    for tag, mods in (("ws", [main, weak, strong]), ("sw", [main, strong, weak])):
        rc, err, sym, _, w = link(dd, tag, mods)
        expect(f".weak ({tag}): the strong f", rc == 0 and w[w[1] - 0o1000 >> 1] == 2, err)
    rc, err, sym, _, w = link(dd, "ww", [main, weak, weak.replace("1", "4")])
    expect(".weak: two weak f, the first", rc == 0 and w[w[1] - 0o1000 >> 1] == 1, err)

    # a weak reference: 0 when undefined, and it pulls nothing from a library
    lib = make_lib(dd, "g.a", {"g": "\t.globl g\n\t.text\ng:\t.word 5\n",
                               "pf_i": "\t.globl __i_pf\n\t.text\n__i_pf:\t.word 6\n",
                               "pf_d": "\t.globl __d_pf\n\t.text\n__d_pf:\t.word 7\n"})
    rc, err, sym, mp, w = link(dd, "wref", ["\t.weak g\n\t.text\nst:\tmov #g, r0\n\thalt\n"
                                            "\t.end st\n"], [lib])
    expect(".weak g: 0, g.o not linked", rc == 0 and w[1] == 0 and "g.a(g.o)" not in mp, err)
    rc, err, sym, mp, w = link(dd, "wref2", ["\t.weak g\n\t.globl h\n\t.text\nst:\tmov #g, r0\n"
                                             "\tjsr pc, h\n\thalt\n\t.end st\n",
                                             "\t.globl g, h\n\t.text\nh:\tmov #g, r1\n\trts pc\n"],
                                [lib])
    expect(".weak g, and g wanted elsewhere: pulled", rc == 0 and "g" in [k.lower() for k in sym]
           and w[1] != 0, err)

    # ar11: a weak and a strong definition of one name may share a library
    rc, _, err = run([asm11.tool("ar11"), "c", os.path.join(dd, "ws.a"),
                      os.path.join(dd, "ws", "m1.o"), os.path.join(dd, "ws", "m2.o")])
    expect("ar11: f weak and strong", rc == 0, err)

    # --defsym: an alias (its target pulled only if wanted), a number
    pf = "\t.globl pf\n\t.text\nst:\tmov #pf, r0\n\thalt\n\t.end st\n"
    rc, err, sym, mp, w = link(dd, "alias", [pf], [lib], ["--defsym", "PF=__I_PF"])
    expect("--defsym PF=__I_PF", rc == 0 and w[1] == sym.get("__I_PF") and "pf_i.o" in mp
           and "pf_d.o" not in mp, f"{err} {sym}")
    rc, err, sym, mp, w = link(dd, "unused", ["\t.text\nst:\thalt\n\t.end st\n"], [lib],
                               ["--defsym", "PF=__I_PF"])
    expect("--defsym unused: nothing pulled", rc == 0 and "pf_i.o" not in mp, err)
    rc, err, sym, mp, w = link(dd, "num", [pf], [], ["--defsym", "PF=1234"])
    expect("--defsym PF=1234", rc == 0 and w[1] == 0o1234, err)
    rc, err, *_ = link(dd, "undef", [pf], [], ["--defsym", "PF=NONE"])
    expect("--defsym to nothing: an error", rc and "undefined: NONE" in err, err)
    rc, err, *_ = link(dd, "twice", [pf, "\t.globl pf\n\t.text\npf:\thalt\n"], [], ["--defsym", "PF=1"])
    expect("--defsym and a definition: an error", rc and "defined by --defsym" in err, err)

    for e in errs:
        print(f"ERROR names: {e}")
    if not errs:
        print("ok  names: .case, .weak (definitions, references, libraries), --defsym")
    return not errs


# ------------------------------------------------------------------ 7. banks
def banks(d):
    dd = os.path.join(d, "banks")
    shutil.rmtree(dd, ignore_errors=True)
    os.makedirs(dd)
    srcs = {"main": "\t.globl f1, f2\n\t.text\ns:\tjsr pc, f1\n\tmov #f2, r0\n\thalt\n"
                    "\t.data\nt:\t.word f1\n\t.end s\n",
            "b1": "\t.globl f1, f2\n\t.text\nf1:\tjsr pc, f2\n\tjsr pc, g1\n\trts pc\n"
                  "g1:\trts pc\n",
            "b2": "\t.globl f2\n\t.text\n\tnop\nf2:\tjsr pc, h2\n\trts pc\n"
                  "\t.globl h2\nh2:\trts pc\n"}
    objs = {}
    for m, src in srcs.items():
        o = os.path.join(dd, m + ".o")
        rc, _, err = run([asm11.tool("as11"), "-o", o, write(os.path.join(dd, m + ".s"), src)])
        if rc:
            print(f"ERROR banks: as11 {m}: {err}")
            return False
        objs[m] = o
    px, mp = os.path.join(dd, "p.px"), os.path.join(dd, "p.map")
    errs = []
    rc, _, err = run([asm11.tool("ld11"), "-o", px, "-M", mp, objs["main"], "--bank", "1", objs["b1"],
                      "--bank", "2", objs["b2"]])
    if rc:
        errs.append(err)
    else:
        head, segs, b = read_px(px)
        if (head["nseg"], head["stack"]) != (3, 0o120000):
            errs.append(f"header {head}")
        if [(x["addr"], x["fsize"], x["bank"]) for x in segs[1:]] != [(0o140000, 12, 1),
                                                                     (0o140000, 10, 2)]:
            errs.append(f"the banks' segments {segs[1:]}")
        total = 0
        for x in segs:
            data = b[x["offset"]:x["offset"] + x["fsize"]]
            total += sum(u16(data + b"\0", i) for i in range(0, len(data), 2))
        if total & 0xFFFF != head["sum"]:
            errs.append(f"sum {head['sum']:06o}, the data give {total & 0xFFFF:06o}")
        res = b[segs[0]["offset"]:segs[0]["offset"] + segs[0]["fsize"]]
        w = lambda a: u16(res, a - 0o1000)
        b1 = b[segs[1]["offset"]:]
        b2 = b[segs[2]["offset"]:]
        stubs = dict((m.group(2), int(m.group(1), 8)) for m in
                     re.finditer(r"^  ([0-7]{6}) \([0-9A-F]{4}\)  (\w+), bank \d$", open(mp).read(), re.M))
        if sorted(stubs) != ["F1", "F2"]:
            errs.append(f"stubs {stubs} (F1 and F2, not G1 nor H2)")
        else:
            call = w(stubs["F1"] + 2)
            if [w(stubs["F1"] + i) for i in (0, 4, 6)] != [0o4037, 0o140000, 2] or \
                    [w(stubs["F2"] + i) for i in (0, 4, 6)] != [0o4037, 0o140002, 4] or \
                    w(stubs["F2"] + 2) != call:
                errs.append("the stubs: jsr r0,@#__bkcall; .word function, 2 x bank")
            if w(0o1002) + 0o1004 & 0xFFFF != stubs["F1"]:
                errs.append("main's jsr pc, f1 does not go to its stub")
            if w(0o1006) != stubs["F2"]:
                errs.append("mov #f2, r0: not its stub's address")
            if u16(b1, 2) + 0o140004 & 0xFFFF != stubs["F2"]:
                errs.append("bank 1's call of f2 (bank 2) does not go to its stub")
            if u16(b1, 6) + 0o140010 & 0xFFFF != 0o140012:
                errs.append("bank 1's call of g1 (bank 1) is not direct")
            if u16(b2, 4) + 0o140006 & 0xFFFF != 0o140010:
                errs.append("bank 2's call of h2 (bank 2) is not direct")
            if res.find(bytes([stubs["F1"] & 0xFF, stubs["F1"] >> 8])) < 0:
                errs.append(".word f1: not its stub")
    # the errors
    lib = make_lib(dd, "l.a", {"lm": "\t.globl q\n\t.text\nq:\thalt\n"})
    big = os.path.join(dd, "big.o")
    run([asm11.tool("as11"), "-o", big, write(os.path.join(dd, "big.s"), "\t.text\n\t.blkw 4097.\n")])
    res = os.path.join(dd, "res.o")
    run([asm11.tool("as11"), "-o", res, write(os.path.join(dd, "res.s"), "\t.bss\n\t.blkw 20480.\n")])
    plus = os.path.join(dd, "plus.o")
    run([asm11.tool("as11"), "-o", plus, write(os.path.join(dd, "plus.s"),
                                               "\t.globl f2\n\t.text\n\tjsr pc, f2+2\n")])
    ent = os.path.join(dd, "ent.o")
    run([asm11.tool("as11"), "-o", ent, write(os.path.join(dd, "ent.s"), "\t.text\ns:\thalt\n\t.end s\n")])
    cases = [
        (["--bank", "1", objs["b1"], lib], "a library is resident"),
        ([ent, "--bank", "2", objs["b2"]], "bank 1 has no code"),
        ([objs["b2"], "--bank", "1", big], "8192 at most"),
        ([res, "--bank", "1", objs["b2"]], "the resident part goes past 117777"),
        ([plus, "--bank", "1", objs["b2"]], "a jump or reference to bank 1"),
        ([objs["b2"], "--bank", "1", ent], "the entry is in bank 1"),
        (["--bin", objs["b2"], "--bank", "1", objs["b1"]], "no banks in an image"),
        (["--stack", "140000", objs["main"], "--bank", "1", objs["b1"], "--bank", "2", objs["b2"]],
         "with banks it is at most 120000"),
    ]
    # without banks too, libsys and crt0 end below page 5 (libsys's window)
    big40 = os.path.join(dd, "big40.o")             # (40 KB of code: to 121000)
    run([asm11.tool("as11"), "-o", big40, write(os.path.join(dd, "big40.s"), "\t.text\n\t.blkw 20480.\n")])
    refq = os.path.join(dd, "refq.o")
    run([asm11.tool("as11"), "-o", refq, write(os.path.join(dd, "refq.s"),
                                               "\t.globl q\n\t.text\ns:\tjsr pc, q\n\thalt\n\t.end s\n")])
    libsys = make_lib(dd, "libsys.a", {"sysm": "\t.globl q\n\t.text\nq:\trts pc\n"})
    os.makedirs(os.path.join(dd, "c0"), exist_ok=True)
    crt0 = os.path.join(dd, "c0", "crt0.o")
    run([asm11.tool("as11"), "-o", crt0, write(os.path.join(dd, "c0", "crt0.s"), "\t.text\n\tnop\n")])
    page5 = "page 5 is libsys's window"
    cases += [([refq, big40, libsys], page5), ([big40, crt0], page5)]
    for args, want in cases:
        rc, _, err = run([asm11.tool("ld11"), "-o", os.path.join(dd, "e.px")] + args)
        if rc == 0 or want not in err:
            errs.append(f"ld11 {' '.join(os.path.basename(a) for a in args)}: {err.strip()!r}, "
                        f"expected {want!r}")
    for args in ([crt0, big40], [refq, libsys], [refq, big40, lib]):  # (below it; another library)
        rc, _, err = run([asm11.tool("ld11"), "-o", os.path.join(dd, "e.px")] + args)
        if rc:
            errs.append(f"ld11 {' '.join(os.path.basename(a) for a in args)}: {err.strip()!r}")
    for e in errs:
        print(f"ERROR banks: {e}")
    if not errs:
        print(f"ok  banks: segments, sum, stubs (calls between banks, addresses), direct calls "
              f"inside a bank, {len(cases)} errors (libsys and crt0 below page 5 without banks too)")
    return not errs


def check(n=300):
    os.makedirs(D, exist_ok=True)
    for t in ("as11", "ld11", "ar11"):
        asm11.tool(t)
    ok = all([split_programs(n, D), on_model(D), library(D), errors(D), formats(D), names(D),
              banks(D)])
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check(int(sys.argv[1]) if len(sys.argv) > 1 else 300) else 1)
