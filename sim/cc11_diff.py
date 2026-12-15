"""cc11 against GCC on random C programs (test "cc11_diff"; docs/cc11.md section 8).

    python sim/cc11_diff.py [N] [--seed S] [--keep]

Writes N random C programs (a csmith of our own, smaller: integer types from
char to long long, globals, arrays, a structure through a pointer, functions
with parameters and locals, if, for, while (n--), do ... while (--n),
switch, walks with *p++), each without undefined behaviour: arithmetic in the
unsigned type and back, shift counts masked, signed division through helpers
that avoid / 0 and MIN / -1, array indices masked to their length (a power of
2), side effects only in statements, and in expressions calls only to
functions that change no global. A program prints, after each call in main,
a checksum of everything (32 bits, in hex) on the DL11, with no library, so
both compilers compile exactly the same text.

Each is compiled by GCC pdp11 at -O0 and -Os (they must agree, else the
program is set aside: a bug of the generator or of GCC) and by cc11 with and
without its optimizer, and run on the ISA model: cc11's output must be GCC's.
A program that differs is kept in sim/build/cc11_diff/ (with --keep, all).
"""
import os
import random
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

# name, bits, signed
TYPES = [("signed char", 8, True), ("unsigned char", 8, False), ("short", 16, True),
         ("unsigned short", 16, False), ("int", 16, True), ("unsigned", 16, False),
         ("long", 32, True), ("unsigned long", 32, False), ("long long", 64, True),
         ("unsigned long long", 64, False)]
WEIGHTS = [3, 3, 2, 2, 6, 6, 3, 3, 1, 1]
SUFFIX = {8: "", 16: "", 32: "L", 64: "LL"}


def ctype(bits):
    """The unsigned type the arithmetic of a type of these bits is done in."""
    return {8: "unsigned", 16: "unsigned", 32: "unsigned long", 64: "unsigned long long"}[bits]


def cbits(bits):
    return max(bits, 16)


def tinfo(name):
    for t in TYPES:
        if t[0] == name:
            return t
    raise KeyError(name)


def const(rnd, ty):
    _, bits, signed = tinfo(ty)
    edge = [0, 1, 2, -1, (1 << (bits - 1)) - 1, -(1 << (bits - 1)), 3, 7, 100]
    v = rnd.choice(edge) if rnd.random() < 0.4 else rnd.randrange(-(1 << (bits - 1)), 1 << (bits - 1))
    if not signed:
        v &= (1 << bits) - 1
    else:
        v = ((v + (1 << (bits - 1))) & ((1 << bits) - 1)) - (1 << (bits - 1))
    # (a literal of the type: the minimum through an expression; a cast)
    if signed and v == -(1 << (bits - 1)):
        lit = f"(-{(1 << (bits - 1)) - 1}{SUFFIX[bits]} - 1)"
    elif signed:
        lit = f"{v}{SUFFIX[bits]}"
    else:
        lit = f"{v}U{SUFFIX[bits]}"
    return f"(({ty}){lit})"


class Var:
    def __init__(self, name, ty, kind="scalar", length=0, fields=None):
        self.name, self.ty, self.kind, self.length, self.fields = name, ty, kind, length, fields


class Gen:
    def __init__(self, seed):
        self.rnd = random.Random(seed)
        self.seed = seed
        self.globals = []
        self.funcs = []                 # (name, ret, params, pure)
        self.lines = []

    def ty(self):
        return self.rnd.choices([t[0] for t in TYPES], WEIGHTS)[0]

    # ---- expressions (pure: no side effects)
    def leaf(self, ty, scope):
        r = self.rnd.random()
        vars_ = [v for v in scope if v.kind == "scalar"]
        arrs = [v for v in self.globals if v.kind == "array"]
        if r < 0.3 or not vars_:
            return const(self.rnd, ty)
        if r < 0.75:
            v = self.rnd.choice(vars_)
            return f"(({ty}){v.name})"
        if r < 0.9 and arrs:
            a = self.rnd.choice(arrs)
            return f"(({ty}){a.name}[({self.expr('unsigned', scope, 1)}) & {a.length - 1}U])"
        if r < 0.95:
            f = self.rnd.choice(STRUCT_FIELDS)
            return f"(({ty})sp->{f[0]})"
        return f"(({ty})*gp)"

    def expr(self, ty, scope, depth):
        """An expression of type ty without side effects (calls only to pure functions)."""
        rnd = self.rnd
        if depth <= 0 or rnd.random() < 0.25:
            return self.leaf(ty, scope)
        _, bits, signed = tinfo(ty)
        ct = ctype(bits)
        k = rnd.random()
        a = lambda: self.expr(ty, scope, depth - 1)
        if k < 0.35:                    # + - * & | ^ in the unsigned type
            op = rnd.choice(["+", "-", "*", "&", "|", "^", "+", "-"])
            return f"(({ty})(({ct}){a()} {op} ({ct}){a()}))"
        if k < 0.45:                    # shifts
            m = cbits(bits) - 1
            if rnd.random() < 0.5 or not signed:
                op = rnd.choice(["<<", ">>"])
                return f"(({ty})(({ct}){a()} {op} ({self.expr('unsigned', scope, depth - 1)} & {m}U)))"
            return f"(({ty})({a()} >> ({self.expr('unsigned', scope, depth - 1)} & {m}U)))"
        if k < 0.55:                    # / and %
            if signed and rnd.random() < 0.6:
                op = rnd.choice(["sdiv", "smod"])
                return f"(({ty}){op}_{bits}({a()}, {a()}))"
            op = rnd.choice(["udiv", "umod"])
            return f"(({ty}){op}_{cbits(bits)}(({ct}){a()}, ({ct}){a()}))"
        if k < 0.67:                    # comparisons, logical
            t2 = self.ty()
            op = rnd.choice(["<", "<=", ">", ">=", "==", "!=", "&&", "||"])
            return f"(({ty})({self.expr(t2, scope, depth - 1)} {op} {self.expr(t2, scope, depth - 1)}))"
        if k < 0.75:                    # unary
            op = rnd.choice(["-", "~", "!"])
            if op == "-":
                return f"(({ty})(0U{SUFFIX[cbits(bits)]} - ({ct}){a()}))"
            return f"(({ty}){op}{a()})"
        if k < 0.83:                    # ?:
            return f"({self.expr(self.ty(), scope, depth - 1)} ? {a()} : {a()})"
        if k < 0.9:                     # a cast from another type
            return f"(({ty}){self.expr(self.ty(), scope, depth - 1)})"
        pure = [f for f in self.funcs if f[3]]
        if pure:                        # a call to a pure function
            name, ret, params, _ = rnd.choice(pure)
            args = ", ".join(self.expr(p, scope, depth - 1) for p in params)
            return f"(({ty}){name}({args}))"
        return self.leaf(ty, scope)

    # ---- statements
    def lvalue(self, scope, writable_globals):
        rnd = self.rnd
        vs = [v for v in scope if v.kind == "scalar" and not v.name.startswith("i")]
        if writable_globals:
            vs += [v for v in self.globals if v.kind == "scalar"]
        r = rnd.random()
        if writable_globals and r < 0.15:
            a = rnd.choice([v for v in self.globals if v.kind == "array"])
            return f"{a.name}[({self.expr('unsigned', scope, 1)}) & {a.length - 1}U]", a.ty
        if writable_globals and r < 0.25:
            f = rnd.choice(STRUCT_FIELDS)
            return f"sp->{f[0]}", f[1]
        if writable_globals and r < 0.3:
            return "*gp", "int"
        v = rnd.choice(vs)
        return v.name, v.ty

    def stmt(self, scope, depth, out, ind, impure, loops=0):
        rnd = self.rnd
        k = rnd.random()
        if loops >= 2 and 0.5 <= k < 0.68:
            k = 0.4                     # (two loops deep at most: the time on the model)
        p = "    " * ind
        if depth <= 0 or k < 0.35:      # an assignment, plain or changing in place
            lv, ty = self.lvalue(scope, impure)
            _, bits, signed = tinfo(ty)
            e = self.expr(ty, scope, 3)
            r = rnd.random()
            if r < 0.5:
                out.append(f"{p}{lv} = {e};")
            elif not signed and r < 0.8:
                op = rnd.choice(["+=", "-=", "|=", "&=", "^=", "*="])
                out.append(f"{p}{lv} {op} {e};")
            elif not signed:
                out.append(f"{p}{lv}{rnd.choice(['++', '--'])};")
            else:
                op = rnd.choice(["+", "-", "|", "&", "^"])
                out.append(f"{p}{lv} = ({ty})(({ctype(bits)}){lv} {op} ({ctype(bits)}){e});")
            return
        if k < 0.5:                     # if / else
            out.append(f"{p}if ({self.expr(self.ty(), scope, 3)}) {{")
            for _ in range(rnd.randint(1, 3)):
                self.stmt(scope, depth - 1, out, ind + 1, impure, loops)
            if rnd.random() < 0.5:
                out.append(f"{p}}} else {{")
                for _ in range(rnd.randint(1, 2)):
                    self.stmt(scope, depth - 1, out, ind + 1, impure, loops)
            out.append(f"{p}}}")
            return
        if k < 0.6:                     # for
            i = f"i{depth}{ind}"
            out.append(f"{p}for (int {i} = 0; {i} < {rnd.randint(1, 4)}; {i}++) {{")
            sc = scope + [Var(i, "int")]
            for _ in range(rnd.randint(1, 3)):
                self.stmt(sc, depth - 1, out, ind + 1, impure, loops + 1)
            out.append(f"{p}}}")
            return
        if k < 0.68:                    # while (n--) and do ... while (--n)
            n = f"n{depth}{ind}"
            out.append(f"{p}{{")
            out.append(f"{p}    unsigned {n} = {rnd.randint(1, 3)};")
            if rnd.random() < 0.5:
                out.append(f"{p}    while ({n}--) {{")
                end = f"{p}    }}"
            else:
                out.append(f"{p}    do {{")
                end = f"{p}    }} while (--{n});"
            for _ in range(rnd.randint(1, 2)):
                self.stmt(scope, depth - 1, out, ind + 2, impure, loops + 1)
            out.append(end)
            out.append(f"{p}}}")
            return
        if k < 0.78:                    # switch: dense (a table) or sparse
            lv, ty = self.lvalue(scope, impure)
            dense = rnd.random() < 0.6
            vals = list(range(rnd.randint(0, 3), 20)) if dense else [0, 3, 17, 100, 1000, -5]
            vals = sorted(rnd.sample(vals, min(len(vals), rnd.randint(3, 8))))
            out.append(f"{p}switch ((int)({self.expr('int', scope, 2)} & 31)) {{")
            for v in vals:
                out.append(f"{p}case {v}:")
                out.append(f"{p}    {lv} = {self.expr(ty, scope, 2)};")
                if rnd.random() < 0.8:
                    out.append(f"{p}    break;")
            out.append(f"{p}default:")
            out.append(f"{p}    {lv} = {self.expr(ty, scope, 1)};")
            out.append(f"{p}}}")
            return
        if k < 0.85 and impure:         # a walk over an array with *q++
            a = rnd.choice([v for v in self.globals if v.kind == "array"])
            acc, aty = self.lvalue(scope, False)
            ct = ctype(tinfo(aty)[1])
            out.append(f"{p}{{")
            out.append(f"{p}    {a.ty} *q = {a.name};")
            out.append(f"{p}    unsigned c = {a.length};")
            out.append(f"{p}    while (c--)")
            out.append(f"{p}        {acc} = ({aty})(({ct}){acc} + ({ct})*q++);")
            out.append(f"{p}}}")
            return
        if k < 0.92 and impure:         # a call to a function that changes globals
            imp = [f for f in self.funcs if not f[3]]
            if imp:
                # (to a plain variable: an index evaluated before or after the
                # call, which may change what it reads, is not specified)
                name, ret, params, _ = rnd.choice(imp)
                v = rnd.choice([v for v in scope + self.globals if v.kind == "scalar"
                                and not v.name.startswith("i")])
                lv, ty = v.name, v.ty
                args = ", ".join(self.expr(t, scope, 2) for t in params)
                out.append(f"{p}{lv} = ({ty}){name}({args});")
                return
        lv, ty = self.lvalue(scope, impure)
        out.append(f"{p}{lv} = {self.expr(ty, scope, 4)};")

    def function(self, idx, pure):
        rnd = self.rnd
        ret = self.ty()
        params = [self.ty() for _ in range(rnd.randint(0, 3))]
        name = f"f{idx}"
        scope = [Var(f"a{k}", t) for k, t in enumerate(params)]
        locals_ = [Var(f"v{k}", self.ty()) for k in range(rnd.randint(1, 4))]
        body = []
        for v in locals_:
            body.append(f"    {v.ty} {v.name} = {self.expr(v.ty, scope, 2)};")
            scope.append(v)
        for _ in range(rnd.randint(3, 7)):
            self.stmt(scope, 3, body, 1, not pure)
        body.append(f"    return {self.expr(ret, scope, 3)};")
        sig = ", ".join(f"{t} a{k}" for k, t in enumerate(params)) or "void"
        self.lines.append(f"static {ret} {name}({sig})")
        self.lines.append("{")
        self.lines += body
        self.lines.append("}")
        self.lines.append("")
        self.funcs.append((name, ret, params, pure))

    def program(self):
        rnd = self.rnd
        L = self.lines
        L.append(f"/* generated by sim/cc11_diff.py, seed {self.seed} */")
        L.append(PRELUDE)
        for k in range(rnd.randint(3, 6)):
            t = self.ty()
            v = Var(f"g{k}", t)
            self.globals.append(v)
            L.append(f"static {t} {v.name} = {const(rnd, t)};")
        for k in range(rnd.randint(2, 3)):
            t = self.ty()
            n = rnd.choice([2, 4, 8])
            v = Var(f"arr{k}", t, "array", n)
            self.globals.append(v)
            L.append(f"static {t} {v.name}[{n}] = {{{', '.join(const(rnd, t) for _ in range(n))}}};")
        L.append(STRUCT)
        L.append("static struct S s0 = {" + ", ".join(const(rnd, f[1]) for f in STRUCT_FIELDS) + "};")
        L.append("static struct S *sp = &s0;")
        L.append("static int gi = 5;")
        L.append("static int *gp = &gi;")
        L.append("")
        for i in range(rnd.randint(4, 7)):
            self.function(i, pure=rnd.random() < 0.4)
        L.append("int main(void)")
        L.append("{")
        for name, ret, params, _ in self.funcs:
            args = ", ".join(const(rnd, t) for t in params)
            L.append(f"    mix((unsigned long long){name}({args}));")
            L.append("    check();")
        L.append("    return 0;")
        L.append("}")
        # (check: every global into the checksum)
        mixes = [f"    mix((unsigned long long){v.name});" for v in self.globals if v.kind == "scalar"]
        for v in self.globals:
            if v.kind == "array":
                mixes += [f"    mix((unsigned long long){v.name}[{i}]);" for i in range(v.length)]
        mixes += [f"    mix((unsigned long long)s0.{f[0]});" for f in STRUCT_FIELDS]
        mixes.append("    mix((unsigned long long)gi);")
        check = ["static void check(void)", "{"] + mixes + ["    out_hex(h);", "}", ""]
        i = L.index("static struct S *sp = &s0;")
        L[i + 4:i + 4] = check
        return "\n".join(L) + "\n"


STRUCT_FIELDS = [("c", "signed char"), ("u", "unsigned"), ("l", "long"), ("s", "short"),
                 ("b", "unsigned char")]
STRUCT = "struct S { " + " ".join(f"{t} {n};" for n, t in STRUCT_FIELDS) + " };"

# The output (the DL11), the checksum, and the helpers of the division
PRELUDE = r"""
#ifdef __MSP430__
int putchar(int);
static void out_c(int c) { putchar(c); }    /* (clang's oracle, run on the PC) */
#else
static void out_c(int c)
{
    while (!(*(volatile unsigned *)0177564 & 0200))
        ;
    *(volatile unsigned *)0177566 = c;
}
#endif

static unsigned long h = 2166136261UL;

static void out_hex(unsigned long v)
{
    for (int i = 28; i >= 0; i -= 4)
        out_c("0123456789abcdef"[(v >> i) & 15]);
    out_c('\n');
}

static void mix(unsigned long long v)
{
    h = (h ^ (unsigned long)v) * 16777619UL;
    h = (h ^ (unsigned long)(v >> 32)) * 16777619UL;
}

static void check(void);

static unsigned udiv_16(unsigned a, unsigned b) { return b ? a / b : a; }
static unsigned umod_16(unsigned a, unsigned b) { return b ? a % b : a; }
static unsigned long udiv_32(unsigned long a, unsigned long b) { return b ? a / b : a; }
static unsigned long umod_32(unsigned long a, unsigned long b) { return b ? a % b : a; }
static unsigned long long udiv_64(unsigned long long a, unsigned long long b) { return b ? a / b : a; }
static unsigned long long umod_64(unsigned long long a, unsigned long long b) { return b ? a % b : a; }
static int sdiv_8(int a, int b) { return b ? a / b : a; }
static int smod_8(int a, int b) { return b ? a % b : a; }
static int sdiv_16(int a, int b) { return (b == 0 || (a == -32767 - 1 && b == -1)) ? a : a / b; }
static int smod_16(int a, int b) { return (b == 0 || (a == -32767 - 1 && b == -1)) ? a : a % b; }
static long sdiv_32(long a, long b) { return (b == 0 || (a == -2147483647L - 1 && b == -1)) ? a : a / b; }
static long smod_32(long a, long b) { return (b == 0 || (a == -2147483647L - 1 && b == -1)) ? a : a % b; }
static long long sdiv_64(long long a, long long b)
{
    return (b == 0 || (a == -9223372036854775807LL - 1 && b == -1)) ? a : a / b;
}
static long long smod_64(long long a, long long b)
{
    return (b == 0 || (a == -9223372036854775807LL - 1 && b == -1)) ? a : a % b;
}
"""

CC11_CRT0 = """; the start of a program of sim/cc11_diff.py: SP, main, HALT
        .case
        .text
        .globl  _main
start:  mov     #160000,sp
        jsr     pc,_main
        halt
        .end    start
"""
GCC_CRT0 = """/ the start of a program of sim/cc11_diff.py (GNU as)
	.text
	.globl	_start, _main, ___main
_start:
	mov	$0160000, sp
	jsr	pc, _main
	halt
___main:
	rts	pc
"""
MAX_STEPS = 60_000_000
LONG_ASIDE = False      # a program cc11's builds do not end in MAX_STEPS: aside, not a failure
STACK_TOP = 0o160000  # (crt0's SP)
STACK_ROOM = 0o4000   # (2 KB for the stack: what a program may not use)
CFLAGS = []           # (-I and -D for every compiler: sim/cc11_csmith.py)


def run_words(words):
    import cc
    code, out, steps = cc.run_model(words, max_steps=MAX_STEPS)
    return out if code is not None else None


def cc11_run(src, d, opt):
    """The program's output through cc11 (opt: [] or ["-O0"]), or (None, why)."""
    import asm11
    import cc11_check
    tag = opt[0][1:].lower() if opt else "o"       # (o, o0, os: each build its own files)
    s = os.path.join(d, f"cc11_{tag}.s")
    r = subprocess.run([asm11.tool("cc11"), "-S"] + opt + CFLAGS + ["-o", s, src], capture_output=True,
                       text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        return None, "cc11: " + (r.stderr.strip().splitlines() or ["?"])[-1]
    o, err = cc11_check.assemble(s, d)
    if not o:
        if "more than 177777 bytes" in err:
            return None, "the program goes past 177777: " + err
        return None, "as11: " + err
    b = os.path.join(d, f"cc11_{tag}.bin")
    m = os.path.join(d, f"cc11_{tag}.map")
    r = subprocess.run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b, "-M", m,
                        os.path.join(d, "..", "rt", "crt0.o"), o,
                        os.path.join(d, "..", "rt", "libcc11", "libcc11.a")],
                       capture_output=True, text=True)
    if r.returncode:
        return None, "ld11: " + r.stderr.strip()
    # (the stack comes down from 160000: a program whose BSS reaches into its
    #  room gets overwritten, as the -O0 code of a big csmith program)
    end = int(open(m).readline().split("end ")[1].split()[0], 8)
    if end > STACK_TOP - STACK_ROOM:
        return None, f"the program goes past {STACK_TOP - STACK_ROOM:o}, its stack's room: it ends at {end:o}"
    data = open(b, "rb").read()
    words = {0o1000 + i: data[i] | ((data[i + 1] if i + 1 < len(data) else 0) << 8)
             for i in range(0, len(data), 2)}
    out = run_words(words)
    return (out, None) if out is not None else (None, "hangs")


def gcc_run(src, d, opt):
    import cc
    o = os.path.join(d, f"gcc{opt}.o")
    flags = ["-msoft-float", "-m40", opt, "-w", "-std=gnu11", "-fno-builtin", "-ffreestanding"] + CFLAGS
    r = cc.run_tool([cc.tool("gcc")] + flags + ["-c", "-o", cc.tpath(o), cc.tpath(src)], check=False)
    if r.returncode:
        return None, "gcc: " + r.stderr.strip()[-300:]
    aout = os.path.join(d, f"gcc{opt}.aout")
    r = cc.run_tool([cc.tool("gcc"), "-msoft-float", "-m40", "-nostdlib", "-T",
                     cc.tpath(os.path.join(cc.SWC, "updp11.ld")), "-o", cc.tpath(aout),
                     cc.tpath(os.path.join(d, "..", "rt", "gcc_crt0.o")), cc.tpath(o), "-lgcc"],
                    check=False)
    if r.returncode:
        return None, "gcc ld: " + r.stderr.strip()[-300:]
    srec = aout[:-5] + ".srec"
    cc.run_tool([cc.tool("objcopy"), "-O", "srec", f"--change-addresses=0x{cc.START:x}",
                 cc.tpath(aout), cc.tpath(srec)])
    out = run_words(cc.load_srec(srec))
    return (out, None) if out is not None else (None, "hangs")


def oracle():
    """GCC pdp11 if it is installed, else clang for the MSP430 (sim/oracle16.py),
    else none (cc11's builds only against each other)."""
    import cc
    import oracle16
    if os.environ.get("CC11_ORACLE") in ("gcc", "clang", "none"):
        return os.environ["CC11_ORACLE"]
    return "gcc" if cc.available() else "clang" if oracle16.available() else "none"


def runtime(d, orc):
    import cc
    import cc11_check
    os.makedirs(d, exist_ok=True)
    s = os.path.join(d, "crt0.s")
    open(s, "w", newline="\n").write(CC11_CRT0)
    o, err = cc11_check.assemble(s, d)
    if not o:
        raise SystemExit(f"FAIL: cc11_diff: crt0: {err}")
    cc11_check.build_libcc11(os.path.join(d, "libcc11"))
    if orc == "gcc":
        g = os.path.join(d, "gcc_crt0.s")
        open(g, "w", newline="\n").write(GCC_CRT0)
        cc.run_tool([cc.tool("as"), "-o", cc.tpath(os.path.join(d, "gcc_crt0.o")), cc.tpath(g)])


def ref_runs(orc, src, d):
    """The oracle's two builds: [(name, runner)]."""
    import oracle16
    if orc == "gcc":
        return [("GCC -O0", lambda: gcc_run(src, d, "-O0")), ("GCC -Os", lambda: gcc_run(src, d, "-Os"))]
    if orc == "clang":
        return [("clang -O0", lambda: oracle16.run(src, d, "-O0", CFLAGS)),
                ("clang -O2", lambda: oracle16.run(src, d, "-O2", CFLAGS))]
    return [("cc11 -O0", lambda: cc11_run(src, d, ["-O0"]))]


CC11_OPTS = [("cc11", []), ("cc11 -O0", ["-O0"]), ("cc11 -Os", ["-Os"])]


def first_diff(want, got):
    want, got = want.splitlines(), got.splitlines()
    k = next((i for i in range(max(len(want), len(got)))
              if i >= len(want) or i >= len(got) or want[i] != got[i]), 0)
    return k, (got[k] if k < len(got) else "-"), (want[k] if k < len(want) else "-")


def compare(src, dd, orc):
    """("SAME" | "DIFF" | "SKIP", info) of one program against the oracle."""
    refs = []
    for name, run in ref_runs(orc, src, dd):
        out, e = run()
        if out is None:
            return "SKIP" if orc != "none" or "goes past" in e else "DIFF", f"{name}: {e}"
        refs.append((name, out))
    (rn, ref), others = refs[0], refs[1:]
    for name, out in others:
        if out != ref:
            # (the oracle disagrees with itself: set aside; which one cc11 agrees with, said)
            o, _ = cc11_run(src, dd, [])
            side = lambda x: rn if x == ref else name if x == out else "neither"
            return "SKIP", f"{rn} and {name} differ (cc11 as {side(o)})"
    res, ended, hung = [], [], []
    for tag, opt in CC11_OPTS:
        if orc == "none" and opt == ["-O0"]:
            continue
        out, e = cc11_run(src, dd, opt)
        if out is None and "goes past" in e:
            continue                    # (too big to judge: -O0's code of a csmith program)
        if out is None and e == "hangs":
            hung.append(tag)
            continue
        ended.append(tag)
        if out is None:
            res.append(f"{tag}: {e}")
        elif out != ref:
            k, got, want = first_diff(ref, out)
            res.append(f"{tag}: check {k + 1} (after f{k}) is {got}, {rn} {want}")
    # (with LONG_ASIDE: too long for the model if no build ends, or only -O0, the
    #  slowest, does not; an optimized build that does not end when -O0 does is wrong)
    if hung and not (LONG_ASIDE and (not ended or hung == ["cc11 -O0"])):
        res += [f"{tag}: hangs" for tag in hung]
    if res:
        return "DIFF", "; ".join(res)
    if hung and not ended:
        return "SKIP", f"cc11: no end in {MAX_STEPS // 1_000_000} million instructions"
    return "SAME", f"{len(ref.splitlines())} checks"


def one(seed, d, keep, orc, gen=None):
    dd = os.path.join(d, f"p{seed}")
    os.makedirs(dd, exist_ok=True)
    src = os.path.join(dd, f"p{seed}.c")
    open(src, "w", newline="\n").write((gen or Gen)(seed).program())
    kind, info = compare(src, dd, orc)
    if kind == "SAME" and not keep:
        shutil.rmtree(dd, ignore_errors=True)
    return seed, kind, info


def check(d, n=12, seed=1, keep=False, gen=None, what="random programs"):
    orc = oracle()
    runtime(os.path.join(d, "rt"), orc)
    with ThreadPoolExecutor(6) as ex:
        res = list(ex.map(lambda s: one(s, d, keep, orc, gen), range(seed, seed + n)))
    bad = skip = 0
    for s, kind, info in res:
        if kind != "SAME":
            print(f"{kind:5} p{s}: {info.splitlines()[0] if kind == 'SKIP' else info}")
        bad += kind == "DIFF"
        skip += kind == "SKIP"
    against = {"gcc": "GCC pdp11", "clang": "clang (MSP430)", "none": "cc11 -O0 (no oracle)"}[orc]
    print(("PASS" if not bad else "FAIL") + f": cc11 against {against} on {n} {what}"
          f" ({n - bad - skip} the same, {bad} different, {skip} set aside)"
          + (f"; the programs in {d}" if bad else ""))
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    n = int(a[0]) if a and a[0].isdigit() else 12
    seed = int(a[a.index("--seed") + 1]) if "--seed" in a else 1
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11_diff"), n, seed, "--keep" in a) else 1)
