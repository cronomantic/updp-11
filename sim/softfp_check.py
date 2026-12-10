"""libcc11's floating point (sw/cc11/libcc11/fp.s, and its model in C: ref/) checked
bit for bit (test "softfp"; docs/cc11.md section 8).

1. On the PC: the model in C built with the PC's compiler, against its FPU
   (sim/softfp_host.c): random operands, mostly of chosen kinds (0,
   subnormals, the largest and smallest numbers, infinities, NaNs, values
   near each other), of every operation and conversion.
2. On the ISA model: the routines in assembler (sw/cc11/libcc11/fp.s), called
   one by one from Python with random operands of the same kinds, against the
   PC (Python's floats are IEEE doubles; a float result is a double one
   rounded once to float, exact for + - * /); R2-R5 and SP checked too.

  python sim/softfp_check.py [N]       (N cases of each operation on the PC)
"""
import ctypes
import math
import os
import random
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "model"))

LIBCC11 = os.path.join(ROOT, "sw", "cc11", "libcc11")
REF = os.path.join(LIBCC11, "ref")             # the model in C (fp.h)
D = os.path.join(HERE, "build", "softfp")


def fp_sources():
    return sorted(os.path.join(REF, f) for f in os.listdir(REF)
                  if f.endswith(".c") and f[:3] in ("sf_", "df_"))


def host(n, seeds=(1, 2, 3)):
    import emu
    cc = emu.compiler()
    if cc is None:
        print("FAIL  softfp: no C compiler for the PC")
        return False
    os.makedirs(D, exist_ok=True)
    exe = os.path.join(D, "softfp_host" + (".exe" if os.name == "nt" else ""))
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(cc) + os.pathsep + env.get("PATH", "")
    r = subprocess.run([cc, "-O2", "-std=c11", "-D_DEFAULT_SOURCE", "-Wall", "-Wno-unused-function",
                        "-o", exe,
                        os.path.join(HERE, "softfp_host.c")] + fp_sources(),
                       capture_output=True, text=True, env=env)
    if r.returncode:
        print(f"FAIL  softfp: the PC's build:\n{r.stdout}{r.stderr}")
        return False
    ok = True
    for seed in seeds:
        r = subprocess.run([exe, str(n), str(seed)], capture_output=True, text=True, env=env)
        out = r.stdout.strip()
        print(f"{'ok   ' if r.returncode == 0 else 'FAIL '} softfp on the PC, seed {seed}: "
              + out.splitlines()[-1] if out else "?")
        if r.returncode:
            print("\n".join(out.splitlines()[:-1]))
            ok = False
    return ok


# ---- 2. the routines of fp.s on the ISA model, against the PC (Python)
DRIVER = """; softfp_check: the return of every call (a HALT)
        .case
        .text
start:  halt
        .end    start
"""


def words(v, n):
    return [(v >> (16 * (n - 1 - i))) & 0xFFFF for i in range(n)]


def f32_bits(x):
    return struct.unpack("<I", struct.pack("<f", x))[0]


def f64_bits(x):
    return struct.unpack("<Q", struct.pack("<d", x))[0]


def f32_val(b):
    return struct.unpack("<f", struct.pack("<I", b))[0]


def f64_val(b):
    return struct.unpack("<d", struct.pack("<Q", b))[0]


def to_f32(x):
    """A double rounded once to a float (the C conversion: infinities past the largest)."""
    return ctypes.c_float(x).value


def int_to_f32(i):
    """An integer rounded once to a float, ties to even."""
    m = abs(i)
    if m < 1 << 53:
        return to_f32(float(i))
    shift = m.bit_length() - 24
    q, r = divmod(m, 1 << shift)
    half = 1 << (shift - 1)
    if r > half or (r == half and q & 1):
        q += 1
    v = float(q << shift)
    return to_f32(-v if i < 0 else v)


def ieee_div(a, b):
    if b == 0:
        if a == 0 or math.isnan(a):
            return math.nan
        return math.copysign(math.inf, math.copysign(1, a) * math.copysign(1, b))
    return a / b


def operand(rnd, sig_bits, exp_bits, near=None):
    """Random bits, mostly of chosen kinds (as sim/softfp_host.c)."""
    max_exp, sig_mask = (1 << exp_bits) - 1, (1 << sig_bits) - 1
    top = sig_bits + exp_bits
    k = rnd.randrange(14)
    if k == 7 and near is not None:
        return ((near + rnd.randrange(-3, 4)) & ((1 << (top + 1)) - 1)) ^ (rnd.getrandbits(1) << top)
    s = rnd.getrandbits(sig_bits)
    e = {0: 0, 1: 0, 2: 0, 3: 1 + rnd.randrange(3), 4: max_exp - 1 - rnd.randrange(3), 5: max_exp,
         6: max_exp, 8: (max_exp >> 1) + rnd.randrange(-2, 3), 9: (max_exp >> 1) + rnd.randrange(70),
         10: (max_exp >> 1) + rnd.randrange(64)}.get(k)
    if e is None:
        return rnd.getrandbits(top + 1)
    if k in (0, 5):
        s = 0
    elif k == 2:
        s >>= rnd.randrange(sig_bits)
    elif k == 6:
        s |= 1
    elif k == 9:
        s &= ~(sig_mask >> rnd.randrange(sig_bits + 1))
    return rnd.getrandbits(1) << top | e << sig_bits | s


class Model:
    """fp.s linked at 001000 after a HALT, called from Python: the arguments
    and the return (the HALT) on the stack, PC at the routine."""

    def __init__(self, d):
        import asm11
        import pdp11_isa
        os.makedirs(d, exist_ok=True)
        drv = os.path.join(d, "driver.s")
        open(drv, "w", newline="\n").write(DRIVER)
        objs = []
        for s in (drv, os.path.join(LIBCC11, "fp.s")):
            o = os.path.join(d, os.path.basename(s)[:-2] + ".o")
            r = subprocess.run([asm11.tool("as11"), "-o", o, s], capture_output=True, text=True)
            if r.returncode:
                raise RuntimeError(f"as11 {s}: {r.stderr}")
            objs.append(o)
        b, sym = os.path.join(d, "fp.bin"), os.path.join(d, "fp.sym")
        r = subprocess.run([asm11.tool("ld11"), "--bin", "--base", "1000", "-o", b, "--sym", sym] + objs,
                           capture_output=True, text=True)
        if r.returncode:
            raise RuntimeError(f"ld11: {r.stderr}")
        self.sym = {}
        for line in open(sym):
            name, v = line.split()
            self.sym[name] = int(v, 8)
        self.size = os.path.getsize(b)
        self.cpu = pdp11_isa.CPU(psw_mmio=True, odd_trap=True, eis=True)
        self.cpu.mem[0o1000:0o1000 + self.size] = open(b, "rb").read()
        self.steps = 0

    def call(self, name, args, nres):
        """name(args: words) -> nres words of R0..; checks R2-R5 and SP."""
        cpu = self.cpu
        sp = 0o150000
        stack = list(args)
        for i, w in enumerate(stack):
            cpu.mem[sp + 2 + 2 * i] = w & 0xFF
            cpu.mem[sp + 3 + 2 * i] = w >> 8
        cpu.mem[sp], cpu.mem[sp + 1] = 0o1000 & 0xFF, 0o1000 >> 8     # the return: the HALT
        keep = [0o12345, 0o23456, 0o34567, 0o45670]
        cpu.r[2:6] = keep
        cpu.r[6], cpu.r[7] = sp, self.sym["___" + name]
        cpu.halted = False
        n = 0
        while not cpu.halted and n < 200000:
            cpu.step()
            n += 1
        self.steps += n
        if not cpu.halted or cpu.r[7] != 0o1002 or cpu.r[6] != sp + 2:
            raise RuntimeError(f"{name}: no return (PC {cpu.r[7]:06o}, SP {cpu.r[6]:06o}, {n} steps)")
        kept = cpu.r[4:6] if nres == 4 else cpu.r[2:6]
        if kept != (keep[2:] if nres == 4 else keep):
            raise RuntimeError(f"{name}: R2-R5 not kept: {[oct(x) for x in cpu.r[2:6]]}")
        return cpu.r[:nres]


def model(n=150, seed=11):
    rnd = random.Random(seed)
    m = Model(os.path.join(D, "model"))
    bad = []
    count = 0

    def same(kind, got, want):
        if kind == "f":
            g, w = f32_val(got), want
            return (math.isnan(g) and math.isnan(w)) or (not math.isnan(w) and got == f32_bits(w))
        if kind == "d":
            g, w = f64_val(got), want
            return (math.isnan(g) and math.isnan(w)) or (not math.isnan(w) and got == f64_bits(w))
        return got == want

    def join(ws):
        v = 0
        for w in ws:
            v = v << 16 | w
        return v

    def chk(name, args, kind, nres, want, what):
        nonlocal count
        count += 1
        got = join(m.call(name, args, nres))
        if not same(kind, got, want):
            bad.append(f"{name}{what}: {got:0{nres * 4}x}, the PC "
                       f"{(f32_bits(want) if kind == 'f' else f64_bits(want) if kind == 'd' else want):x}")

    def sat(x, bits, signed):
        """The integer of a value of fp.s: toward 0, the nearest end out of range."""
        lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
        if math.isnan(x):
            v = (lo if math.copysign(1, x) < 0 else hi) if signed else hi
        elif math.isinf(x):
            v = lo if x < 0 else hi
        else:
            v = min(max(int(x), lo), hi)
        return v & ((1 << bits) - 1)

    for _ in range(n):
        for p, sb, eb, nw, val, bits, rnd1 in (("sf", 23, 8, 2, f32_val, f32_bits, to_f32),
                                               ("df", 52, 11, 4, f64_val, f64_bits, lambda x: x)):
            kind = "f" if p == "sf" else "d"
            ua = operand(rnd, sb, eb)
            ub = operand(rnd, sb, eb, ua)
            a, b = val(ua), val(ub)
            args = words(ua, nw) + words(ub, nw)
            what = f"({ua:x}, {ub:x})"
            chk(f"add{p}3", args, kind, nw, rnd1(a + b), what)
            chk(f"sub{p}3", args, kind, nw, rnd1(a - b), what)
            chk(f"mul{p}3", args, kind, nw, rnd1(a * b), what)
            chk(f"div{p}3", args, kind, nw, rnd1(ieee_div(a, b)), what)
            un = math.isnan(a) or math.isnan(b)
            for op, unord, test in (("eq", 1, lambda c: (c == 0) == (a == b)),
                                    ("ne", 1, lambda c: (c != 0) == (a != b)),
                                    ("lt", 1, lambda c: (c < 0) == (a < b)),
                                    ("le", 1, lambda c: (c <= 0) == (a <= b)),
                                    ("gt", -1, lambda c: (c > 0) == (a > b)),
                                    ("ge", -1, lambda c: (c >= 0) == (a >= b)),
                                    ("unord", 1, lambda c: (c != 0) == un)):
                count += 1
                c = m.call(f"{op}{p}2", args, 1)[0]
                c = c - 0x10000 if c & 0x8000 else c
                if not test(c):
                    bad.append(f"{op}{p}2{what}: {c}")
            for fx, bits_, signed in (("si", 32, True), ("unssi", 32, False), ("di", 64, True),
                                      ("unsdi", 64, False)):
                if signed or not (a < 0 and not math.isnan(a)):
                    want = sat(a, bits_, signed)
                else:
                    want = 0
                name = f"fix{'uns' if not signed else ''}{p}{fx[-2:]}"
                chk(name, words(ua, nw), "i", bits_ // 16, want, f"({ua:x})")
            if p == "sf":
                chk("extendsfdf2", words(ua, 2), "d", 4, a, f"({ua:x})")
            else:
                chk("truncdfsf2", words(ua, 4), "f", 2, to_f32(a), f"({ua:x})")
        # integers to both
        w = rnd.getrandbits(64) >> rnd.randrange(64)
        for name, bits_, signed in (("si", 32, True), ("unsi", 32, False), ("di", 64, True),
                                    ("undi", 64, False)):
            v = w & ((1 << bits_) - 1)
            iv = v - (1 << bits_) if signed and v >> (bits_ - 1) else v
            chk(f"float{name}sf", words(v, bits_ // 16), "f", 2, int_to_f32(iv), f"({v:x})")
            chk(f"float{name}df", words(v, bits_ // 16), "d", 4, float(iv), f"({v:x})")
    for b in bad[:20]:
        print(f"DIFF {b}")
    print(f"{'ok   ' if not bad else 'FAIL '} softfp on the ISA model: {count} calls, {len(bad)} differences"
          f" ({m.steps} instructions; fp.s {m.size} bytes)")
    return not bad


def check(n=200000):
    ok = host(n)
    ok = model() and ok
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check(int(sys.argv[1]) if len(sys.argv) > 1 else 200000) else 1)
