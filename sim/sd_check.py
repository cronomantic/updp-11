"""Prueba de la SD por software (sw/c/lib/sd.c) en un SoC generado con SPI.

gen(dir, hc): genera sim/socs/sd.toml, pone en su ROM sim/tests_soc/arranque.s
(salta a 1000) y compila sim/tests_soc/sd.c contra su updp11_soc.h, con la pila
en la RAM de bloques de 8 KB; el programa se precarga en la RAM.
check(dir, hc): la consola dice "tipo 2" (SDHC) o "tipo 1" (SDSC) y "bien".
Necesita la toolchain de C (docs/c.md).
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
ROM = os.path.join(ROOT, "sim", "tests_soc", "arranque.s")
PROG = os.path.join(ROOT, "sim", "tests_soc", "sd.c")


def sources():
    return socgen.Soc(SOC).rtl_files() + ["sim/tb/sdcard_model.v", "sim/tb/tb_soc_sd.v"]


def gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([SOC]) != 0:
        print("FAIL: no se genera sim/socs/sd.toml")
        return None
    mkrom.build(ROM, 0o172000, 512, os.path.join(d, "arranque"))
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
        print("FAIL: el programa no cabe en los 8 KB de RAM")
        return None
    lo, hi = [0] * 4096, [0] * 4096
    for a, w in words.items():
        lo[a // 2], hi[a // 2] = w & 0xFF, w >> 8
    for name, v in (("ram_lo.hex", lo), ("ram_hi.hex", hi)):
        with open(os.path.join(d, name), "w", newline="\n") as f:
            f.write("".join(f"{x:02x}\n" for x in v))
    print(f"sd.c: {len(words)} palabras")
    return ["+ram_lo=ram_lo.hex", "+ram_hi=ram_hi.hex"]


def check(d, hc):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    want = f"tipo {2 if hc else 1}"
    if want in out and "bien" in out:
        print(f"PASS: SD por software ({'SDHC' if hc else 'SDSC'})")
        return True
    print(f"FAIL: SD por software: {out.strip()!r}")
    return False
