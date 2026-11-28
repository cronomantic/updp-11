"""Síntesis por bloques con Efinity (solo la etapa de mapeo) para medir recursos.

Uso:
  python tools/efx_synth.py              # todos los bloques
  python tools/efx_synth.py alu decode   # solo esos

Busca Efinity en EFINITY_HOME o, si no está definida, la versión más reciente
de C:\\Efinity\\<versión>. Los resultados quedan en sim/build/efx/<bloque>/.
El dispositivo es el de la Xyloni: Trion T8F81 (grado C2).
"""
import glob
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CORE = os.path.join(ROOT, "rtl", "core")
OUT = os.path.join(ROOT, "sim", "build", "efx")

FAMILY = "Trion"
DEVICE = "T8F81"
DEVICE_LES = 7384

# bloque -> (módulo top, ficheros)
BLOCKS = {
    "alu":     ("updp11_alu",     ["rtl/core/updp11_alu.v"]),
    "regfile": ("updp11_regfile", ["rtl/core/updp11_regfile.v"]),
    "wb_arb2": ("updp11_wb_arb2", ["rtl/core/updp11_wb_arb2.v"]),
    "fetch":   ("updp11_fetch",   ["rtl/core/updp11_fetch.v"]),
    "ea":      ("updp11_ea",      ["rtl/core/updp11_ea.v"]),
    "decode":  ("updp11_decode",  ["rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v"]),
    "core":    ("updp11_core",    ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v",
                                   "rtl/core/updp11_fetch.v", "rtl/core/updp11_ea.v",
                                   "rtl/core/updp11_decode.v", "rtl/core/updp11_core.v"]),
    "core_unified": ("updp11_core_unified",
                     ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v",
                      "rtl/core/updp11_fetch.v", "rtl/core/updp11_ea.v",
                      "rtl/core/updp11_decode.v", "rtl/core/updp11_core.v",
                      "rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v"]),
}


def efinity_home():
    h = os.environ.get("EFINITY_HOME")
    if h and os.path.isdir(h):
        return h.replace("\\", "/")
    cands = sorted(glob.glob(r"C:\Efinity\*"))
    cands = [c for c in cands if os.path.isfile(os.path.join(c, "bin", "efx_map.exe"))]
    if not cands:
        sys.exit("No se encuentra Efinity: define EFINITY_HOME")
    return cands[-1].replace("\\", "/")


def env_for(home):
    env = dict(os.environ)
    env.update({
        "EFINITY_HOME": home,
        "EFXPT_HOME": home + "/pt",
        "EFXPGM_HOME": home + "/pgm",
        "EFXDBG_HOME": home + "/debugger",
        "EFXIPM_HOME": home + "/ipm",
        "PYTHONHOME": home + "/python311",
        "QT_PLUGIN_PATH": home + "/python311",
        "EFXSVF_HOME": home + "/debugger/svf_player",
        "EFXSERDESDBG_HOME": home + "/debugger/serdes_debug_tool",
        "EFINITY_USER_DIR_INI": (os.environ.get("LOCALAPPDATA", "") + "/efinity/user_dir.ini").replace("\\", "/"),
        "QT_QPA_PLATFORM_PLUGIN_PATH": home + "/python311/platforms",
    })
    env["PATH"] = os.pathsep.join([home + "/python311/bin", home + "/bin", home + "/pgm/bin",
                                   home + "/scripts", env.get("PATH", "")])
    return env


def parse_report(path):
    txt = open(path, encoding="utf-8", errors="replace").read()
    res = {}
    for key in ("EFX_LUT4", "EFX_FF", "EFX_ADD", "EFX_RAM_5K", "EFX_MULT"):
        m = re.search(rf"^{key}\s*:\s*(\d+)", txt, re.M)
        res[key] = int(m.group(1)) if m else 0
    return res


def synth(name, home):
    top, files = BLOCKS[name]
    wd = os.path.join(OUT, name)
    shutil.rmtree(wd, ignore_errors=True)
    os.makedirs(os.path.join(wd, "outflow"))
    cmd = [home + "/python311/bin/python.exe", home + "/scripts/efx_run_map.py", top,
           "--family", FAMILY, "--device", DEVICE, "--opt", "I=" + CORE.replace("\\", "/")]
    for f in files:
        cmd += ["-v", os.path.join(ROOT, f).replace("\\", "/")]
    r = subprocess.run(cmd, cwd=wd, env=env_for(home), capture_output=True, text=True)
    rpt = os.path.join(wd, "outflow", top + ".map.rpt")
    if r.returncode != 0 or not os.path.isfile(rpt):
        log = os.path.join(wd, "outflow", top + ".err.log")
        err = open(log, errors="replace").read() if os.path.isfile(log) else r.stdout[-2000:]
        print(f"{name}: ERROR de síntesis\n{err}")
        return None
    return parse_report(rpt)


def main():
    names = sys.argv[1:] or list(BLOCKS)
    home = efinity_home()
    print(f"Efinity: {home}  dispositivo: {FAMILY} {DEVICE} ({DEVICE_LES} LEs)\n")
    print(f"{'bloque':10} {'LUT4':>6} {'ADD':>5} {'FF':>5} {'RAM5K':>6} {'MULT':>5}")
    tot = {}
    for n in names:
        if n not in BLOCKS:
            sys.exit(f"Bloque desconocido: {n} (hay: {', '.join(BLOCKS)})")
        res = synth(n, home)
        if res is None:
            continue
        print(f"{n:10} {res['EFX_LUT4']:6} {res['EFX_ADD']:5} {res['EFX_FF']:5} "
              f"{res['EFX_RAM_5K']:6} {res['EFX_MULT']:5}")
        for k, v in res.items():
            tot[k] = tot.get(k, 0) + v
    if len(names) > 1 and tot and not any(n.startswith("core") for n in names):
        print(f"{'TOTAL':10} {tot['EFX_LUT4']:6} {tot['EFX_ADD']:5} {tot['EFX_FF']:5} "
              f"{tot['EFX_RAM_5K']:6} {tot['EFX_MULT']:5}")


if __name__ == "__main__":
    main()
