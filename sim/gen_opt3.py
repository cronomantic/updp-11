"""Writes toolchain/src/cc11/test/opt3.c and opt3u.c (docs/cc11.md section 8):
long longs and unsigned long longs with operands (stage 7 of the optimizer),
each expected value computed here with Python's integers (two files: one
does not fit in memory with -O0).

    python sim/gen_opt3.py
"""
import os

M = (1 << 64) - 1


def s64(v):
    v &= M
    return v - (1 << 64) if v >> 63 else v


def lit(v, uns):
    v &= M
    return "0x%XULL" % v if uns else ("(long long)0x%XULL" % v)


vals = [1, -1, -0x8000000000000000, 0x123456789ABCDEF0, -0x0F0F0F0F0F0F0F0F, 0xFFFFFFFF]


def write(uns, name):
    lines = []
    checks = [0]

    def check(expr, expect):
        lines.append("    C(%d, (%s) == %s);" % (checks[0], expr, expect))
        checks[0] += 1

    def w(v):
        return lit(v, uns)

    T = "unsigned long long" if uns else "long long"
    for i, a in enumerate(vals):
        av = a & M if uns else s64(a)
        b = vals[(i * 7 + 3) % len(vals)]
        bv = b & M if uns else s64(b)
        lines.append("  {")
        lines.append("    %s x = id(%s), y = id(%s);" % (T, w(a), w(b)))
        lines.append("    g = x;")
        G = "g"
        check("x + %s" % w(b), w(av + bv))
        check("%s + y" % G, w(av + bv))
        check("x - %s" % G, w(0))
        check("y - %s" % G, w(bv - av))
        check("(x & %s) == %s" % (w(b), w(av & bv)), "1")
        check("(x | %s) == %s" % (w(b), w(av | bv)), "1")
        check("(x ^ %s) == %s" % (w(b), w(av ^ bv)), "1")
        check("(%s & y) == %s" % (G, w(av & bv)), "1")
        check("(x < %s)" % w(b), "%d" % (av < bv))
        check("(x <= %s)" % w(b), "%d" % (av <= bv))
        check("(%s < y)" % G, "%d" % (av < bv))
        check("(x == %s)" % w(b), "%d" % (av == bv))
        check("(x != y)", "%d" % (av != bv))
        for k in (1, 5, 16, 17, 33, 48, 63):
            check("(x << %d) == %s" % (k, w(av << k)), "1")
            sh = (av & M) >> k if uns else s64(av) >> k
            check("(x >> %d) == %s" % (k, w(sh)), "1")
        # in place
        lines.append("    %s += y;" % G)
        check(G, w(av + bv))
        lines.append("    %s -= %s;" % (G, w(5)))
        check(G, w(av + bv - 5))
        lines.append("    %s &= %s;" % (G, w(0xFFFF0000FFFF00FF)))
        cur = (av + bv - 5) & 0xFFFF0000FFFF00FF
        check(G, w(cur))
        lines.append("    %s |= y;" % G)
        cur |= bv
        check(G, w(cur))
        lines.append("    %s ^= y;" % G)
        cur ^= bv
        check(G, w(cur))
        lines.append("    %s ^= %s;" % (G, w(0x00FF00FF00FF00FF)))
        cur ^= 0x00FF00FF00FF00FF
        check(G, w(cur))
        lines.append("    %s &= y;" % G)
        cur &= bv & M
        check(G, w(cur))
        lines.append("    %s++;" % G)
        cur += 1
        check(G, w(cur))
        lines.append("    %s = y;" % G)
        check(G, w(bv))
        # arguments and conditions
        check("id(%s)" % G, w(bv))
        lines.append("    if (x < y) r += 1; if (x == 0) r += 2; if (%s != %s) r += 4;" % (G, w(b)))
        r_exp = (av < bv) * 1 + (av == 0) * 2 + 0
        lines.append("    ASSERT(%d, r); r = 0;" % r_exp)
        lines.append("  }")

    src = """#include "test.h"

// (cc11's own: %(T)ss with operands, docs/cc11.md section 4, stage 7;
// written with its expected values by sim/gen_opt3.py; -O0 gives the same)

%(T)s g;

static char where[] = "%(name)s: check";
#define C(n, x) (checkno = n, assert(1, x, where))
static int checkno;

static %(T)s id(%(T)s x) { return x; }

int main() {
  int r = 0;
%(body)s
  printf("OK\\n");
  return 0;
}
""" % {"T": T, "name": name, "body": "\n".join(lines)}
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "toolchain", "src", "cc11", "test",
                       name + ".c")
    open(out, "w", newline="\n").write(src)
    print(name, checks[0], "checks")


write(False, "opt3")
write(True, "opt3u")
