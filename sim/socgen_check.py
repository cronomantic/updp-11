"""Test of the SoC generator (tools/socgen.py).

gen(dir):
  - the outputs of every description in socs/ are up to date (socgen --check);
  - generates the test SoC sim/socs/full.toml (all peripherals) and its
    variant without debugger sim/socs/nodbg.toml (it only has to compile);
  - assembles sim/tests_soc/peripherals.s with the generated map and puts it
    in the ROM (perif_lo.hex, perif_hi.hex).
check(dir): the console says "ok".
"""
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import mkrom  # noqa: E402
import socgen  # noqa: E402

TEST_SOC = os.path.join(ROOT, "sim", "socs", "full.toml")
NODBG_SOC = os.path.join(ROOT, "sim", "socs", "nodbg.toml")
PROG = os.path.join(ROOT, "sim", "tests_soc", "peripherals.s")


def sources():
    s = socgen.Soc(TEST_SOC)
    return s.rtl_files() + ["sim/tb/i2c_eeprom.v", "sim/tb/tb_soc_perif.v"]


def gen(d):
    os.makedirs(d, exist_ok=True)
    ok = True
    for t in sorted(glob.glob(os.path.join(ROOT, "socs", "*.toml"))):
        if socgen.main([t, "--check"]) != 0:
            print(f"FAIL: the output generated from {os.path.relpath(t, ROOT)} is not up to date")
            ok = False
    for t in (TEST_SOC, NODBG_SOC):
        if socgen.main([t]) != 0:
            print(f"FAIL: {os.path.relpath(t, ROOT)} is not generated")
            return None
    # The variant without debugger only has to compile
    s = socgen.Soc(NODBG_SOC)
    r = subprocess.run(["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-I",
                        os.path.join(ROOT, "rtl", "core"), "-s", s.module, "-o",
                        os.path.join(d, "socgen_nodbg.vvp")] +
                       [os.path.join(ROOT, f) for f in s.rtl_files()],
                       capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout + r.stderr)
        print("FAIL: the SoC without debugger does not compile")
        ok = False
    import font
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)      # for the VGA
    soc = socgen.Soc(TEST_SOC)
    inc = os.path.dirname(soc.outputs()["asm11"])
    used, _ = mkrom.build(PROG, 0o174000, 512, os.path.join(d, "perif"), [inc])
    print(f"peripherals.s: {used} of 512 words in the ROM")
    return [] if ok else None


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() == "ok":
        print("PASS: peripherals in the generated SoC")
        return True
    print(f"FAIL: peripherals in the generated SoC: {out.strip()!r}")
    return False


# ---------------------------------------------------------------------------
# Mapping registers (test "mapping"): sim/socs/mapping.toml with the serial SRAM
MAP_SOC = os.path.join(ROOT, "sim", "socs", "mapping.toml")
MAP_PROG = os.path.join(ROOT, "sim", "tests_soc", "mapping.s")


# The same with 22 bits and the PSRAM (test "mapping22"): sim/socs/mapping22.toml;
# with 23 and the two dies (test "mapping23"): sim/socs/mapping23.toml
MAP22_SOC = os.path.join(ROOT, "sim", "socs", "mapping22.toml")
MAP23_SOC = os.path.join(ROOT, "sim", "socs", "mapping23.toml")
# and with 23 and the SDRAM (test "mapping_sdram"): sim/socs/mapping_sdram.toml
MAPSD_SOC = os.path.join(ROOT, "sim", "socs", "mapping_sdram.toml")


def map_soc(bits):
    return {22: MAP22_SOC, 23: MAP23_SOC, "sdram": MAPSD_SOC}.get(bits, MAP_SOC)


def map_sources(bits=18):
    if bits == "sdram":
        return socgen.Soc(MAPSD_SOC).rtl_files() + ["sim/tb/sdram_gw2ar.v", "sim/tb/tb_soc_mapping.v"]
    if bits >= 22:
        return socgen.Soc(map_soc(bits)).rtl_files() + ["rtl/periph/updp11_psram_phy.v",
                                                        "sim/tb/hyperram_w955.v",
                                                        "sim/tb/tb_soc_mapping.v"]
    return socgen.Soc(MAP_SOC).rtl_files() + ["sim/tb/sram_23aa02m.v", "sim/tb/tb_soc_mapping.v"]


def map_gen(d, bits=18):
    os.makedirs(d, exist_ok=True)
    soc = map_soc(bits)
    if socgen.main([soc]) != 0:
        print(f"FAIL: {os.path.relpath(soc, ROOT)} is not generated")
        return None
    inc = os.path.dirname(socgen.Soc(soc).outputs()["asm11"])
    used, _ = mkrom.build(MAP_PROG, 0o174000, 512, os.path.join(d, "mapping"), [inc])
    print(f"mapping.s: {used} of 512 words in the ROM")
    return []


# The GPU's DMA in the whole SoC (test "gpu_dma"): sim/socs/gpu_dma.toml
GPU_SOC = os.path.join(ROOT, "sim", "socs", "gpu_dma.toml")
GPU_PROG = os.path.join(ROOT, "sim", "tests_soc", "gpu_dma.s")


def gpu_sources():
    return socgen.Soc(GPU_SOC).rtl_files() + ["sim/tb/sdram_gw2ar.v", "sim/tb/tb_soc_gpu.v"]


def gpu_gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([GPU_SOC]) != 0:
        print("FAIL: sim/socs/gpu_dma.toml is not generated")
        return None
    import font
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    inc = os.path.dirname(socgen.Soc(GPU_SOC).outputs()["asm11"])
    used, _ = mkrom.build(GPU_PROG, 0o174000, 512, os.path.join(d, "gpu_dma"), [inc])
    print(f"gpu_dma.s: {used} of 512 words in the ROM")
    return []


def gpu_check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() == "ok":
        print("PASS: the GPU's DMA in the SoC (coherent with the cache)")
        return True
    print(f"FAIL: the GPU's DMA in the SoC: {out.strip()!r}")
    return False


AUDIO_SOC = os.path.join(ROOT, "sim", "socs", "audio_soc.toml")
AUDIO_PROG = os.path.join(ROOT, "sim", "tests_soc", "audio_soc.s")


def audio_sources():
    return socgen.Soc(AUDIO_SOC).rtl_files() + ["sim/tb/sdram_gw2ar.v", "sim/tb/tb_soc_audio.v"]


def audio_gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([AUDIO_SOC]) != 0:
        print("FAIL: sim/socs/audio_soc.toml is not generated")
        return None
    import font
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    inc = os.path.dirname(socgen.Soc(AUDIO_SOC).outputs()["asm11"])
    used, _ = mkrom.build(AUDIO_PROG, 0o174000, 512, os.path.join(d, "audio_soc"), [inc])
    print(f"audio_soc.s: {used} of 512 words in the ROM")
    return []


def audio_expected():
    """The output samples audio_soc.s plays: its 16 samples s1 at 48 kHz, then 12-14 of
    s2 at 3/4 of that (positions 0, 0.75, 1.5, 2.25: interpolated), at left volume 255
    and right 128 ([(left, right)], 16 bits)."""
    src = open(AUDIO_PROG, encoding="utf-8").read()

    def samples(lab):
        line = next(ln for ln in src.splitlines() if ln.startswith(lab))
        bs = []
        for w in line.split(".word")[1].split(","):
            v = int(w.strip(), 8)
            bs += [v & 0xFF, v >> 8]
        return [b - 256 if b & 0x80 else b for b in bs]

    ys = samples("s1:")
    s2 = samples("s2:")
    for pos in (0, 3072, 6144, 9216):                   # x 4096
        i, f = 12 + (pos >> 12), pos & 0xFFF
        ys.append(s2[i] + (((s2[i + 1] - s2[i]) * f) >> 12))
    return [(((y * 255) >> 3) & 0xFFFF, ((y * 128) >> 3) & 0xFFFF) for y in ys]


def audio_check(d):
    """The console says ok, and the output samples are those the program played: its 16
    samples s1, then 12-15 of s2 (audio_soc.s), at left volume 255 and right 128."""
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() != "ok":
        print(f"FAIL: the sound by samples in the SoC: {out.strip()!r}")
        return False
    want = audio_expected()
    got = [tuple(int(x, 16) for x in ln.split())
           for ln in open(os.path.join(d, "audio_soc.txt")).read().splitlines() if ln.strip()]
    if got != want:
        print(f"FAIL: the sound by samples in the SoC: {len(got)} samples out, {len(want)} expected")
        for i, (g, w) in enumerate(zip(got, want)):
            if g != w:
                print(f"  sample {i}: {g[0]:04x} {g[1]:04x}, expected {w[0]:04x} {w[1]:04x}")
                break
        return False
    print(f"PASS: the sound by samples in the SoC ({len(got)} samples, as written in the VRAM)")
    return True


def map_check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if out.strip() == "ok":
        print("PASS: mapping registers")
        return True
    print(f"FAIL: mapping registers: {out.strip()!r}")
    return False
