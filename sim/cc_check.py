"""The cycle model of the emulator (emu/src/cc*.c, the exact mode) against the
RTL, cycle by cycle.

It simulates the RTL with Icarus Verilog and runs the same programs on the
model, and the traces must be identical, cycle included:
  - the core (updp11_core_unified, tb_updp11_core.v with FAST = 1: a bus that
    answers on the next cycle) with the directed programs (sim/tests, with
    the interrupt generator and non-existent memory) and the 300 random
    programs of core_check.py: every retired instruction (PC, registers,
    PSW, cycle), every interrupt and the final memory;
    With CC_DIAG=1 in the environment, also the diagnostics groups
    (tools/diag.py: about a million instructions; the RTL simulation takes
    long, so it is not part of the usual run);
  - the SoC with the serial SRAM, the 4 KB cache and the mapping registers
    (tb_soc_mapping.v running sim/tests_soc/mapping.s from the ROM) against
    the emulator in exact mode: the cycle of every retired instruction.

And the calibrated fast mode (emu/src/ctime.c, tools/ccalib.py): a BASIC
program that is not part of the calibration must take the same cycles per
instruction in the fast mode as in the exact mode, within 1 %.

Needs a host C compiler (otherwise: "SKIP cc").
Usage: python sim/cc_check.py [build directory]
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "model"))

EMU = os.path.join(ROOT, "emu")
CC_SRC = [os.path.join(EMU, "test", "cc_tb.c")] + [
    os.path.join(EMU, "src", f) for f in ("cc_core.c", "cc_decode.c", "cc_fetch.c", "cpu.c", "ctime.c",
                                          "ct_table.c")]


def iverilog(d, name, top, sources, extra=()):
    import run
    out = os.path.join(d, name + ".vvp")
    cmd = ["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-DSIMULATION", "-I", run.CORE,
           "-s", top, "-o", out] + list(extra) + [os.path.join(ROOT, s) for s in sources]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(r.stdout + r.stderr)
    return out


def events(path):
    return [line.split() for line in open(path) if line[:1] in ("T", "R", "I")]


def memory(path):
    return [x.strip().lower() for x in open(path) if x.strip() and not x.startswith(("//", "@"))]


def compare_core(d, tb, label, n, args):
    bad = 0
    total = 0
    for k in range(n):
        rtl = os.path.join(d, f"trace_{k}.txt")
        out = os.path.join(d, f"cc_trace_{k}.txt")
        subprocess.run([tb] + args + [os.path.join(d, f"prog_{k}.hex"),
                                      os.path.join(d, f"prog_{k}.init"), out,
                                      os.path.join(d, f"cc_mem_{k}.out")], check=True)
        a, b = events(rtl), events(out)
        total += len(a)
        msg = next((f"event {i}: RTL {' '.join(x)} / model {' '.join(y)}"
                    for i, (x, y) in enumerate(zip(a, b)) if x != y), None)
        if msg is None and len(a) != len(b):
            msg = f"{len(a)} events in the RTL, {len(b)} in the model"
        if msg is None and memory(os.path.join(d, f"mem_{k}.out")) != memory(
                os.path.join(d, f"cc_mem_{k}.out")):
            msg = "the final memory differs"
        if msg:
            bad += 1
            if bad <= 5:
                print(f"ERROR {label} program {k}: {msg}")
    print(f"{'ok' if not bad else 'FAIL'}  {label}: {n} programs, {total} events, cycle by cycle")
    return bad == 0


def set_core(d, tb):
    import run
    import core_check
    import directed_check
    vvp = iverilog(d, "cc_core", "tb_updp11_core", run.CORE_U_SRC,
                   ["-DUNIFIED", "-Ptb_updp11_core.FAST=1"])
    ok = True
    dd = os.path.join(d, "directed")
    directed_check.gen(dd)
    n = len(directed_check.tests())
    subprocess.run(["vvp", "-n", vvp, "+dir=" + dd.replace("\\", "/"), f"+n={n}", "+devices=1"],
                   capture_output=True, text=True, check=True)
    ok &= compare_core(dd, tb, "directed", n, ["--devices"])
    dc = os.path.join(d, "core")
    core_check.gen(dc)
    subprocess.run(["vvp", "-n", vvp, "+dir=" + dc.replace("\\", "/"), f"+n={core_check.N_PROGS}"],
                   capture_output=True, text=True, check=True)
    ok &= compare_core(dc, tb, "random", core_check.N_PROGS, [])
    if os.environ.get("CC_DIAG") == "1":
        import diag
        import diag_check
        dg = os.path.join(d, "diag")
        vvp_d = iverilog(d, "cc_diag", "tb_updp11_core", run.CORE_U_SRC,
                         ["-DUNIFIED", "-Ptb_updp11_core.FAST=1", "-Ptb_updp11_core.MAX_CYC=3000000"])
        args = diag_check.gen(dg)
        subprocess.run(["vvp", "-n", vvp_d] + args, capture_output=True, text=True, check=True)
        ok &= compare_core(dg, tb, "diag", len(diag.GROUPS),
                           ["--nxm", f"{diag.NXM[0]:o}", f"{diag.NXM[1]:o}", "--max", "3000000"])
    return ok


def set_soc(d):
    import emu
    import mkrom
    import socgen
    import socgen_check
    soc = os.path.join(ROOT, "sim", "socs", "mapping.toml")
    if socgen.main([soc]) != 0:
        print("ERROR soc: socgen")
        return False
    inc = os.path.dirname(socgen.Soc(soc).outputs()["asm11"])
    ds = os.path.join(d, "soc")
    os.makedirs(ds, exist_ok=True)
    mkrom.build(socgen_check.MAP_PROG, 0o174000, 512, os.path.join(ds, "mapping"), [inc])
    vvp = iverilog(ds, "cc_soc", "tb_soc_mapping", socgen_check.map_sources())
    rtl = os.path.join(ds, "rtl_trace.txt")
    subprocess.run(["vvp", "-n", vvp, "+cctrace=" + rtl], cwd=ds, capture_output=True, text=True,
                   check=True)
    exe = emu.build(quiet=True, exe=os.path.join(d, "updp11emu" + (".exe" if os.name == "nt" else "")),
                    sdl=False)
    path = socgen.Soc(soc).outputs()["emu"]
    args = emu.prepare(path, os.path.join(ds, "emu"))
    mine = os.path.join(ds, "emu_trace.txt")
    subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "60", "--exact",
                                   "--cctrace", mine, "--set", "soc.clock_hz=1600",
                                   "--set", "con.baud=100", "--set", "ram.sqi_init=50", path],
                   capture_output=True, text=True, stdin=subprocess.DEVNULL, check=True)
    a, b = events(rtl), events(mine)
    msg = next((f"instruction {i}: RTL {' '.join(x)} / emulator {' '.join(y)}"
                for i, (x, y) in enumerate(zip(a, b)) if x != y), None)
    if msg is None and (len(a) != len(b) or not a):
        msg = f"{len(a)} instructions in the RTL, {len(b)} in the emulator"
    if msg:
        print(f"ERROR soc: {msg}")
        return False
    print(f"ok  soc: mapping.s with the SRAM, the cache and the mapping, {len(a)} instructions, "
          f"cycle by cycle")
    return True


def set_timing(d):
    import ccalib
    import emu
    exe = emu.build(quiet=True, exe=os.path.join(d, "updp11emu" + (".exe" if os.name == "nt" else "")),
                    sdl=False)
    name, keys, _ = ccalib.HELD_OUT[0]
    dx = os.path.join(d, "timing")
    ie, ce = ccalib.run_basic(exe, name, keys, 6, ["--exact"], dx)
    i_f, c_f = ccalib.run_basic(exe, name, keys, 6, [], dx)
    if not ie or not i_f:
        print("ERROR timing: the runs did not finish")
        return False
    err = (c_f / i_f) / (ce / ie) - 1
    ok = abs(err) < 0.01
    print(f"{'ok' if ok else 'FAIL'}  timing: BASIC {name} (not calibrated on), CPI exact "
          f"{ce / ie:.3f}, fast {c_f / i_f:.3f}: {100 * err:+.2f}%")
    return ok


def check(d):
    import emu_check
    tb = emu_check.build(d, "cc_tb", CC_SRC)
    if tb is None:
        print("SKIP cc: no host C compiler")
        return None
    ok = all([set_core(d, tb), set_soc(d), set_timing(d)])
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    d = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "cc")
    os.makedirs(d, exist_ok=True)
    r = check(d)
    sys.exit(0 if r or r is None else 1)
