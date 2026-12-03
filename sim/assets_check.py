"""tools/assets.py and the BASIC's PLOAD (test "assets").

  - the converter: a small picture with known colours and a transparent pixel
    (each opaque pixel's colour must be its own in the palette; the transparent
    one, colour 0), a 320 x 240 one (two files of whole rows, and the GLOAD
    lines), and a WAV in stereo, 16 bits: at 11025 Hz kept as it is (the
    channels mixed into signed bytes, compared), at 44100 Hz halved to 22050;
  - on the emulator's Tang Nano 20K, with the files on a card: PLOAD and GLOAD
    of the small picture, read back with PIXEL, and the palette read back from
    the GPU (DOKE on PALIDX, DEEK of PALDAT); SLOAD and SPLAY of the sound.
"""
import os
import struct
import subprocess
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

PALIDX, PALDAT = 0o176072 - 0x10000, 0o176074 - 0x10000      # (the BASIC's integers)
PIX = [(255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255), (9, 9, 9, 0),
       (255, 255, 255, 255), (8, 16, 24, 255), (255, 0, 0, 255), (120, 200, 40, 255)]


def basic_nums(vals):
    """What PRINT writes for numbers joined with ';' (a space before and after each)."""
    return "".join(f" {v} " for v in vals).rstrip()


def check(d):
    try:
        from PIL import Image
        import numpy  # noqa: F401
    except ImportError:
        print("SKIP assets: no Pillow or numpy")
        return True
    import assets
    import emu
    import sdcard
    os.makedirs(d, exist_ok=True)
    img, pic, big, snd = (os.path.join(d, f) for f in ("card.img", "pic.png", "big.png", "snd.wav"))
    if os.path.exists(img):
        os.remove(img)
    im = Image.new("RGBA", (4, 2))
    im.putdata(PIX)
    im.save(pic)
    Image.new("RGB", (320, 240), (10, 20, 30)).save(big)
    left = [int(9000 * ((k % 50) - 25) / 25) for k in range(2000)]
    right = [int(-4000 * ((k % 30) - 15) / 15) for k in range(2000)]
    with wave.open(snd, "wb") as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(44100)
        f.writeframes(b"".join(struct.pack("<hh", a, b) for a, b in zip(left, right)))

    # the converter
    w, h, pix, pal = assets.png(pic)
    for k, (r, g, b, a) in enumerate(PIX):
        i = pix[k]
        if a < 128:
            if i != 0:
                print(f"FAIL: assets: the transparent pixel is colour {i}")
                return False
        elif i < 16 or pal[i - 16] != (r, g, b):
            print(f"FAIL: assets: pixel {k} {(r, g, b)} is colour {i}, "
                  f"{pal[i - 16] if i >= 16 else '-'} in the palette")
            return False
    bw, bh, bpix, bpal = assets.png(big)
    files, basic = assets.png_files("BIG", bw, bh, bpix, 16, bpal)
    if ([f for f, _ in files] != ["BIG", "BIG.2", "BIG.PAL"]
            or [len(x) for _, x in files[:2]] != [203 * 320, 37 * 320]
            or basic != ['PLOAD "BIG.PAL"', 'GLOAD "BIG",X,Y,320', 'GLOAD "BIG.2",X,Y+203,320']):
        print(f"FAIL: assets: 320 x 240: {[(f, len(x)) for f, x in files]} {basic}")
        return False
    snd11 = os.path.join(d, "snd11.wav")                 # the same at 11025 Hz: kept as it is
    with wave.open(snd11, "wb") as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(11025)
        f.writeframes(b"".join(struct.pack("<hh", a, b) for a, b in zip(left, right)))
    rate, data = assets.wav(snd11)
    mono = [(a + b) / 2 / 32768 for a, b in zip(left, right)]
    want = bytes(int(round(max(-1.0, min(1.0, x)) * 127)) & 0xFF for x in mono)
    if rate != 11025 or data != want:
        print(f"FAIL: assets: the WAV at 11025 Hz: {len(data)} samples at {rate} Hz, "
              f"{'the same' if data == want else 'others'}")
        return False
    rate, data = assets.wav(snd)                        # 44100 Hz: halved
    if rate != 22050 or len(data) != 1000:
        print(f"FAIL: assets: the WAV at 22050 Hz: {len(data)} samples at {rate} Hz")
        return False

    # on the card, and the BASIC
    if (sdcard.main(["create", img, "8"]) or assets.main(["png", pic, "PIC", img])
            or assets.main(["wav", snd, "SND", img, "--rate", "22050"])):
        print("FAIL: assets: the files onto the card")
        return False
    keys = ('PLOAD "SD:PIC.PAL":GLOAD "SD:PIC",0,0,4\n'
            'PRINT "P";PIXEL(0,0);PIXEL(1,0);PIXEL(2,0);PIXEL(3,0)\n'
            'PRINT "Q";PIXEL(0,1);PIXEL(1,1);PIXEL(2,1);PIXEL(3,1)\n'
            f'DOKE {PALIDX},16:PRINT "R";:FOR I=1 TO {len(pal)}:PRINT DEEK({PALDAT});:NEXT:PRINT\n'
            'SLOAD 1,"SD:SND",22050:SPLAY 0,1:PRINT "S";SPLAY(0)\n')
    p555 = [((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3) for r, g, b in pal]
    screen = ["P" + basic_nums(pix[0:4]), "Q" + basic_nums(pix[4:8]), "R" + basic_nums(p555),
              "S 1"]
    exe = emu.build(quiet=True)
    path = emu.machine_path("tang20k")
    args = emu.prepare(path, os.path.join(d, "tang20k"), sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "8", "--screen",
                                       "--sd", img, "--ps2", emu.keys_to_ps2(keys), path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=600)
    # the screen's rows, whole (40 columns), one after the other: a long line goes on
    # in the next row
    text = "".join(x.ljust(40)[:40] for x in r.stdout.splitlines())
    pos = 0
    for e in screen:
        k = text.find(e, pos)
        if k < 0:
            print(f"FAIL: assets: missing {e!r} on the screen\n{text}{r.stderr[-300:]}")
            return False
        pos = k + len(e)
    print(f"PASS: tools/assets.py and PLOAD ({len(pal)} colours, {w} x {h}; 320 x 240 in two "
          "files; the WAV mixed and halved)")
    return True


if __name__ == "__main__":
    sys.exit(0 if check(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "assets"))
             else 1)
