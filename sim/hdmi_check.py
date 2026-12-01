"""Test of the HDMI output (rtl/periph/updp11_hdmi_out.sv) with the VGA, in
Verilator: the hdmi module (third_party/hdmi) is SystemVerilog, which Icarus
does not take. sim/tb/tb_updp11_hdmi.sv decodes the TMDS words as a sink and
checks every pixel of three frames and the audio packets.

Skipped (with a message) when Verilator is not there (on Windows: MSYS2
ucrt64, with its Perl, g++ and make) or the submodule has not been fetched
(git submodule update --init).

Verilator does not take two constants of the audio clock regeneration packet
(a real converted to an integer, CYCLE_TIME_STAMP_COUNTER_IDEAL and the width
made from it): the test compiles a copy of the sources with their values for
640x480 at 25.2 MHz and 48 kHz (25200 cycles, 15 bits). The module itself is
not changed.

  python sim/hdmi_check.py
"""
import glob
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
BUILD = os.path.join(HERE, "build", "hdmi")
MSYS = r"C:\msys64"
sys.path.insert(0, os.path.join(ROOT, "tools"))

SOURCES = ["rtl/periph/updp11_vga.v", "rtl/periph/updp11_hdmi_out.sv"]
HDMI = ["hdmi.sv", "tmds_channel.sv", "packet_assembler.sv", "packet_picker.sv",
        "serializer.sv", "auxiliary_video_information_info_frame.sv",
        "source_product_description_info_frame.sv", "audio_clock_regeneration_packet.sv",
        "audio_info_frame.sv", "audio_sample_packet.sv"]


def verilator():
    """(command to run Verilator, environment), or (None, reason)."""
    env = dict(os.environ)
    if os.name == "nt":
        ucrt, usr = os.path.join(MSYS, "ucrt64", "bin"), os.path.join(MSYS, "usr", "bin")
        script = os.path.join(ucrt, "verilator")
        if not os.path.isfile(script):
            return None, "no Verilator in MSYS2 ucrt64"
        env["PATH"] = os.pathsep.join([ucrt, usr, env.get("PATH", "")])
        for k in ("CPLUS_INCLUDE_PATH", "C_INCLUDE_PATH", "CPATH", "LIBRARY_PATH"):
            env.pop(k, None)                # (another compiler's headers do not match its g++)
        return [os.path.join(ucrt, "perl.exe"), script], env
    v = shutil.which("verilator")
    return ([v], env) if v else (None, "no Verilator")


# (the line of the copy, its replacement)
VERILATOR_FIXES = {
    "audio_clock_regeneration_packet.sv": [
        ("localparam bit [19:0] CYCLE_TIME_STAMP_COUNTER_IDEAL = "
         "20'(int'(VIDEO_RATE * int'(N) / 128 / AUDIO_RATE));",
         "localparam bit [19:0] CYCLE_TIME_STAMP_COUNTER_IDEAL = 20'd25200;"),
        ("localparam int CYCLE_TIME_STAMP_COUNTER_WIDTH = "
         "$clog2(20'(int'(real'(CYCLE_TIME_STAMP_COUNTER_IDEAL) * 1.1)));",
         "localparam int CYCLE_TIME_STAMP_COUNTER_WIDTH = 15;")],
}


def copy_hdmi(src):
    """The sources of the hdmi module in BUILD/hdmi, with VERILATOR_FIXES."""
    d = os.path.join(BUILD, "hdmi")
    os.makedirs(d, exist_ok=True)
    out = []
    for f in HDMI:
        txt = open(os.path.join(src, f), encoding="utf-8").read()
        for a, b in VERILATOR_FIXES.get(f, []):
            if a not in txt:
                raise SystemExit(f"hdmi_check: {f} has changed: {a[:50]}...")
            txt = txt.replace(a, b)
        p = os.path.join(d, f)
        if not os.path.isfile(p) or open(p, encoding="utf-8").read() != txt:
            with open(p, "w", encoding="utf-8", newline="\n") as g:
                g.write(txt)
        out.append(p)
    return out


def check():
    hdmi_src = os.path.join(ROOT, "third_party", "hdmi", "src")
    if not os.path.isfile(os.path.join(hdmi_src, "hdmi.sv")):
        print("SKIP: hdmi (third_party/hdmi is empty: git submodule update --init)")
        return True
    cmd, env = verilator()
    if cmd is None:
        print(f"SKIP: hdmi ({env})")
        return True
    os.makedirs(BUILD, exist_ok=True)
    import font
    data, _ = font.read()
    font.write_hex(os.path.join(BUILD, "font.hex"), data)
    srcs = [os.path.join(ROOT, f) for f in SOURCES] + copy_hdmi(hdmi_src)
    srcs.append(os.path.join(HERE, "tb", "tb_updp11_hdmi.sv"))
    exe = os.path.join(BUILD, "obj", "Vtb_updp11_hdmi" + (".exe" if os.name == "nt" else ""))
    newest = max(os.path.getmtime(f) for f in srcs)
    if not os.path.isfile(exe) or os.path.getmtime(exe) < newest:
        args = cmd + ["--binary", "-j", "0", "--timing", "-Wno-fatal", "-Wno-lint", "-Wno-style",
                      "-Wno-MULTIDRIVEN", "-Wno-TIMESCALEMOD",
                      # (-Os declones constructors into symbols libstdc++ does not export:
                      # GCC 16 of MSYS2)
                      "-CFLAGS", "-fno-declone-ctor-dtor", "--top-module", "tb_updp11_hdmi",
                      "--Mdir", "obj", "-o", os.path.basename(exe)] + \
               [os.path.relpath(f, BUILD).replace("\\", "/") for f in srcs]
        r = subprocess.run(args, cwd=BUILD, env=env, capture_output=True, text=True)
        if r.returncode != 0 or not os.path.isfile(exe):
            print("FAIL: hdmi: Verilator:\n" + (r.stdout + r.stderr)[-3000:])
            return False
    r = subprocess.run([exe], cwd=BUILD, env=env, capture_output=True, text=True, timeout=600)
    out = r.stdout.strip()
    print("\n".join(out.splitlines()[-12:]) or r.stderr[-1000:])
    return "PASS: hdmi" in out and "FAIL" not in out and "ERROR" not in out


if __name__ == "__main__":
    sys.exit(0 if check() else 1)
