"""The emulator's GPU against the reference (test "emu_gpu").

A random RAM (1 MB) and a random command stream (sim/gpu_ref.stream, with DMA
above 64 KB; first a DMAIN of 640 x 480 from the RAM, so that the VRAM is not
empty) go into the emulator's Tang Nano 20K machine (--load), whose ROM is
sim/tests_soc/gpu_feed.s: it writes the stream to CMD. Then the VRAM (--vram)
and the RAM from 64 KB (--dump) are compared with what sim/gpu_ref.py gives.
"""
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
import gpu_ref  # noqa: E402

SEEDS = (4, 5)


def run(d, seed):
    from asm11 import Assembler
    import emu
    os.makedirs(d, exist_ok=True)
    rnd = random.Random(seed)
    ram = bytearray(rnd.getrandbits(8) for _ in range(1 << 20))
    words = [8, 0x0000, 0x0001, 0, 0, 640, 480] + gpu_ref.stream(seed, 300, True, dma_lo=0x10000)
    if len(words) > 24000:
        words = words[:1]
    blob = bytearray()
    for w in [len(words)] + words:
        blob += w.to_bytes(2, "little")
    ram[0o17776:0o17776 + len(blob)] = blob
    open(os.path.join(d, "ram.bin"), "wb").write(ram)
    # the ROM
    inc = os.path.join(ROOT, "sw", "socs", "tang20k")
    asm = Assembler([inc])
    src = os.path.join(HERE, "tests_soc", "gpu_feed.s")
    image, _ = asm.run(open(src, encoding="utf-8").read(), src)
    rom = bytearray(1024)
    for a, w in image.items():
        rom[a - 0o174000] = w & 0xFF
        rom[a - 0o174000 + 1] = w >> 8
    open(os.path.join(d, "rom.bin"), "wb").write(rom)
    exe = emu.build(quiet=True)
    vram_out = os.path.join(d, "vram.bin")
    ram_out = os.path.join(d, "ram_out.bin")
    for f in (vram_out, ram_out):
        if os.path.exists(f):
            os.remove(f)
    machine = os.path.join(ROOT, "emu", "socs", "tang20k.emu")
    # the machine's images in d (not the user's emu/build/tang20k), then this ROM
    images = emu.prepare(machine, os.path.join(d, "images"), sd=False)
    cmd = [exe] + images + ["--rom", os.path.join(d, "rom.bin"), "--headless", "--fast",
                            "--seconds", "20", "--load", os.path.join(d, "ram.bin") + "@0",
                            "--vram", vram_out, "--dump", ram_out + "@0x10000:" + str((1 << 20) - 0x10000),
                            machine]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
    if not os.path.exists(vram_out) or not os.path.exists(ram_out):
        print(f"FAIL: emu_gpu: no dump ({r.stderr.strip()[-300:]})")
        return False
    ref = gpu_ref.GPURef(bytes(2 << 20), bytes(ram))
    ref.run(words)
    got_v = open(vram_out, "rb").read()
    got_r = open(ram_out, "rb").read()
    bad_v = [i for i in range(len(got_v)) if got_v[i] != ref.v[i]]
    bad_r = [i for i in range(len(got_r)) if got_r[i] != ref.ram[0x10000 + i]]
    ok = True
    if bad_v:
        i = bad_v[0]
        print(f"FAIL: emu_gpu seed {seed}: {len(bad_v)} VRAM bytes differ (the first at x {i % 2048}, "
              f"y {i // 2048}: {got_v[i]:02x}, expected {ref.v[i]:02x})")
        ok = False
    if bad_r:
        i = bad_r[0]
        print(f"FAIL: emu_gpu seed {seed}: {len(bad_r)} RAM bytes differ (the first at "
              f"{0x10000 + i:06x}: {got_r[i]:02x}, expected {ref.ram[0x10000 + i]:02x})")
        ok = False
    if ok:
        print(f"emu_gpu seed {seed}: {len(words)} words; the VRAM and the RAM match the reference")
    return ok


def check(d):
    ok = all([run(os.path.join(d, f"emu_gpu_{s}"), s) for s in SEEDS])
    if ok:
        print("PASS: the emulator's GPU matches the reference")
    return ok
