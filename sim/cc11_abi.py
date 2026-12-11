"""cc11's calls against an oracle on random programs (test "cc11_abi"; docs/cc11.md section 8).

    python sim/cc11_abi.py [N] [--seed S] [--keep]

The programs of sim/cc11_diff.py check the arithmetic; these check the calls:
functions with up to 8 parameters of every type (char to long long, float,
double, pointers, structures by value of odd and even sizes), returning any of
them (a structure through its hidden pointer), that pass their own parameters
on to other functions unchanged, reordered, converted, or as the results of
other calls (nested calls as arguments), often with no locals (functions
without a frame, which read their parameters from SP: the bug of a long
parameter passed on, 2026-12-10), through pointers to functions, with
variable arguments (va_arg of every promoted type and of a structure), and
recursive.  Every function mixes what it receives into the checksum, which
main prints after each call.  The oracle and the comparison are cc11_diff's
(GCC pdp11, else clang for the MSP430, else cc11 -O0); each oracle leaves out
what it cannot judge: clang the variadic functions, GCC float, double and the
char members of structures (Gen).
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "tools"))

import cc11_diff  # noqa: E402

INTS = [("signed char", 8), ("unsigned char", 8), ("short", 16), ("unsigned short", 16),
        ("int", 16), ("unsigned", 16), ("long", 32), ("unsigned long", 32),
        ("long long", 64), ("unsigned long long", 64)]
FLOATS = ["float", "double"]
FCONST = ["0.0", "1.0", "-1.5", "2.25", "1024.0", "-0.125", "3.0e10", "6.5e-5"]

PRELUDE = r"""
#include <stdarg.h>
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

/* (a floating value by its value: its integer part and a few fraction bits, in range) */
static void mixd(double d)
{
    int neg = d < 0;
    if (neg)
        d = -d;
    if (d > 1e15)
        d = 1e15;
    mix((unsigned long long)(d * 64.0) * 2 + neg);
}
"""


class Gen:
    # (lli runs the IR of variadic functions with the PC's va_list, not the
    # MSP430's: with clang as the oracle, none; they are compared with GCC)
    VARIADIC = True
    # (with GCC pdp11 as the oracle, no float or double and no char members:
    # GCC's -O0 and -Os disagree on its floating point in software, -O0 builds a
    # compound literal of a structure with a char wrong, and both pass such a
    # structure through "..." wrong; docs/cc11.md section 8)
    GCC = False

    def __init__(self, seed):
        self.rnd = random.Random(seed)
        self.seed = seed
        self.structs = []           # (name, [(field, type)])
        self.funcs = []             # (name, ret, [parameter types], variadic)
        self.rec = set()            # (the recursive ones)
        self.L = []

    # ---- types
    def scalar(self):
        r = self.rnd.random()
        if r < 0.12 and not self.GCC:
            return self.rnd.choice(FLOATS)
        return self.rnd.choices([t for t, _ in INTS], [2, 2, 1, 1, 4, 3, 4, 3, 2, 2])[0]

    def field(self):
        """A structure's member (with GCC as the oracle, no char)."""
        while True:
            t = self.scalar()
            if not self.GCC or not t.endswith("char"):
                return t

    def ty(self, structs=True):
        r = self.rnd.random()
        if structs and self.structs and r < 0.2:
            return "struct " + self.rnd.choice(self.structs)[0]
        if r < 0.27:
            return self.scalar() + " *"
        return self.scalar()

    def struct_fields(self, ty):
        n = ty.split()[1]
        return next(f for s, f in self.structs if s == n)

    def bits(self, ty):
        return dict(INTS).get(ty)

    # ---- values
    def const(self, ty):
        rnd = self.rnd
        if ty in FLOATS:
            return rnd.choice(FCONST) + ("f" if ty == "float" else "")
        if ty.endswith("*"):
            return f"&{self.pool(ty[:-2].strip())}"
        if ty.startswith("struct"):
            return "(" + ty + "){" + ", ".join(self.const(t) for _, t in self.struct_fields(ty)) + "}"
        b = self.bits(ty)
        v = rnd.choice([0, 1, -1, 2, 7, 100, 255, (1 << (b - 1)) - 1, -(1 << (b - 1)),
                        rnd.getrandbits(b) - (1 << (b - 1))])
        suf = {8: "", 16: "", 32: "L", 64: "LL"}[b]
        if v == -(1 << (b - 1)):
            return f"({ty})(-{(1 << (b - 1)) - 1}{suf} - 1)"
        return f"({ty}){v}{suf}"

    def pool(self, base):
        """A global of this type that pointers point to."""
        return "pool_" + base.replace(" ", "_")

    def value(self, ty, params, depth, calls=None):
        """An expression of type ty: a parameter, a converted one, a constant, a call.

        calls: [the calls still allowed among these arguments]: one at most,
        as every function changes the checksum and the order in which the
        arguments are evaluated is not specified."""
        rnd = self.rnd
        same = [n for n, t in params if t == ty]
        r = rnd.random()
        if same and r < 0.55:
            return rnd.choice(same)
        conv = [n for n, t in params if (ty in FLOATS or self.bits(ty)) and
                (t in FLOATS or self.bits(t)) and not (t in FLOATS and self.bits(ty))]
        if conv and r < 0.7:
            return f"({ty}){rnd.choice(conv)}"
        if calls is None:
            calls = [0]
        cands = [f for f in self.funcs if f[1] == ty and not f[3]]
        if cands and calls[0] > 0 and depth > 0 and r < 0.85:
            calls[0] -= 1
            name, _, ps, _ = rnd.choice(cands)
            inner = [1]
            return f"{name}({', '.join(self.value(t, params, depth - 1, inner) for t in ps)})"
        return self.const(ty)

    # ---- mixing what a function received
    def mix_of(self, expr, ty):
        if ty in FLOATS:
            return [f"mixd({expr});"]
        if ty.endswith("*"):
            base = ty[:-2].strip()
            return self.mix_of(f"*{expr}", base)
        if ty.startswith("struct"):
            out = []
            for f, t in self.struct_fields(ty):
                out += self.mix_of(f"{expr}.{f}", t)
            return out
        return [f"mix((unsigned long long){expr});"]

    def ret_of(self, ty, params):
        """A value to return, from the checksum and the parameters."""
        if ty.startswith("struct"):
            fs = self.struct_fields(ty)
            return "(" + ty + "){" + ", ".join(self.ret_of(t, params) for _, t in fs) + "}"
        if ty.endswith("*"):
            return f"&{self.pool(ty[:-2].strip())}"
        if ty in FLOATS:
            same = [n for n, t in params if t == ty]
            if same:
                return f"({ty})({self.rnd.choice(same)} * 0.5 + (h & 255))"
            return f"({ty})(h & 4095)"
        return f"({ty})h"

    # ---- functions
    def leaf(self, idx):
        rnd = self.rnd
        ret = self.ty() if rnd.random() < 0.9 else "void"
        params = [(f"a{k}", self.ty()) for k in range(rnd.randint(0, 8))]
        body = []
        for n, t in params:
            body += self.mix_of(n, t)
        if ret != "void":
            body.append(f"return {self.ret_of(ret, params)};")
        self.emit(f"f{idx}", ret, params, body)

    def forwarder(self, idx):
        """Passes its parameters on: often with no locals and a single call."""
        rnd = self.rnd
        callee = rnd.choice([f for f in self.funcs if not f[3]])
        name, cret, cparams, _ = callee
        ret = cret if rnd.random() < 0.7 else self.ty()
        # (its parameters: mostly the callee's types, shuffled, a few more)
        params = [(f"a{k}", t) for k, t in enumerate(rnd.sample(cparams, len(cparams)))]
        params += [(f"a{len(params) + k}", self.ty()) for k in range(rnd.randint(0, 2))]
        rnd.shuffle(params)
        one = [1]
        args = ", ".join(self.value(t, params, 2, one) for t in cparams)
        call = f"{name}({args})"
        body = []
        if rnd.random() < 0.3:
            for n, t in params[:2]:
                body += self.mix_of(n, t)
        if cret == "void":
            body.append(f"{call};")
            if ret != "void":
                body.append(f"return {self.ret_of(ret, params)};")
        elif ret == cret:
            body.append(f"return {call};")
        elif ret == "void":
            body.append(f"{call};")
        else:
            body.append(f"{cret} r = {call};")
            body += self.mix_of("r", cret)
            body.append(f"return {self.ret_of(ret, params)};")
        self.emit(f"f{idx}", ret, params, body)

    def variadic(self, idx):
        """f(int n, ...): the types of its arguments chosen at each call (a code each)."""
        rnd = self.rnd
        kinds = rnd.sample(["i", "u", "l", "q", "p"] + (["d"] if not self.GCC else [])
                           + (["s"] if self.structs else []), rnd.randint(2, 5))
        sname = rnd.choice(self.structs)[0] if self.structs else None
        body = ["va_list ap;", "va_start(ap, n);", "for (int i = 0; i < n; i++) {",
                "    switch (kinds[i]) {"]
        T = {"i": "int", "u": "unsigned", "l": "long", "q": "long long", "d": "double",
             "p": "long *"}
        for k in kinds:
            if k == "s":
                body.append(f"    case 's': {{ struct {sname} v = va_arg(ap, struct {sname});")
                body += ["        " + m for m in self.mix_of("v", f"struct {sname}")]
                body.append("        break; }")
            else:
                body.append(f"    case '{k}': {{ {T[k]} v = va_arg(ap, {T[k]});")
                body += ["        " + m for m in self.mix_of("v", T[k])]
                body.append("        break; }")
        body += ["    }", "}", "va_end(ap);", "return (long)h;"]
        name = f"f{idx}"
        self.L.append(f"static long {name}(const char *kinds, int n, ...)")
        self.L.append("{")
        self.L += ["    " + b for b in body]
        self.L += ["}", ""]
        self.funcs.append((name, "long", ["const char *", "int"], (kinds, sname, T)))

    def variadic_call(self, f, params):
        rnd = self.rnd
        name, _, _, (kinds, sname, T) = f
        seq = [rnd.choice(kinds) for _ in range(rnd.randint(1, 6))]
        args = []
        for k in seq:
            if k == "s":
                args.append(self.value(f"struct {sname}", params, 1))
            elif k == "p":
                args.append(self.value("long *", params, 1))
            else:
                # (a narrower argument promoted by the call itself)
                src = {"i": rnd.choice(["int", "signed char", "short", "unsigned char"]),
                       "u": rnd.choice(["unsigned", "unsigned short"]), "l": "long",
                       "q": "long long", "d": rnd.choice(["double", "float"])}[k]
                args.append(self.value(src, params, 1))
        return f'{name}("{"".join(seq)}", {len(seq)}, {", ".join(args)})'

    def recursive(self, idx):
        """Counts down, passing its parameters on and changed."""
        rnd = self.rnd
        t = rnd.choice(["long", "unsigned long", "long long", "int"] + (["double"] if not self.GCC else []))
        u = self.ty(structs=True)
        params = [("n", "int"), ("x", t), ("y", u)]
        nxt = f"({t})((unsigned long long)x + 3)" if t != "double" else "x * 0.5"
        body = self.mix_of("x", t) + self.mix_of("y", u)
        body.append("if (n <= 0 || n > 6) return x;")   # (called from elsewhere with any n)
        body.append(f"return f{idx}(n - 1, {nxt}, y);")
        self.emit(f"f{idx}", t, params, body)
        self.rec.add(f"f{idx}")

    def through_pointer(self, idx):
        """Calls one of the functions of a signature through a table of pointers."""
        rnd = self.rnd
        cands = [f for f in self.funcs if not f[3]]
        name, ret, ps, _ = rnd.choice(cands)
        same = [f[0] for f in cands if f[1] == ret and f[2] == ps]
        sig = ", ".join(ps) or "void"
        tab = f"tab{idx}"
        self.L.append(f"static {ret} (*const {tab}[])({sig}) = {{{', '.join(same)}}};")
        params = [("k", "unsigned")] + [(f"a{k}", t) for k, t in enumerate(ps)]
        call = f"{tab}[k % {len(same)}]({', '.join(n for n, _ in params[1:])})"
        body = [f"return {call};"] if ret != "void" else [f"{call};"]
        self.emit(f"f{idx}", ret, params, body)

    def emit(self, name, ret, params, body):
        sig = ", ".join(f"{t} {n}" if not t.endswith("*") else f"{t}{n}" for n, t in params) or "void"
        self.L.append(f"static {ret} {name}({sig})")
        self.L.append("{")
        self.L += ["    " + b for b in body]
        self.L += ["}", ""]
        self.funcs.append((name, ret, [t for _, t in params], None))   # (the types, for callers)

    def program(self):
        rnd = self.rnd
        L = self.L
        L.append(f"/* generated by sim/cc11_abi.py, seed {self.seed} */")
        L.append(PRELUDE)
        for t in [t for t, _ in INTS] + FLOATS:
            L.append(f"static {t} {self.pool(t)} = {self.const(t) if t in FLOATS else f'({t})' + str(rnd.randint(1, 120))};")
        for k in range(rnd.randint(1, 3)):
            fs = [(f"m{j}", self.field()) for j in range(rnd.randint(1, 5))]
            if rnd.random() < 0.3 and not self.GCC:
                fs = [("c0", "signed char")] + fs if rnd.random() < 0.5 else fs + [("c9", "unsigned char")]
            self.structs.append((f"S{k}", fs))
            L.append(f"struct S{k} {{ " + " ".join(f"{t} {f};" for f, t in fs) + " };")
        L.append("")
        n = rnd.randint(8, 14)
        for i in range(n):
            r = rnd.random()
            if i < 3 or r < 0.25:
                self.leaf(i)
            elif r < 0.7:
                self.forwarder(i)
            elif r < 0.8 and self.VARIADIC:
                self.variadic(i)
            elif r < 0.9:
                self.through_pointer(i)
            else:
                self.recursive(i)
        L.append("int main(void)")
        L.append("{")
        for f in self.funcs:
            name, ret, ps, var = f
            if var:
                call = self.variadic_call(f, [])
            elif name in self.rec:
                call = f"{name}({rnd.randint(0, 5)}, {', '.join(self.const(t) for t in ps[1:])})"
            else:
                call = f"{name}({', '.join(self.const(t) for t in ps)})"
            if ret == "void":
                L.append(f"    {call};")
            else:
                L.append("    {")
                L.append(f"        {ret} r = {call};")
                L += ["        " + m for m in self.mix_of("r", ret)]
                L.append("    }")
            L.append("    out_hex(h);")
        L.append("    return 0;")
        L.append("}")
        return "\n".join(L) + "\n"


def check(d, n=12, seed=1, keep=False):
    orc = cc11_diff.oracle()
    Gen.VARIADIC = orc != "clang"
    Gen.GCC = orc == "gcc"
    return cc11_diff.check(d, n, seed, keep, gen=Gen, what="random programs of calls"
                           + ("" if Gen.VARIADIC else " (no variadic ones: clang's oracle)")
                           + (" (no float, double or char members: GCC's oracle)" if Gen.GCC else ""))


if __name__ == "__main__":
    a = sys.argv[1:]
    n = int(a[0]) if a and a[0].isdigit() else 12
    seed = int(a[a.index("--seed") + 1]) if "--seed" in a else 1
    sys.exit(0 if check(os.path.join(HERE, "build", "cc11_abi"), n, seed, "--keep" in a) else 1)
