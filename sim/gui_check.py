"""Test of the emulator's desktop application (emu/gui): its emulation layer
and its keys, without windows (emu/gui/test_emulator.cpp), on the Tang Nano 9K
with its firmware; and the application itself, offscreen: a BASIC program dropped
on it with --program is typed and runs.

Skipped (with a message) when CMake, Qt 6 or SDL3 are not there.

  python sim/gui_check.py
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import emu  # noqa: E402


def check():
    env = emu.gui_env()
    if not shutil.which("cmake", path=env["PATH"]):
        print("SKIP: gui (no CMake)")
        return True
    try:
        emu.build_gui(quiet=True)
    except SystemExit as e:
        if "configure" in str(e):
            print("SKIP: gui (no Qt 6 or SDL3)\n" + str(e)[-400:])
            return True
        print(f"FAIL: gui: {e}")
        return False
    path = emu.machine_path("tang9k")
    d = tempfile.mkdtemp(prefix="gui_")
    sd = os.path.join(d, "sd.img")
    args = emu.gui_args(path, ["--sd", sd])         # (the test's own card)
    test = os.path.join(emu.GUI_BUILD, "updp11gui_test" + (".exe" if os.name == "nt" else ""))
    targs = []
    k = 0
    while k < len(args) - 1:                        # the images, not the GUI's own options
        a = args[k]
        if a in ("--rom", "--font", "--flash", "--sym", "--sd"):
            targs += [a, args[k + 1]]
        k += 2 if a.startswith("--") else 1
    env2 = dict(env, QT_QPA_PLATFORM="offscreen")
    flash = os.path.join(d, "flash.img")            # (a copy: the test writes on it)
    shutil.copy2(targs[targs.index("--flash") + 1], flash)
    targs[targs.index("--flash") + 1] = flash
    r = subprocess.run([test] + targs + [path], capture_output=True, text=True, env=env2, timeout=300)
    ok = r.returncode == 0
    print(r.stdout.strip() or r.stderr.strip()[-800:])
    # the application: --program types a program and runs it
    prog = os.path.join(d, "p.bas")
    with open(prog, "w", encoding="utf-8") as f:
        f.write('10 PRINT "AÑO";6*7\n20 PRINT "GUI OK"\n')
    scr = os.path.join(d, "screen.txt")
    gargs = emu.gui_args(path, ["--sd", sd, "--fast", "--program", prog,
                                "--grab", "6", os.path.join(d, "w.png"), "--screen", scr])
    k = gargs.index("--dir")
    gargs[k + 1] = d                                # (its settings apart)
    gargs[gargs.index("--flash") + 1] = flash
    r = subprocess.run([emu.GUI_EXE] + gargs, capture_output=True, text=True, env=env2, timeout=120)
    rows = open(scr, encoding="latin-1").read().splitlines() if os.path.isfile(scr) else []
    if "A.O 42" in [x.rstrip() for x in rows] and "GUI OK" in [x.rstrip() for x in rows]:
        print("PASS: gui (the application types and runs a program)")
    else:
        print("FAIL: gui: the application did not run the program:\n" + "\n".join(rows) + r.stderr[-400:])
        ok = False
    return ok


if __name__ == "__main__":
    sys.exit(0 if check() else 1)
