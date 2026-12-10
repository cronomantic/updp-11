"""Calibration of the emulator's fast mode against its exact mode.

  python tools/ccalib.py            run the workloads in exact mode with
                                    --calibrate and write emu/src/ct_table.c
  python tools/ccalib.py --check    compare both modes on the workloads:
                                    cycles per instruction and the error

The fast mode (emu/src/ctime.c) charges each instruction what the exact mode
(the cycle model of the RTL) measured for its shape, plus the memory: cache
misses and uncached accesses (model of the tags) and the EIS unit. The
workloads: the BASIC of the Tang Nano 9K running several programs (the firmware,
from the emulated flash, with the cache and the PSRAM), the classic monitor, and
on the core with an ideal bus (emu/test/cc_tb.c), the diagnostics, the
directed and the random programs.
"""
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "sim"))
sys.path.insert(0, os.path.join(ROOT, "model"))
import emu  # noqa: E402

BUILD = os.path.join(ROOT, "emu", "build", "calib")
TABLE = os.path.join(ROOT, "emu", "src", "ct_table.c")

# BASIC programs (typed on the PS/2 keyboard) and the seconds they need
BASIC = [
    ("loops", '10 FOR I=1 TO 3000:A=A+I*3-I/2:NEXT\n20 PRINT A\nRUN\n', 8),
    ("strings", '10 FOR I=1 TO 300:A$="X"+STR$(I)+A$:A$=LEFT$(A$,30):NEXT\n'
                '20 PRINT A$;LEN(A$)\nRUN\n', 8),
    ("arrays", '10 DIM A(500)\n20 FOR I=0 TO 500:A(I)=I*I:NEXT\n30 S=0\n'
               '40 FOR I=0 TO 500:S=S+A(I)/7:NEXT\n50 PRINT S\nRUN\n', 8),
    ("screen", '10 FOR I=1 TO 60:PRINT "LINE";I;"OF THE SCREEN TEST":NEXT\nRUN\n', 8),
    ("gosub", '10 FOR I=1 TO 1000:GOSUB 100:NEXT:PRINT K\n20 END\n100 K=K+1:RETURN\nRUN\n', 8),
]

# Not used to calibrate: only to check the error on programs it has not seen
HELD_OUT = [
    ("primes", '10 DIM F(400)\n20 FOR I=2 TO 400:IF F(I) THEN 50\n30 N=N+1\n'
               '40 FOR J=I*I TO 400 STEP I:F(J)=1:NEXT\n50 NEXT\n60 PRINT N\nRUN\n', 8),
    ("mixed", '10 FOR I=1 TO 200:A$=STR$(I*I):B=VAL(A$)/3:C=C+B\n'
              '20 IF I/10*10=I THEN PRINT I;C;A$\n30 NEXT\nRUN\n', 8),
]


def builds():
    exe = emu.build(quiet=True, exe=os.path.join(BUILD, "updp11emu.exe" if os.name == "nt" else "updp11emu"),
                    sdl=False)
    import emu_check
    tb = emu_check.build(BUILD, "cc_tb", [os.path.join(ROOT, "emu", "test", "cc_tb.c")] + [
        os.path.join(ROOT, "emu", "src", f)
        for f in ("cc_core.c", "cc_decode.c", "cc_fetch.c", "cpu.c", "ctime.c", "ct_table.c")])
    return exe, tb


def run_basic(exe, name, keys, secs, mode, d=None):
    """mode: list of extra options. Returns (instructions, cycles)."""
    path = emu.machine_path("tang9k")
    d = d or os.path.join(BUILD, "tang9k")
    args = emu.prepare(path, d, sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(secs), "--stats",
                                       "--ps2", emu.keys_to_ps2(keys)] + mode + [path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    return stats(r.stderr)


def stats(text):
    import re
    m = re.search(r"\[(\d+) cycles .*?, (\d+) instructions", text)
    return (int(m.group(2)), int(m.group(1))) if m else (0, 0)


def monitor_input():
    import soc_check
    cmds, _ = soc_check.plan()
    p = os.path.join(BUILD, "monitor_input.txt")
    with open(p, "w", newline="\n") as f:
        f.write("\n".join(cmds) + "\n")
    return p


def run_monitor(exe, mode):
    path = emu.machine_path("pdp11_classic")
    args = emu.prepare(path, os.path.join(BUILD, "classic"))
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "1", "--stats",
                                       "--input", monitor_input()] + mode + [path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    return stats(r.stderr)


def calibrate():
    os.makedirs(BUILD, exist_ok=True)
    exe, tb = builds()
    files = []
    for name, keys, secs in BASIC:
        f = os.path.join(BUILD, f"cal_{name}.txt")
        run_basic(exe, name, keys, secs, ["--calibrate", f])
        files.append(f)
        print(f"calibrated: BASIC {name}")
    f = os.path.join(BUILD, "cal_monitor.txt")
    run_monitor(exe, ["--calibrate", f])
    files.append(f)
    print("calibrated: classic monitor")
    import core_check
    import diag
    import diag_check
    import directed_check
    sets = [("diag", diag_check.gen, len(diag.GROUPS),
             ["--nxm", f"{diag.NXM[0]:o}", f"{diag.NXM[1]:o}", "--max", "3000000"]),
            ("directed", directed_check.gen, len(directed_check.tests()), ["--devices"]),
            ("random", core_check.gen, core_check.N_PROGS, [])]
    for name, gen, n, args in sets:
        d = os.path.join(BUILD, name)
        gen(d)
        for k in range(n):
            f = os.path.join(d, f"cal_{k}.txt")
            subprocess.run([tb, "--notrace", "--calibrate", f] + args +
                           [os.path.join(d, f"prog_{k}.hex"), os.path.join(d, f"prog_{k}.init"),
                            os.path.join(d, "t.txt"), os.path.join(d, "m.out")], check=True)
            files.append(f)
        print(f"calibrated: {name} ({n} programs)")
    cache_files = [os.path.join(BUILD, f"cal_{n}.txt") for n, _, _ in BASIC]
    ram_files = [f for f in files if f not in cache_files]
    write_c(read_shapes(ram_files), read_shapes(cache_files), (65536, 65536))
    # Second pass: the correction of what the functional CPU does not see (the
    # fetch ahead of the real core), measured on the same runs
    exe, _ = builds()
    ratios = [[], []]
    for name, keys, secs in BASIC:
        ie, ce = run_basic(exe, name, keys, secs, ["--exact"])
        i_f, c_f = run_basic(exe, name, keys, secs, [])
        ratios[1].append((ce / ie) / (c_f / i_f))
    ie, ce = run_monitor(exe, ["--exact"])
    i_f, c_f = run_monitor(exe, [])
    ratios[0].append((ce / ie) / (c_f / i_f))
    scale = tuple(round(65536 * sum(r) / len(r)) for r in ratios)
    write_c(read_shapes(ram_files), read_shapes(cache_files), scale)
    builds()


def read_shapes(files):
    shapes, events = {}, {}
    for path in files:
        for line in open(path):
            p = line.split()
            if p[0] == "shape":
                s, n = shapes.get(int(p[1]), (0, 0))
                shapes[int(p[1])] = (s + float(p[2]), n + int(p[3]))
            elif p[0] == "event":
                s, n = events.get(p[1], (0, 0))
                events[p[1]] = (s + float(p[2]), n + int(p[3]))
    return shapes, events


def write_c(ram, cache, scale):
    """ram: (shapes, events) of the block RAM runs (the monitor and the core
    sets on an ideal bus, which is what block RAM is); cache: of the Tang Nano 9K."""
    events = cache[1]
    pen = []
    for k in ("miss", "miss_dirty", "uncached"):
        s, n = events.get(k, (0, 0))
        pen.append(round(256 * s / n) if n else 0)
    with open(TABLE, "w", encoding="utf-8", newline="\n") as f:
        f.write("/* ct_table.c - Costs of the calibrated fast mode (ctime.h)\n"
                " * GENERATED by tools/ccalib.py: do not edit by hand. */\n"
                '#include "ctime.h"\n')
        for name, shapes in (("ram", ram[0]), ("cache", cache[0])):
            rows = sorted(shapes.items())
            f.write(f"\n/* {name}: shape (ct_key), cost in 1/256 cycle; "
                    f"{sum(n for _, (_, n) in rows)} instructions measured */\n"
                    f"const ct_entry_t ct_table_{name}[] = {{\n")
            for key, (s, n) in rows:
                f.write(f"    {{ {key}u, {max(0, round(256 * s / n))} }},     /* {n} */\n")
            f.write(f"}};\nconst int ct_table_{name}_n = {len(rows)};\n")
        f.write("\n/* 1/256 cycle: clean miss, miss with a dirty victim, uncached access */\n"
                f"const unsigned ct_penalty[3] = {{ {pen[0]}, {pen[1]}, {pen[2]} }};\n"
                "/* 1/65536: block RAM, cache */\n"
                f"const unsigned ct_scale[2] = {{ {scale[0]}, {scale[1]} }};\n")
    print(f"written: {os.path.relpath(TABLE, ROOT)} ({len(ram[0])} + {len(cache[0])} shapes; "
          f"penalties {pen[0] / 256:.1f}, {pen[1] / 256:.1f}, {pen[2] / 256:.1f} cycles; "
          f"scale {scale[0] / 65536:.4f}, {scale[1] / 65536:.4f})")


def check():
    os.makedirs(BUILD, exist_ok=True)
    exe, _ = builds()
    print(f"{'workload':12} {'exact CPI':>10} {'fast CPI':>10} {'error':>8}")
    worst = 0
    work = [(n, lambda mode, k=k, s=s, n=n: run_basic(exe, n, k, s, mode))
            for n, k, s in BASIC + HELD_OUT]
    work.append(("monitor", lambda mode: run_monitor(exe, mode)))
    for name, fn in work:
        ie, ce = fn(["--exact"])
        i_f, c_f = fn([])
        cpi_e, cpi_f = ce / ie, c_f / i_f
        err = (cpi_f - cpi_e) / cpi_e * 100
        worst = max(worst, abs(err))
        print(f"{name:12} {cpi_e:10.3f} {cpi_f:10.3f} {err:7.2f}%")
    print(f"worst error: {worst:.2f}%")
    return worst


if __name__ == "__main__":
    if "--check" in sys.argv:
        check()
    else:
        calibrate()
