"""Construye el bitstream de una placa con Efinity (flujo completo).

Uso:
  python tools/efx_build.py [xyloni]

Pasos, en boards/<placa>/:
  1. Ensambla el monitor y genera monitor_lo.hex / monitor_hi.hex (ROM), y la
     fuente de la pantalla (fuente.hex, tools/fuente.py).
  2. Crea <proyecto>.peri.xml a partir de <proyecto>.isf (API de Efinity).
  3. Ejecuta efx_run --flow compile (síntesis, colocación y rutado, bitstream).
  4. Resume recursos y tiempos (outflow/).

Busca Efinity en EFINITY_HOME o en la versión más reciente de C:\\Efinity.
"""

import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mkrom  # noqa: E402
from efx_synth import efinity_home, env_for  # noqa: E402

BOARDS = {
    "xyloni": {"project": "updp11_xyloni", "device": "T8F81",
               "rom": ("sw/monitor/xyloni.s", 0o174000, 512, "monitor", ["sw/socs/xyloni"]),
               "fuente": True},
    # Prueba aislada de la SRAM serie (sin CPU): docs/soc.md §6.5
    "xyloni_sramtest": {"project": "sramtest", "device": "T8F81", "rom": None},
}

PERI_SCRIPT = r'''
import os, sys
sys.path.append(os.environ["EFXPT_HOME"] + "/bin")
from api_service.design import DesignAPI
proj, device, outdir, isf = sys.argv[1:5]
design = DesignAPI(True)
design.create(proj, device, outdir)
ok, issues = design.import_design(isf)
if not ok:
    print("ERROR importando", isf)
    for i in issues:
        print("  ", {k: str(v) for k, v in vars(i).items()})
    sys.exit(1)
design.generate(enable_bitstream=False)
design.save()
print("peri.xml generado")
'''


def run(cmd, cwd, env, log):
    with open(log, "w", encoding="utf-8", errors="replace") as f:
        r = subprocess.run(cmd, cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT, text=True)
    return r.returncode


def tail(path, n=40):
    try:
        return "".join(open(path, encoding="utf-8", errors="replace").readlines()[-n:])
    except OSError:
        return ""


def summary(bdir, proj):
    out = os.path.join(bdir, "outflow")
    res = {}
    txt = ""
    for p in [os.path.join(out, proj + ".place.rpt"), os.path.join(out, proj + ".route.rpt"),
              os.path.join(out, proj + ".map.rpt")]:
        if os.path.isfile(p):
            txt += open(p, encoding="utf-8", errors="replace").read()
    for key in ("EFX_LUT4", "EFX_FF", "EFX_ADD", "EFX_RAM_5K", "EFX_DPRAM_5K", "EFX_MULT"):
        m = re.search(rf"^{key}\s*:\s*(\d+)", txt, re.M)
        if m:
            res[key] = int(m.group(1))
    m = re.search(r"Logic Elements.*?(\d+)\s*/\s*(\d+)", txt)
    if m:
        res["LE"] = f"{m.group(1)}/{m.group(2)}"
    timing = os.path.join(out, proj + ".timing.rpt")
    fmax = None
    if os.path.isfile(timing):
        t = open(timing, encoding="utf-8", errors="replace").read()
        # "Setup (Max) Clock Relationship": reloj, reloj, restricción, margen
        m = re.search(r"Setup \(Max\) Clock Relationship.*?^\s*clk\s+clk\s+([\d.]+)\s+(-?[\d.]+)",
                      t, re.S | re.M)
        if m:
            period, slack = float(m.group(1)), float(m.group(2))
            fmax = (1000.0 / period, 1000.0 / (period - slack), slack)
    return res, fmax


def main():
    board = sys.argv[1] if len(sys.argv) > 1 else "xyloni"
    cfg = BOARDS[board]
    proj = cfg["project"]
    bdir = os.path.join(ROOT, "boards", board)
    home = efinity_home()
    env = env_for(home)
    py = home + "/python311/bin/python.exe"

    # 1. ROM
    if cfg["rom"]:
        src, base, words, prefix, inc = cfg["rom"]
        used, _ = mkrom.build(os.path.join(ROOT, src), base, words, os.path.join(bdir, prefix),
                              [os.path.join(ROOT, d) for d in inc])
        print(f"ROM: {src}: {used} de {words} palabras")
    if cfg.get("fuente"):                   # fuente de la pantalla de texto (updp11_vga)
        import fuente
        data, names = fuente.leer()
        fuente.escribir_hex(os.path.join(bdir, "fuente.hex"), data)
        print(f"Fuente: {len(names)} caracteres")

    # 2. peri.xml
    script = os.path.join(bdir, "outflow_peri.py")
    os.makedirs(os.path.join(bdir, "outflow"), exist_ok=True)
    open(script, "w").write(PERI_SCRIPT)
    log = os.path.join(bdir, "outflow", "peri.log")
    rc = run([py, script, proj, cfg["device"], bdir.replace("\\", "/"),
              os.path.join(bdir, proj + ".isf").replace("\\", "/")], bdir, env, log)
    os.remove(script)
    if rc != 0:
        print(f"ERROR creando el peri.xml (ver {log}):\n{tail(log)}")
        return 1
    print("Interfaz: " + proj + ".peri.xml")

    # 3. Compilación
    log = os.path.join(bdir, "outflow", "build.log")
    print("Compilando con Efinity (puede tardar unos minutos)...")
    rc = run([py, home + "/scripts/efx_run.py", proj + ".xml", "--flow", "compile"], bdir, env, log)
    if rc != 0:
        print(f"ERROR en la compilación (ver {log}):\n{tail(log)}")
        return 1

    # 4. Resumen
    res, fmax = summary(bdir, proj)
    print("Recursos:", ", ".join(f"{k}={v}" for k, v in res.items()))
    if fmax:
        estado = "cumple" if fmax[2] >= 0 else "NO cumple"
        print(f"Reloj clk: objetivo {fmax[0]:.2f} MHz, máximo {fmax[1]:.2f} MHz "
              f"(margen {fmax[2]:+.3f} ns, {estado})")
    else:
        print("No encuentro el fmax en outflow/*.timing.rpt")
    for ext in (".bit", ".hex"):
        p = os.path.join(bdir, "outflow", proj + ext)
        if os.path.isfile(p):
            print("Bitstream:", os.path.relpath(p, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
