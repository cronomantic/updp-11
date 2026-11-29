"""Build a board's bitstream with Efinity (full flow).

Usage:
  python tools/efx_build.py [xyloni]

Steps, in boards/<board>/:
  1. Assemble the monitor and generate monitor_lo.hex / monitor_hi.hex (ROM),
     and the screen font (font.hex, tools/font.py).
  2. Create <project>.peri.xml from <project>.isf (Efinity API).
  3. Run efx_run --flow compile (synthesis, place and route, bitstream).
  4. Summarise resources and timing (outflow/).

Looks for Efinity in EFINITY_HOME or in the most recent version in C:\\Efinity.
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
               "font": True},
    # Standalone serial SRAM test (no CPU): docs/soc.md §6.5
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
    print("ERROR importing", isf)
    for i in issues:
        print("  ", {k: str(v) for k, v in vars(i).items()})
    sys.exit(1)
design.generate(enable_bitstream=False)
design.save()
print("peri.xml generated")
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
        # "Setup (Max) Clock Relationship": clock, clock, constraint, slack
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
        print(f"ROM: {src}: {used} of {words} words")
    if cfg.get("font"):                   # text screen font (updp11_vga)
        import font
        data, names = font.read()
        font.write_hex(os.path.join(bdir, "font.hex"), data)
        print(f"Font: {len(names)} characters")

    # 2. peri.xml
    script = os.path.join(bdir, "outflow_peri.py")
    os.makedirs(os.path.join(bdir, "outflow"), exist_ok=True)
    open(script, "w").write(PERI_SCRIPT)
    log = os.path.join(bdir, "outflow", "peri.log")
    rc = run([py, script, proj, cfg["device"], bdir.replace("\\", "/"),
              os.path.join(bdir, proj + ".isf").replace("\\", "/")], bdir, env, log)
    os.remove(script)
    if rc != 0:
        print(f"ERROR creating the peri.xml (see {log}):\n{tail(log)}")
        return 1
    print("Interface: " + proj + ".peri.xml")

    # 3. Compilation
    log = os.path.join(bdir, "outflow", "build.log")
    print("Compiling with Efinity (this may take a few minutes)...")
    rc = run([py, home + "/scripts/efx_run.py", proj + ".xml", "--flow", "compile"], bdir, env, log)
    if rc != 0:
        print(f"ERROR in the compilation (see {log}):\n{tail(log)}")
        return 1

    # 4. Summary
    res, fmax = summary(bdir, proj)
    print("Resources:", ", ".join(f"{k}={v}" for k, v in res.items()))
    if fmax:
        state = "met" if fmax[2] >= 0 else "NOT met"
        print(f"Clock clk: target {fmax[0]:.2f} MHz, maximum {fmax[1]:.2f} MHz "
              f"(slack {fmax[2]:+.3f} ns, {state})")
    else:
        print("fmax not found in outflow/*.timing.rpt")
    for ext in (".bit", ".hex"):
        p = os.path.join(bdir, "outflow", proj + ext)
        if os.path.isfile(p):
            print("Bitstream:", os.path.relpath(p, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
