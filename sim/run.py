"""Ejecutor de pruebas del uPDP-11 (Icarus Verilog).

Uso:
  python sim/run.py            # todas
  python sim/run.py alu        # solo las indicadas
"""
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SIM = os.path.join(ROOT, "sim")
BUILD = os.path.join(SIM, "build")
CORE = os.path.join(ROOT, "rtl", "core")
# Prueba por prefijo: "wb" ejecuta wb_arb2_1, wb_arb2_2...

sys.path.insert(0, SIM)


def prep_alu():
    import gen_alu_vectors
    path = os.path.join(BUILD, "alu_vectors.hex")
    gen_alu_vectors.main(path)
    return ["+vectors=" + path.replace("\\", "/")]


def prep_eis():
    import eis_check
    path = os.path.join(BUILD, "eis_vectors.txt")
    eis_check.gen(path)
    return [f"+vectors={path}"]


def prep_core_dbg():
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import asm11
    a = asm11.Assembler()
    a.run(open(os.path.join(ROOT, "sim", "tests_dbg", "core_dbg.s"), encoding="utf-8").read())
    path = os.path.join(BUILD, "core_dbg.hex")
    with open(path, "w") as f:
        for addr, w in sorted(a.words.items()):
            f.write(f"@{addr >> 1:x} {w:04x}\n")
    return ["+prog=" + path.replace("\\", "/")]


def prep_decode(eis=True):
    import decode_check
    decode_check.EIS = eis
    cases = os.path.join(BUILD, "decode_cases.hex")
    decode_check.gen(cases)
    dump = os.path.join(BUILD, "decode_dump.txt")
    return ["+cases=" + cases.replace("\\", "/"), "+dump=" + dump.replace("\\", "/")]


def post_decode():
    import decode_check
    return decode_check.check(os.path.join(BUILD, "decode_dump.txt"))


def prep_decode_noeis():
    return prep_decode(eis=False)


def prep_core():
    import core_check
    d = os.path.join(BUILD, "core")
    core_check.gen(d)
    return ["+dir=" + d.replace("\\", "/"), f"+n={core_check.N_PROGS}"]


def post_core():
    import core_check
    return core_check.check(os.path.join(BUILD, "core"))


def prep_directed():
    import directed_check
    d = os.path.join(BUILD, "directed")
    directed_check.gen(d)
    return ["+dir=" + d.replace("\\", "/"), f"+n={len(directed_check.tests())}", "+devices=1"]


def post_directed():
    import directed_check
    return directed_check.check(os.path.join(BUILD, "directed"))


def prep_soc():
    import soc_check
    soc_check.gen(BUILD)                # ROM y órdenes, en el directorio de vvp
    return []


def post_soc():
    import soc_check
    return soc_check.check(BUILD)


SOC_SRC = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
           "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v",
           "rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v",
           "rtl/soc/updp11_wb_dec.v", "rtl/soc/updp11_wb_ram.v", "rtl/soc/updp11_intc.v",
           "rtl/periph/updp11_uart.v", "rtl/periph/updp11_dl11.v", "rtl/periph/updp11_kw11l.v",
           "rtl/periph/updp11_swr.v",
           "rtl/soc/updp11_dbg.v", "rtl/soc/updp11_cache.v", "rtl/periph/updp11_sqi.v",
           "sim/tb/sram_23aa02m.v", "rtl/soc/updp11_soc_pdp11.v", "sim/tb/tb_soc_pdp11.v"]

def prep_soc_dbg():
    import dbg_check
    import soc_check
    soc_check.gen(BUILD)                # ROM del monitor
    dbg_check.gen(os.path.join(BUILD, "dbg_input.txt"))
    return []


def post_soc_dbg():
    import dbg_check
    return dbg_check.check(os.path.join(BUILD, "dbg_output.txt"))


def prep_diag():
    import diag_check
    return diag_check.gen(os.path.join(BUILD, "diag"))


def post_diag():
    import diag_check
    return diag_check.check(os.path.join(BUILD, "diag"))


def prep_c():
    import c_check
    return c_check.gen(os.path.join(BUILD, "c"))


def post_c():
    import c_check
    return c_check.check(os.path.join(BUILD, "c"))


def prep_intr():
    import intr_check
    return intr_check.gen(BUILD)


def post_intr():
    import intr_check
    return intr_check.check(BUILD)


def prep_socgen():
    import socgen_check
    return socgen_check.gen(BUILD)


def post_socgen():
    import socgen_check
    return socgen_check.check(BUILD)


def prep_sd():
    import sd_check
    return sd_check.gen(BUILD)


def post_sd_hc():
    import sd_check
    return sd_check.check(BUILD, True)


def post_sd_sc():
    import sd_check
    return sd_check.check(BUILD, False)


def prep_flash():
    import flash_check
    return flash_check.gen(BUILD)


def post_flash():
    import flash_check
    return flash_check.check(BUILD)


def prep_firmware():
    import firmware_check
    return firmware_check.gen(BUILD)


def post_firmware():
    import firmware_check
    return firmware_check.check(BUILD)


def prep_mapeo():
    import socgen_check
    return socgen_check.map_gen(BUILD)


def post_mapeo():
    import socgen_check
    return socgen_check.map_check(BUILD)


def prep_vga():
    import vga_check
    return vga_check.gen(BUILD)


def post_vga():
    import vga_check
    return vga_check.check(BUILD)


def post_basic():
    import basic_check
    return basic_check.check()


def post_cargar():
    import load_check
    return load_check.check()


CORE_SRC = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
            "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v",
            "sim/tb/tb_updp11_core.v"]

CORE_U_SRC = CORE_SRC[:-1] + ["rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v",
                               "sim/tb/tb_updp11_core.v"]

DECODE = ["rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "sim/tb/tb_updp11_decode.v"]
ARB = ["rtl/core/updp11_wb_arb2.v", "sim/tb/tb_updp11_wb_arb2.v"]
ARB_TOP = "tb_updp11_wb_arb2"
FETCH = ["rtl/core/updp11_fetch.v", "sim/tb/tb_updp11_fetch.v"]
FETCH_TOP = "tb_updp11_fetch"
DEC = ["rtl/soc/updp11_wb_dec.v", "sim/tb/tb_updp11_wb_dec.v"]
DEC_TOP = "tb_updp11_wb_dec"
SQI = ["rtl/periph/updp11_sqi.v", "sim/tb/sram_23aa02m.v", "sim/tb/tb_updp11_sqi.v"]
CACHE = ["rtl/soc/updp11_cache.v", "rtl/periph/updp11_sqi.v", "sim/tb/sram_23aa02m.v",
         "sim/tb/tb_updp11_cache.v"]
SDSPI = ["rtl/periph/updp11_sdspi.v", "sim/tb/sdcard_model.v", "sim/tb/tb_updp11_sdspi.v"]
EIS = ["rtl/core/updp11_eis.v", "sim/tb/tb_updp11_eis.v"]
EIS_TOP = "tb_updp11_eis"

# nombre -> (top, fuentes, preparación opcional, argumentos extra de iverilog)
TESTS = {
    "alu": ("tb_alu", ["rtl/core/updp11_alu.v", "sim/tb/tb_alu.v"], prep_alu, []),
    "regfile": ("tb_regfile", ["rtl/core/updp11_regfile.v", "sim/tb/tb_regfile.v"], None, []),
    "wb_arb2_1": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=1"]),
    "wb_arb2_2": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=2"]),
    "wb_arb2_4": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=4"]),
    "fetch_2_4": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=2", f"-P{FETCH_TOP}.QDEPTH=4"]),
    "fetch_1_4": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=1", f"-P{FETCH_TOP}.QDEPTH=4"]),
    "fetch_2_3": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=2", f"-P{FETCH_TOP}.QDEPTH=3"]),
    "eis_hw_r2_iter": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=1", f"-P{EIS_TOP}.DIV_BITS=1",
                                                f"-P{EIS_TOP}.SHIFT_BARREL=0"]),
    "eis_it_r4_barrel": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=0", f"-P{EIS_TOP}.DIV_BITS=2",
                                                  f"-P{EIS_TOP}.SHIFT_BARREL=1"]),
    "eis_hw_r4_barrel": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=1", f"-P{EIS_TOP}.DIV_BITS=2",
                                                  f"-P{EIS_TOP}.SHIFT_BARREL=1"]),
    "core_dbg": ("tb_updp11_core_dbg", CORE_U_SRC[:-1] + ["sim/tb/tb_updp11_core_dbg.v"],
                 prep_core_dbg, []),
    "sqi_h1": ("tb_updp11_sqi", SQI, None, ["-Ptb_updp11_sqi.HALF=1"]),
    "sqi_h2": ("tb_updp11_sqi", SQI, None, ["-Ptb_updp11_sqi.HALF=2"]),
    "cache_h1": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.HALF=1"]),
    "cache_h2": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.HALF=2"]),
    "cache_1k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=1"]),
    "cache_2k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=2"]),
    "cache_32k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=32"]),
    "cache_18": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.PAW=18"]),
    # Controlador SPI de tarjeta SD (bloque aparte, aún no está en el SoC)
    # Periféricos genéricos (fase 8)
    "gpio_8": ("tb_updp11_gpio", ["rtl/periph/updp11_gpio.v", "sim/tb/tb_updp11_gpio.v"], None,
               ["-Ptb_updp11_gpio.W=8"]),
    "gpio_16": ("tb_updp11_gpio", ["rtl/periph/updp11_gpio.v", "sim/tb/tb_updp11_gpio.v"], None,
                ["-Ptb_updp11_gpio.W=16"]),
    "timer": ("tb_updp11_timer", ["rtl/periph/updp11_timer.v", "sim/tb/tb_updp11_timer.v"], None, []),
    "spi_1": ("tb_updp11_spi", ["rtl/periph/updp11_spi.v", "sim/tb/tb_updp11_spi.v"], None,
              ["-Ptb_updp11_spi.NCS=1"]),
    "spi_4": ("tb_updp11_spi", ["rtl/periph/updp11_spi.v", "sim/tb/tb_updp11_spi.v"], None,
              ["-Ptb_updp11_spi.NCS=4"]),
    "i2c": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None, []),
    "i2c_div0": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None,
                 ["-Ptb_updp11_i2c.DIV=0"]),
    "i2c_stretch": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None,
                    ["-Ptb_updp11_i2c.STRETCH=2000"]),
    "vga": ("tb_updp11_vga", ["rtl/periph/updp11_vga.v", "sim/tb/tb_updp11_vga.v"], prep_vga, [],
            post_vga),
    "sound": ("tb_updp11_sound", ["rtl/periph/updp11_sound.v", "sim/tb/tb_updp11_sound.v"], None, []),
    "ps2": ("tb_updp11_ps2", ["rtl/periph/updp11_ps2.v", "sim/tb/tb_updp11_ps2.v"], None, []),
    "sdspi_hc": ("tb_updp11_sdspi", SDSPI, None, ["-Ptb_updp11_sdspi.HC=1"]),
    "sdspi_sc": ("tb_updp11_sdspi", SDSPI, None, ["-Ptb_updp11_sdspi.HC=0"]),
    "wb_dec_var": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=1"]),
    "wb_dec_fixed": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=0"]),
    "wb_dec_allvar": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=1", f"-P{DEC_TOP}.VAR_ALL=1"]),
    # Con comprobación posterior en Python
    "decode": ("tb_updp11_decode", DECODE, prep_decode, [], post_decode),
    "decode_noeis": ("tb_updp11_decode", DECODE, prep_decode_noeis, ["-Ptb_updp11_decode.HAS_EIS=0"],
                     post_decode),
    "core": ("tb_updp11_core", CORE_SRC, prep_core, [], post_core),
    "core_fast": ("tb_updp11_core", CORE_SRC, prep_core, ["-Ptb_updp11_core.FAST=1"], post_core),
    "directed": ("tb_updp11_core", CORE_SRC, prep_directed, [], post_directed),
    "directed_fast": ("tb_updp11_core", CORE_SRC, prep_directed, ["-Ptb_updp11_core.FAST=1"],
                      post_directed),
    "soc": ("tb_soc_pdp11", SOC_SRC, prep_soc, [], post_soc),
    # Diagnósticos propios (tools/diag.py) en el core, en lockstep con el modelo
    "diag": ("tb_updp11_core", CORE_U_SRC, prep_diag,
             ["-DUNIFIED", "-Ptb_updp11_core.FAST=1", "-Ptb_updp11_core.MAX_CYC=3000000"], post_diag),
    "diag_irq": ("tb_soc_pdp11", SOC_SRC, prep_intr, [], post_intr),
    # Programas en C (GCC pdp11-aout, tools/cc.py) en el modelo y en el core, con y sin EIS
    "gcc": ("tb_updp11_core", CORE_U_SRC, prep_c,
            ["-DUNIFIED", "-Ptb_updp11_core.FAST=1", "-Ptb_updp11_core.MAX_CYC=2000000"], post_c),
    "soc_dbg": ("tb_soc_dbg", SOC_SRC[:-1] + ["sim/tb/tb_soc_dbg.v"], prep_soc_dbg, [], post_soc_dbg),
    # SoC con la RAM en la SRAM serie (modelo de la 23AA02M) y la caché
    "soc_sram": ("tb_soc_pdp11", SOC_SRC, prep_soc, ["-Ptb_soc_pdp11.HAS_SRAM=1"], post_soc),
    "soc_dbg_sram": ("tb_soc_dbg", SOC_SRC[:-1] + ["sim/tb/tb_soc_dbg.v"], prep_soc_dbg,
                     ["-Ptb_soc_dbg.HAS_SRAM=1"], post_soc_dbg),
    # La misma con una caché de 1 KB (más fallos)
    "soc_sram_1k": ("tb_soc_pdp11", SOC_SRC, prep_soc,
                    ["-Ptb_soc_pdp11.HAS_SRAM=1", "-Ptb_soc_pdp11.CACHE_KB=1"], post_soc),
    # Generador de SoCs: lo generado está al día y un SoC con todos los periféricos
    # (sim/socs/full.toml) pasa sim/tests_soc/peripherals.s
    "socgen": ("tb_soc_perif", None, prep_socgen, [], post_socgen),
    # Registros de mapeo (updp11_map) con la SRAM serie: 18 bits, 248 KB de RAM
    "mapping": ("tb_soc_mapping", "mapping", prep_mapeo, [], post_mapeo),
    # SD por software (sw/c/lib/sd.c) por el SPI de un SoC generado (necesita la toolchain de C)
    "sd_hc": ("tb_soc_sd", "sd", prep_sd, ["-Ptb_soc_sd.HC=1"], post_sd_hc),
    "sd_sc": ("tb_soc_sd", "sd", prep_sd, ["-Ptb_soc_sd.HC=0"], post_sd_sc),
    # Arranque de la Xyloni desde la flash de configuración (ROM sw/monitor/xyloni.s)
    "flash": ("tb_soc_flash", "flash", prep_flash, [], post_flash),
    # Firmware de la Xyloni (sw/firmware/): consola en la pantalla y el teclado
    "firmware": ("tb_firmware", "firmware", prep_firmware, [], post_firmware),
    # Solo Python: tools/load.py contra el monitor en el modelo ISA
    "load": (None, [], None, [], post_cargar),
    # Solo Python: el BASIC del firmware en el modelo de la Xyloni (sim/xyloni_model.py)
    "basic": (None, [], None, [], post_basic),
    # Mismas pruebas con updp11_core_unified (un solo puerto de bus)
    "unified_core": ("tb_updp11_core", CORE_U_SRC, prep_core, ["-DUNIFIED"], post_core),
    "unified_core_fast": ("tb_updp11_core", CORE_U_SRC, prep_core,
                          ["-DUNIFIED", "-Ptb_updp11_core.FAST=1"], post_core),
    "unified_directed": ("tb_updp11_core", CORE_U_SRC, prep_directed, ["-DUNIFIED"], post_directed),
    "unified_directed_fast": ("tb_updp11_core", CORE_U_SRC, prep_directed,
                              ["-DUNIFIED", "-Ptb_updp11_core.FAST=1"], post_directed),
}

# Pruebas locales no publicadas: private/tests.py (ignorado por git) puede
# definir tests(entorno) -> {nombre: (top, fuentes, preparación, argumentos, comprobación)},
# con este módulo como entorno (BUILD, CORE_U_SRC...).
_LOCAL = os.path.join(ROOT, "private", "tests.py")
if os.path.isfile(_LOCAL):
    import importlib.util
    _spec = importlib.util.spec_from_file_location("pruebas_locales", _LOCAL)
    _mod = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(_mod)
    TESTS.update(_mod.tests(sys.modules[__name__]))


def run(name):
    top, srcs, prep, extra = TESTS[name][:4]
    post = TESTS[name][4] if len(TESTS[name]) > 4 else None
    os.makedirs(BUILD, exist_ok=True)
    if top is None:                     # prueba solo en Python
        return post()
    # La preparación va antes de compilar: puede generar fuentes (socgen)
    args = prep() if prep else []
    if args is None:
        return False
    out = os.path.join(BUILD, name + ".vvp")
    cmd = ["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-DSIMULATION",
           "-I", CORE, "-s", top, "-o", out] + extra
    if srcs is None:                    # fuentes de un SoC generado en la preparación
        import socgen_check
        srcs = socgen_check.sources()
    elif srcs == "mapping":
        import socgen_check
        srcs = socgen_check.map_sources()
    elif srcs == "sd":
        import sd_check
        srcs = sd_check.sources()
    elif srcs == "flash":
        import flash_check
        srcs = flash_check.sources()
    elif srcs == "firmware":
        import firmware_check
        srcs = firmware_check.sources()
    cmd += [os.path.join(ROOT, s) for s in srcs]
    comp = subprocess.run(cmd, capture_output=True, text=True)
    if comp.returncode != 0:
        print(comp.stdout + comp.stderr)
        return False
    if comp.stderr.strip():
        print(comp.stderr.strip())
    res = subprocess.run(["vvp", "-n", out] + args, capture_output=True, text=True, cwd=BUILD)
    text = res.stdout.strip()
    print(text)
    if "FAIL" in text:
        return False
    if post:
        return post()
    return "PASS" in text


# Pruebas que necesitan la toolchain de C (opcional, docs/c.md): sin ella se omiten
NEEDS_CC = {"gcc", "sd_hc", "sd_sc"}
_cc_ok = None


def cc_available():
    global _cc_ok
    if _cc_ok is None:
        sys.path.insert(0, os.path.join(ROOT, "tools"))
        import cc
        _cc_ok = cc.available()
    return _cc_ok


# Pruebas largas primero, para repartir mejor el trabajo en paralelo
SLOW = ["diag", "gcc", "firmware", "maindec", "unified_core", "core", "unified_directed",
        "directed", "flash", "soc_sram_1k", "soc_sram", "soc_dbg_sram", "sd_hc", "sd_sc",
        "socgen", "mapping", "diag_irq", "basic"]


def run_parallel(names, jobs):
    """Cada prueba en su propio proceso y directorio (sim/build/j/<prueba>)."""
    import subprocess
    import time
    from concurrent.futures import ThreadPoolExecutor, as_completed

    def child(n):
        t0 = time.time()
        d = os.path.join(BUILD, "j", n)
        p = subprocess.run([sys.executable, os.path.abspath(__file__), "--build", d, n],
                           capture_output=True, text=True, cwd=ROOT)
        out = p.stdout + p.stderr
        ok = None if f"OMITE {n}" in out else p.returncode == 0
        return n, ok, out, time.time() - t0

    order = [n for n in SLOW if n in names] + [n for n in names if n not in SLOW]
    results, times = {}, {}
    print(f"{len(order)} pruebas, {jobs} a la vez")
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        futs = [ex.submit(child, n) for n in order]
        for f in as_completed(futs):
            n, ok, out, dt = f.result()
            results[n], times[n] = ok, dt
            body = out.split("\n\n" + ("OMITE" if ok is None else "OK  " if ok else "FALLA"))[0]
            print(body.rstrip())
            print(f"-- {n}: {'OMITE' if ok is None else 'OK' if ok else 'FALLA'} ({dt:.0f} s)",
                  flush=True)
    print()
    for n in names:
        ok = results[n]
        print(f"{'OMITE' if ok is None else 'OK  ' if ok else 'FALLA'} {n} ({times[n]:.0f} s)")
    return 0 if all(ok is not False for ok in results.values()) else 1


def main():
    """run.py [-j N] [prueba...]: sin -j, una prueba por núcleo a la vez (-j 1, en serie)."""
    global BUILD
    args = sys.argv[1:]
    jobs = os.cpu_count() or 1
    if args[:1] == ["--build"]:             # proceso hijo de run_parallel
        BUILD = os.path.abspath(args[1])
        args = args[2:]
        jobs = 1
    if args and args[0].startswith("-j"):
        if args[0] == "-j":
            jobs, args = int(args[1]), args[2:]
        else:
            jobs, args = int(args[0][2:]), args[1:]
    names = []
    for arg in args or list(TESTS):
        match = [t for t in TESTS if t == arg or t.startswith(arg)]
        if not match:
            print(f"Prueba desconocida: {arg} (hay: {', '.join(TESTS)})")
            return 2
        names += [m for m in match if m not in names]
    if jobs > 1 and len(names) > 1:
        return run_parallel(names, jobs)
    results = {}
    for n in names:
        print(f"== {n}", flush=True)
        if n in NEEDS_CC and not cc_available():
            print("sin la toolchain de C (opcional; docs/c.md §2): se omite")
            results[n] = None
            continue
        results[n] = run(n)
    print()
    for n, ok in results.items():
        print(f"{'OMITE' if ok is None else 'OK  ' if ok else 'FALLA'} {n}")
    return 0 if all(ok is not False for ok in results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
