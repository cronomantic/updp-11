"""Modelos de simulación de Efinity para las netlists, con un arreglo.

Uso:
  python sim/efx_models.py          # crea sim/build/efx_models/ y dice su ruta

Copia C:\\Efinity\\<versión>\\sim_models\\verilog a sim/build/efx_models y
corrige EFX_LUT4: el modelo original solo calcula la salida cuando cambia
alguna entrada (always @(I0..I3) sobre un reg que empieza a 0), así que una LUT
cuyas entradas valen 0 desde el instante 0 da 0 aunque su tabla diga 1. En el
hardware no pasa. En updp11_cache dejaba la caché parada tras el barrido
inicial. El arreglo la evalúa también una vez al empezar.

Para simular una netlist: iverilog -y sim/build/efx_models ...
"""
import os
import shutil
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
from efx_synth import efinity_home  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "sim", "build", "efx_models")

OLD = "   always @(I0_net or I1_net or I2_net or I3_net) begin"
NEW = ("   initial #0 lut = get_lut_value(3, {I3_net, I2_net, I1_net, I0_net});"
       "   // updp11: evaluar al empezar\n" + OLD)


def build():
    src = os.path.join(efinity_home(), "sim_models", "verilog")
    shutil.rmtree(OUT, ignore_errors=True)
    shutil.copytree(src, OUT)
    p = os.path.join(OUT, "efx_lut4.v")
    txt = open(p, encoding="utf-8", errors="replace").read()
    if txt.count(OLD) != 1:
        sys.exit("efx_lut4.v ha cambiado: revisar el arreglo")
    open(p, "w", encoding="utf-8").write(txt.replace(OLD, NEW))
    return OUT


if __name__ == "__main__":
    print(build().replace("\\", "/"))
