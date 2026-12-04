"""The emulator's sound by samples (test "emu_audio").

The same program as the test "audio_soc" (sim/tests_soc/audio_soc.s, in the ROM
of sim/socs/audio_soc.toml's machine) in the emulator, recording the sound
(--wav: stereo, the audio device's mix): the console says ok, and the output
samples that are not silence are those the RTL gives (socgen_check.audio_expected).
"""
import os
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))


def check(d):
    from asm11 import Assembler
    import emu
    import socgen
    import socgen_check
    os.makedirs(d, exist_ok=True)
    if socgen.main([socgen_check.AUDIO_SOC]) != 0:
        print("FAIL: emu_audio: sim/socs/audio_soc.toml is not generated")
        return False
    outs = socgen.Soc(socgen_check.AUDIO_SOC).outputs()
    asm = Assembler([os.path.dirname(outs["asm11"])])
    src = socgen_check.AUDIO_PROG
    image, _ = asm.run(open(src, encoding="utf-8").read(), src)
    rom = bytearray(1024)
    for a, w in image.items():
        rom[a - 0o174000] = w & 0xFF
        rom[a - 0o174000 + 1] = w >> 8
    open(os.path.join(d, "rom.bin"), "wb").write(rom)
    exe = emu.build(quiet=True)
    wav = os.path.join(d, "audio.wav")
    if os.path.exists(wav):
        os.remove(wav)
    # the machine's images in d (not the profile's data directory), then this ROM
    images = emu.prepare(outs["emu"], os.path.join(d, "images"), sd=False)
    cmd = [exe] + images + ["--rom", os.path.join(d, "rom.bin"), "--headless", "--fast",
                            "--seconds", "2", "--wav", wav, os.path.join(ROOT, outs["emu"])]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
    if "ok" not in r.stdout:
        print(f"FAIL: emu_audio: the program says {r.stdout.strip()[-60:]!r} "
              f"({r.stderr.strip()[-200:]})")
        return False
    data = open(wav, "rb").read()
    ch, = struct.unpack_from("<H", data, 22)
    if ch != 2:
        print(f"FAIL: emu_audio: the WAV has {ch} channels")
        return False
    pcm = data[44:]
    frames = [struct.unpack_from("<HH", pcm, i) for i in range(0, len(pcm) - 3, 4)]
    got = [f for f in frames if f != (0, 0)]
    want = socgen_check.audio_expected()
    if got != want:
        print(f"FAIL: emu_audio: {len(got)} samples out, {len(want)} expected")
        for i, (g, w) in enumerate(zip(got, want)):
            if g != w:
                print(f"  sample {i}: {g[0]:04x} {g[1]:04x}, expected {w[0]:04x} {w[1]:04x}")
                break
        return False
    print(f"PASS: the emulator's sound by samples ({len(got)} samples, as the RTL's)")
    return True
