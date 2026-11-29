"""Prueba del generador de SoCs (tools/socgen.py).

gen(dir):
  - las salidas de cada descripción de socs/ están al día (socgen --comprobar);
  - genera el SoC de prueba sim/socs/completo.toml (todos los periféricos) y
    su variante sin depurador sim/socs/sindbg.toml (solo tiene que compilar);
  - ensambla sim/tests_soc/perifericos.s con el mapa generado y lo pone en la
    ROM (perif_lo.hex, perif_hi.hex).
check(dir): la consola dice "bien".
"""
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import mkrom  # noqa: E402
import socgen  # noqa: E402

TEST_SOC = os.path.join(ROOT, "sim", "socs", "completo.toml")
NODBG_SOC = os.path.join(ROOT, "sim", "socs", "sindbg.toml")
PROG = os.path.join(ROOT, "sim", "tests_soc", "perifericos.s")


def sources():
    s = socgen.Soc(TEST_SOC)
    return s.rtl_files() + ["sim/tb/i2c_eeprom.v", "sim/tb/tb_soc_perif.v"]


def gen(d):
    os.makedirs(d, exist_ok=True)
    ok = True
    for t in sorted(glob.glob(os.path.join(ROOT, "socs", "*.toml"))):
        if socgen.main([t, "--comprobar"]) != 0:
            print(f"FAIL: lo generado desde {os.path.relpath(t, ROOT)} no está al día")
            ok = False
    for t in (TEST_SOC, NODBG_SOC):
        if socgen.main([t]) != 0:
            print(f"FAIL: no se genera {os.path.relpath(t, ROOT)}")
            return None
    # La variante sin depurador solo tiene que compilar
    s = socgen.Soc(NODBG_SOC)
    r = subprocess.run(["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-I",
                        os.path.join(ROOT, "rtl", "core"), "-s", s.modulo, "-o",
                        os.path.join(d, "socgen_sindbg.vvp")] +
                       [os.path.join(ROOT, f) for f in s.rtl_files()],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout + r.stderr)
        print("FAIL: el SoC sin depurador no compila")
        ok = False
    import fuente
    data, _ = fuente.leer()
    fuente.escribir_hex(os.path.join(d, "fuente.hex"), data)      # para la VGA
    soc = socgen.Soc(TEST_SOC)
    inc = os.path.dirname(soc.outputs()["asm11"])
    used, _ = mkrom.build(PROG, 0o174000, 512, os.path.join(d, "perif"), [inc])
    print(f"perifericos.s: {used} de 512 palabras en la ROM")
    return [] if ok else None


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() == "bien":
        print("PASS: periféricos en el SoC generado")
        return True
    print(f"FAIL: periféricos en el SoC generado: {out.strip()!r}")
    return False


# ---------------------------------------------------------------------------
# Registros de mapeo (prueba "mapeo"): sim/socs/mapeo.toml con la SRAM serie
MAP_SOC = os.path.join(ROOT, "sim", "socs", "mapeo.toml")
MAP_PROG = os.path.join(ROOT, "sim", "tests_soc", "mapeo.s")


def map_sources():
    return socgen.Soc(MAP_SOC).rtl_files() + ["sim/tb/sram_23aa02m.v", "sim/tb/tb_soc_mapeo.v"]


def map_gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([MAP_SOC]) != 0:
        print("FAIL: no se genera sim/socs/mapeo.toml")
        return None
    inc = os.path.dirname(socgen.Soc(MAP_SOC).outputs()["asm11"])
    used, _ = mkrom.build(MAP_PROG, 0o174000, 512, os.path.join(d, "mapeo"), [inc])
    print(f"mapeo.s: {used} de 512 palabras en la ROM")
    return []


def map_check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() == "bien":
        print("PASS: registros de mapeo")
        return True
    print(f"FAIL: registros de mapeo: {out.strip()!r}")
    return False
