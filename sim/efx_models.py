"""Efinity simulation models for the netlists, with a fix.

Usage:
  python sim/efx_models.py          # creates sim/build/efx_models/ and prints its path

Copies C:\\Efinity\\<version>\\sim_models\\verilog to sim/build/efx_models and
fixes EFX_LUT4: the original model only computes the output when some input
changes (always @(I0..I3) on a reg that starts at 0), so a LUT whose inputs
are 0 from time 0 outputs 0 even if its table says 1. That does not happen in
hardware. In updp11_cache it left the cache stuck after the initial sweep.
The fix also evaluates it once at start.

To simulate a netlist: iverilog -y sim/build/efx_models ...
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
       "   // updp11: evaluate at start\n" + OLD)


def build():
    src = os.path.join(efinity_home(), "sim_models", "verilog")
    shutil.rmtree(OUT, ignore_errors=True)
    shutil.copytree(src, OUT)
    p = os.path.join(OUT, "efx_lut4.v")
    txt = open(p, encoding="utf-8", errors="replace").read()
    if txt.count(OLD) != 1:
        sys.exit("efx_lut4.v has changed: review the fix")
    open(p, "w", encoding="utf-8").write(txt.replace(OLD, NEW))
    return OUT


if __name__ == "__main__":
    print(build().replace("\\", "/"))
