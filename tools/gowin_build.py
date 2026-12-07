"""Build a board's bitstream with the Gowin IDE (gw_sh, full flow).

Usage:
  python tools/gowin_build.py [tang9k | tang20k | primer20k | primer20k_ddr3test] [--s2]

Steps, in boards/<board>/:
  1. Assemble the ROM (monitor_lo.hex / monitor_hi.hex) with the SoC's symbols,
     and the screen font (font.hex, tools/font.py).
  2. Write build/: the macros (defines.v: GOWIN, for the I/O primitives), the
     pins (the .cst; with --s2, button S2 too) and the gw_sh script.
  3. Run gw_sh: synthesis, place and route, bitstream (impl/pnr/<project>.fs),
     from an empty impl/. Before 1.9.12.04 (1.9.12.01, 1.9.11.03) the synthesis
     now and then hangs in its inference step with this design: if the log
     stops growing for 5 minutes, it is stopped and run again (3 attempts).
  4. Summarise resources and timing.
primer20k_ddr3test is the DDR3 controller of rtl/ddr3 on the Tang Primer 20K, on its
own (boards/primer20k_ddr3test): no SoC, so no ROM nor font.

--s2 (Tang Nano 9K): button S2 (pin 4) as gpio0[4], the button the ROM looks at
to stay in the monitor. The pin is JTAGSEL_N: as a regular IO (use_jtag_as_gpio),
JTAG only works if S2 is held at power-up (docs/tang9k.md). On the Tang Nano 20K
S2 is always gpio0[4] (pin 87, MODE1: regular IO once configured).

Looks for the Gowin IDE in GOWIN_HOME or in the most recent version in C:\\Gowin
(1.9.12.04 or later: see step 3).
Load the bitstream with openFPGALoader -b tangnano9k [-f] boards/tang9k/impl/pnr/updp11_tang9k.fs
(-b tangnano20k and boards/tang20k/... for the Tang Nano 20K, -b tangprimer20k
and boards/primer20k/... for the Tang Primer 20K), or with the Gowin programmer:
programmer_cli --device GW2A-18C --run 2 --fsFile <the .fs> (2: into the SRAM).
"""

import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mkrom  # noqa: E402
import socgen  # noqa: E402


BOARDS = {
    "tang9k": {"project": "updp11_tang9k", "part": "GW1NR-LV9QN88PC6/I5", "device": "GW1NR-9C",
               "soc": "socs/tang9k.toml",
               "rom": ("sw/monitor/xyloni.s", 0o174000, 512, "monitor", ["sw/socs/tang9k"]),
               "rtl": ["rtl/periph/updp11_psram_phy.v", "rtl/periph/updp11_hdmi_out.v"],
               "s2": True},
    "tang20k": {"project": "updp11_tang20k", "part": "GW2AR-LV18QN88C8/I7", "device": "GW2AR-18C",
                "soc": "socs/tang20k.toml",
                "rom": ("sw/monitor/xyloni.s", 0o174000, 512, "monitor", ["sw/socs/tang20k"]),
                "rtl": ["rtl/periph/updp11_hdmi_out.v", "rtl/periph/updp11_i2s_out.v"],
                # the buttons are on MODE0/MODE1
                "options": ["set_option -use_mode_as_gpio 1"]},
    "primer20k": {"project": "updp11_primer20k", "part": "GW2A-LV18PG256C8/I7",
                  "device": "GW2A-18C",
                  "soc": "socs/primer20k.toml",
                  "rom": ("sw/monitor/xyloni.s", 0o174000, 512, "monitor", ["sw/socs/primer20k"]),
                  "rtl": ["rtl/periph/updp11_hdmi_out.v", "rtl/periph/updp11_i2s_out.v",
                          "rtl/ddr3/ddr3_afifo.v", "rtl/ddr3/ddr3_ctrl.v",
                          "rtl/ddr3/ddr3_gw2a_phy.v", "rtl/ddr3/ddr3_gw2a.v",
                          "rtl/usb/ulpi_kbd_host.v", "rtl/usb/usbkbd_rom.v"]},
    # the DDR3 controller (rtl/ddr3) tested on its own: no SoC, no ROM
    "primer20k_ddr3test": {"project": "ddr3test", "part": "GW2A-LV18PG256C8/I7",
                           "device": "GW2A-18C",
                           "rtl": ["rtl/ddr3/ddr3_afifo.v", "rtl/ddr3/ddr3_ctrl.v",
                                   "rtl/ddr3/ddr3_gw2a_phy.v", "rtl/ddr3/ddr3_gw2a.v",
                                   "rtl/periph/updp11_uart.v"]},
}


def gowin_home():
    h = os.environ.get("GOWIN_HOME")
    if h:
        return h
    def version(p):                     # Gowin_V1.9.12.04_x64 -> (1, 9, 12, 4)
        m = re.search(r"Gowin_V(\d+(?:\.\d+)*)", p)
        return tuple(int(x) for x in m.group(1).split(".")) if m else ()
    c = sorted(glob.glob(r"C:\Gowin\Gowin_V*\IDE\bin\gw_sh.exe") +
               glob.glob(r"C:\Gowin\Gowin_V*\*\IDE\bin\gw_sh.exe"), key=version)
    if not c:
        sys.exit("gowin_build: the Gowin IDE is not in C:\\Gowin (or set GOWIN_HOME to its IDE folder)")
    return os.path.dirname(os.path.dirname(c[-1]))


def fwd(p):
    return os.path.abspath(p).replace("\\", "/")


def tail(path, n=40):
    try:
        return "".join(open(path, encoding="utf-8", errors="replace").readlines()[-n:])
    except OSError:
        return ""


def summary(bdir, proj):
    pnr = os.path.join(bdir, "impl", "pnr")
    res = []
    rpt = os.path.join(pnr, proj + ".rpt.txt")
    if os.path.isfile(rpt):
        t = open(rpt, encoding="utf-8", errors="replace").read()
        for key in ("Logic", "Register", "BSRAM", "PLL", "DSP", "I/O Port", "CLKDIV"):
            m = re.search(rf"^\s*{re.escape(key)}[^|\n]*\|\s*([\d/]+)\s*\|?\s*(\d+%)?", t, re.M)
            if m:
                res.append(f"{key} {m.group(1)}" + (f" ({m.group(2)})" if m.group(2) else ""))
    timing, viol = [], {}
    p = os.path.join(pnr, proj + ".tr")
    if os.path.isfile(p):
        t = open(p, encoding="utf-8", errors="replace").read()
        for name in ("clk", "clkp", "pclk"):
            m = re.search(rf"^\s*\d+\s+{name}\s+([\d.]+)\(MHz\)\s+([\d.]+)\(MHz\)", t, re.M)
            if m:
                timing.append((name, float(m.group(1)), float(m.group(2))))
        for kind in ("Setup", "Hold"):
            m = re.search(rf"<Numbers of {kind} Violated Endpoints>:(\d+)", t)
            if m:
                viol[kind] = int(m.group(1))
    return res, timing, viol



def rmtree_rw(path):
    """shutil.rmtree, also through read-only files (gw_sh leaves impl/pnr's so; if they
    stay, the next gw_sh stops at once without a word)."""
    def again(func, p, _exc):
        os.chmod(p, 0o666)
        func(p)
    if os.path.isdir(path):
        shutil.rmtree(path, **({"onexc": again} if sys.version_info >= (3, 12) else {"onerror": again}))


STALL = 300                             # seconds without a new line in the log: hung
TRIES = 3


def run_watched(cmd, cwd, log):
    """Run cmd with its output to log; None if the log stops growing for STALL seconds
    (the process is then stopped), else its exit code."""
    with open(log, "w", encoding="utf-8", errors="replace") as f:
        p = subprocess.Popen(cmd, cwd=cwd, stdin=subprocess.DEVNULL, stdout=f,
                             stderr=subprocess.STDOUT, text=True)
        size, since = -1, time.time()
        while p.poll() is None:
            time.sleep(5)
            n = os.path.getsize(log)
            if n != size:
                size, since = n, time.time()
            elif time.time() - since > STALL:
                subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)],
                               capture_output=True) if os.name == "nt" else p.kill()
                p.wait()
                return None
        return p.returncode

def main():
    ap = argparse.ArgumentParser(description="Bitstream with the Gowin IDE")
    ap.add_argument("board", nargs="?", default="tang9k", choices=sorted(BOARDS))
    ap.add_argument("--s2", action="store_true", help="button S2 as gpio0[4] (JTAG then needs S2 held at power-up)")
    ap.add_argument("--place", type=int, default=None, help="gw_sh place_option (0-4)")
    ap.add_argument("--route", type=int, default=1,
                    help="gw_sh route_option (0-2; 1 by default: it meets timing with room at 90%% full)")
    a = ap.parse_args()
    cfg = BOARDS[a.board]
    if a.s2 and not cfg.get("s2"):
        sys.exit(f"gowin_build: --s2 is for the Tang Nano 9K (on {a.board} S2 is always there)")
    proj = cfg["project"]
    bdir = os.path.join(ROOT, "boards", a.board)
    build = os.path.join(bdir, "build")
    os.makedirs(build, exist_ok=True)
    home = gowin_home()

    # 1. ROM and font (a board with a SoC)
    if "rom" in cfg:
        src, base, words, prefix, inc = cfg["rom"]
        used, _ = mkrom.build(os.path.join(ROOT, src), base, words, os.path.join(bdir, prefix),
                              [os.path.join(ROOT, d) for d in inc])
        print(f"ROM: {src}: {used} of {words} words")
        import font
        data, names = font.read()
        font.write_hex(os.path.join(bdir, "font.hex"), data)
        print(f"Font: {len(names)} characters")

    # 2. Macros, pins, sources, the script
    defines = os.path.join(build, "defines.v")
    with open(defines, "w", newline="\n") as f:
        f.write("// GENERATED by tools/gowin_build.py\n`define GOWIN\n")
        if a.s2:
            f.write("`define S2_BUTTON\n")
    cst_src = open(os.path.join(bdir, proj + ".cst"), encoding="utf-8").read()
    if a.s2:
        cst_src = cst_src.replace("//S2 ", "")
    cst = os.path.join(build, proj + ".cst")
    with open(cst, "w", newline="\n") as f:
        f.write(cst_src)
    soc_rtl = socgen.Soc(os.path.join(ROOT, cfg["soc"])).rtl_files() if "soc" in cfg else []
    files = [defines] + [os.path.join(ROOT, x) for x in soc_rtl + cfg["rtl"]]
    files.append(os.path.join(bdir, proj + ".v"))
    tcl = [f"set_device -name {cfg['device']} {cfg['part']}"]
    tcl += [f"add_file {fwd(x)}" for x in files]
    tcl += [f"add_file {fwd(cst)}", f"add_file {fwd(os.path.join(bdir, proj + '.sdc'))}",
            f"set_option -top_module {proj}",
            f"set_option -output_base_name {proj}",
            "set_option -verilog_std sysv2017",
            "set_option -multi_file_compilation_unit 1",
            "set_option -use_mspi_as_gpio 1",
            "set_option -use_sspi_as_gpio 1",
            f"set_option -use_jtag_as_gpio {int(a.s2)}",
            "set_option -rpt_auto_place_io_info 1",
            "set_option -timing_driven 1"] + cfg.get("options", [])
    if a.place is not None:
        tcl.append(f"set_option -place_option {a.place}")
    if a.route is not None:
        tcl.append(f"set_option -route_option {a.route}")
    tcl.append("run all")
    script = os.path.join(build, "build.tcl")
    with open(script, "w", newline="\n") as f:
        f.write("\n".join(tcl) + "\n")

    # 3. gw_sh. Before 1.9.12.04 its synthesis now and then hangs in the inference
    # step with this design (the same sources build other times): if the log stops
    # growing for STALL seconds, stop it and start again, from an empty impl/
    log = os.path.join(build, "build.log")
    print("Building with the Gowin IDE (this may take a few minutes)...")
    for attempt in range(1, TRIES + 1):
        rmtree_rw(os.path.join(bdir, "impl"))
        rc = run_watched([os.path.join(home, "bin", "gw_sh.exe"), fwd(script)], bdir, log)
        if rc is not None:
            break
        print(f"gw_sh made no progress for {STALL // 60} minutes (attempt {attempt} of {TRIES}): "
              + ("again" if attempt < TRIES else "giving up"))
    else:
        return 1
    r = subprocess.CompletedProcess([], rc)
    txt = open(log, encoding="utf-8", errors="replace").read()
    errors = [x for x in txt.splitlines() if x.startswith("ERROR")]
    fs = os.path.join(bdir, "impl", "pnr", proj + ".fs")
    if r.returncode != 0 or errors or not os.path.isfile(fs) or os.path.getmtime(fs) < os.path.getmtime(script):
        print(f"ERROR in the build (gw_sh: {r.returncode}; see {os.path.relpath(log, ROOT)}):\n" +
              ("\n".join(errors[:20]) if errors else tail(log)))
        return 1

    # 4. Summary
    res, timing, viol = summary(bdir, proj)
    if res:
        print("Resources: " + ", ".join(res))
    for name, want, got in timing:
        print(f"Clock {name}: target {want:.2f} MHz, maximum {got:.2f} MHz")
    bad = {k: v for k, v in viol.items() if v}
    if bad or not viol:
        print("Timing NOT met: " + (", ".join(f"{v} {k.lower()} endpoints violated"
                                              for k, v in bad.items()) or "no report") +
              " (impl/pnr/" + proj + ".tr.html)")
    else:
        print("Timing met (setup and hold, every clock)")
    warn = [x for x in txt.splitlines() if x.startswith("WARN")]
    print(f"{len(warn)} warnings (build/build.log)")
    print("Bitstream:", os.path.relpath(fs, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
