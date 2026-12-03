"""The BASIC's sound by samples in the emulator (test "emu_sample").

The Tang Nano 20K's machine (its firmware, built from the sources) with a card
that holds a sample (tools/sdcard.py put --data), the BASIC typed on the PS/2
keyboard and the sound recorded (--wav):
  - SLOAD of the sample at 24000 Hz (RATE 2048: half a step, interpolated) and
    SPLAY on voice 2, full volume, all to the left: SPLAY(2) is 1 at once and 0
    once it is over; the output samples that are not silence are those the
    hardware gives (the interpolation, volume 255 left, 0 right);
  - a looping voice at volume 0 (silent, so the WAV keeps only the first one):
    SPLAY(1) stays 1 through SVOL and SRATE, and SSTOP makes it 0;
  - the errors: a sample that was not loaded, a voice out of range, a file that
    is not there;
  - GLOAD below the pages (the GPU's CLIP must not cut its WRITEs), read back
    with BLIT and PIXEL.
"""
import os
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

N = 600
RATE = 2048                             # 24000 Hz: 4096 x 24000 / 48000
VOL_L, VOL_R = 255, 0                   # volume 15 (x 17), pan -7


def sample():
    """N signed bytes, none of them 0: up and down, through negative values."""
    s = []
    for k in range(N):
        v = (k * 13) % 200 - 100
        s.append(v if v else 1)
    return s


def expected(s):
    """The voice's output samples (left, right), the silent ones left out."""
    ys = []
    pos = 0
    while pos < N * 4096:
        i, f = pos >> 12, pos & 0xFFF
        s1 = s[i + 1] if i + 1 < N else 0       # (the byte after the buffer: 0)
        ys.append(s[i] + (((s1 - s[i]) * f) >> 12))
        pos += RATE
    out = [(((y * VOL_L) >> 3) & 0xFFFF, ((y * VOL_R) >> 3) & 0xFFFF) for y in ys]
    return [x for x in out if x != (0, 0)]


KEYS = ('SLOAD 3,"SD:TONO",24000\n'
        'SPLAY 2,3,15,-7:PRINT "A";SPLAY(2)\n'
        'PRINT "B";SPLAY(2)\n'
        'SPLAY 1,3,0,0,1:PRINT "C";SPLAY(1)\n'
        'SVOL 1,0,3:SRATE 1,8000:PRINT "D";SPLAY(1)\n'
        'SSTOP 1:PRINT "E";SPLAY(1)\n'
        'SPLAY 0,9\n'
        'SPLAY 8,3\n'
        'SLOAD 0,"SD:NOPE"\n'
        'GLOAD "SD:TONO",0,961,600:BLIT 0,961,0,0,2,1:PRINT "F";PIXEL(0,0);PIXEL(1,0)\n')
SCREEN = ["A 1", "B 0", "C 1", "D 1", "E 0", "?ILLEGAL QUANTITY", "?ILLEGAL QUANTITY",
          "?FILE NOT FOUND", "F 156  169"]


def check(d):
    import emu
    import sdcard
    os.makedirs(d, exist_ok=True)
    img, raw, wav = (os.path.join(d, f) for f in ("card.img", "tono.raw", "sample.wav"))
    for f in (img, wav):
        if os.path.exists(f):
            os.remove(f)
    s = sample()
    open(raw, "wb").write(bytes(v & 0xFF for v in s))
    if sdcard.main(["create", img, "8"]) or sdcard.main([img, "put", "--data", raw, "TONO"]):
        print("FAIL: emu_sample: sdcard create / put")
        return False
    exe = emu.build(quiet=True)
    path = emu.machine_path("tang20k")
    args = emu.prepare(path, os.path.join(d, "tang20k"), sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "8", "--screen",
                                       "--sd", img, "--wav", wav,
                                       "--ps2", emu.keys_to_ps2(KEYS), path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=600)
    lines = [x.rstrip() for x in r.stdout.splitlines()]
    pos = 0
    for e in SCREEN:
        k = next((i for i in range(pos, len(lines)) if lines[i] == e), None)
        if k is None:
            print(f"FAIL: emu_sample: missing {e!r} on the screen\n" + "\n".join(lines)
                  + r.stderr[-300:])
            return False
        pos = k + 1
    data = open(wav, "rb").read()
    pcm = data[44:]
    frames = [struct.unpack_from("<HH", pcm, i) for i in range(0, len(pcm) - 3, 4)]
    got = [f for f in frames if f != (0, 0)]
    want = expected(s)
    if got != want:
        print(f"FAIL: emu_sample: {len(got)} samples out, {len(want)} expected")
        for i, (g, w) in enumerate(zip(got, want)):
            if g != w:
                print(f"  sample {i}: {g[0]:04x} {g[1]:04x}, expected {w[0]:04x} {w[1]:04x}")
                break
        return False
    print(f"PASS: the BASIC's sound by samples in the emulator ({len(got)} samples, "
          f"{len(SCREEN)} screen lines)")
    return True


if __name__ == "__main__":
    sys.exit(0 if check(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "emu_sample"))
             else 1)
