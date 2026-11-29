"""Test of the software SD driver (sw/c/lib/sd.c) on a generated SoC with SPI.

gen(dir, hc): generates sim/socs/sd.toml, puts sim/tests_soc/boot.s in its ROM
(jumps to 1000) and compiles sim/tests_soc/sd.c against its updp11_soc.h, with
the stack in the 8 KB block RAM; the program is preloaded into the RAM.
check(dir, hc): the console says "type 2" (SDHC) or "type 1" (SDSC) and
"ok" (the strings sim/tests_soc/sd.c prints).
Needs the C toolchain (docs/c.md).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import cc  # noqa: E402
import mkrom  # noqa: E402
import socgen  # noqa: E402

SOC = os.path.join(ROOT, "sim", "socs", "sd.toml")
ROM = os.path.join(ROOT, "sim", "tests_soc", "boot.s")
PROG = os.path.join(ROOT, "sim", "tests_soc", "sd.c")


def sources():
    return socgen.Soc(SOC).rtl_files() + ["sim/tb/sdcard_model.v", "sim/tb/tb_soc_sd.v"]


def gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([SOC]) != 0:
        print("FAIL: sim/socs/sd.toml is not generated")
        return None
    mkrom.build(ROM, 0o174000, 512, os.path.join(d, "boot"))
    s = socgen.Soc(SOC)
    cc.SOC_DIRS[:] = [os.path.dirname(s.outputs()["c"])]
    try:
        srec = cc.compile_program([PROG], os.path.join(d, "sd"), True, 0o20000)
    except cc.CcError as e:
        print(f"FAIL: {e}")
        return None
    finally:
        cc.SOC_DIRS[:] = []
    words = cc.load_srec(srec)
    if max(words) >= 0o20000 - 0o400:
        print("FAIL: the program does not fit in the 8 KB of RAM")
        return None
    lo, hi = [0] * 4096, [0] * 4096
    for a, w in words.items():
        lo[a // 2], hi[a // 2] = w & 0xFF, w >> 8
    for name, v in (("ram_lo.hex", lo), ("ram_hi.hex", hi)):
        with open(os.path.join(d, name), "w", newline="\n") as f:
            f.write("".join(f"{x:02x}\n" for x in v))
    print(f"sd.c: {len(words)} words")
    return ["+ram_lo=ram_lo.hex", "+ram_hi=ram_hi.hex"]


def check(d, hc):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    want = f"type {2 if hc else 1}"
    if want in out and "ok" in out.split():
        print(f"PASS: software SD ({'SDHC' if hc else 'SDSC'})")
        return True
    print(f"FAIL: software SD: {out.strip()!r}")
    return False
