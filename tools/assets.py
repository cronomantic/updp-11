"""Pictures and sounds for the BASIC of the Tang Nano 20K: GLOAD, PLOAD and SLOAD.

  python tools/assets.py png FILE NAME [TARGET] [--first F] [--colors N] [--out DIR]
  python tools/assets.py wav FILE NAME [TARGET] [--rate HZ] [--normalize] [--out DIR]
      [--flash --board B] [--force]       (TARGET as in tools/sdcard.py)

png: a picture (PNG, GIF, BMP...: whatever Pillow reads) to one byte a pixel,
the colour's index, and its palette. Its colours are cut down to N (240 by
default) and numbered from F (16 by default: the text's 16 colours stay as they
are); the transparent pixels (alpha under 128) become colour 0, the one BLIT
with flag 1 leaves out. It gives:
  NAME, NAME.2, NAME.3...   the rows, as many whole rows to a file as fit in
                            one (a file has up to 65024 bytes: 320 x 240 is two)
  NAME.PAL                  the palette: a byte with F, then red, green and blue
                            (0-255) of each colour from F on, for PLOAD
and the BASIC that puts the picture at (X, Y) of the VRAM:
  PLOAD "NAME.PAL":GLOAD "NAME",X,Y,W:GLOAD "NAME.2",X,Y+R,W...

wav: a sound (WAV, PCM of 8, 16, 24 or 32 bits, any number of channels) to
signed bytes, one a sample, for SLOAD: the channels mixed into one, at HZ
(the WAV's own rate if it is 32767 or less, otherwise half of it until it is),
with --normalize the loudest sample at 127. One file of up to 65024 samples
(at 11025 Hz, 5.9 s). It says the SLOAD to use:
  SLOAD n,"NAME",HZ

With TARGET (a card image, the card, serial:PORT while the board runs SERVE,
or with --flash a flash image) the files are put there as data (tools/sdcard.py
put --data); without it, or with --out, they are left on the PC (--out DIR: in
DIR; otherwise next to FILE).

Needs Pillow (pip install pillow) for png and numpy for both.
"""
import argparse
import os
import sys
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

FILE_MAX = 64 * 1024 - 512          # a slot less its header (sdcard.py TXT_MAX)
VRAM_W = 2048
RATE_MAX = 32767                    # the BASIC's integers


class AssetError(Exception):
    pass


def check_name(name, suffix=""):
    import sdcard
    try:
        return sdcard.check_name(name + suffix)
    except sdcard.CardError as e:
        raise AssetError(str(e))


# ------------------------------------------------------------------- png
def png(path, first=16, colors=None):
    """(width, height, the pixels' indices by rows (bytes), the palette: [(r, g, b)] from
    first on)."""
    try:
        from PIL import Image
    except ImportError:
        raise AssetError("png needs Pillow: pip install pillow")
    if not 1 <= first <= 255:
        raise AssetError("--first: 1-255 (colour 0 is the transparent one)")
    n = 256 - first if colors is None else colors
    if not 1 <= n <= 256 - first:
        raise AssetError(f"--colors: 1-{256 - first} from colour {first}")
    im = Image.open(path)
    w, h = im.size
    if w > VRAM_W:
        raise AssetError(f"{path}: {w} pixels wide, the VRAM has {VRAM_W}")
    if w > FILE_MAX:
        raise AssetError(f"{path}: a row does not fit in a file")
    rgba = im.convert("RGBA")
    alpha = rgba.getchannel("A").tobytes()
    q = rgba.convert("RGB").quantize(colors=n, method=Image.Quantize.MEDIANCUT,
                                     dither=Image.Dither.NONE)
    pal = q.getpalette()[:3 * n]
    idx = q.tobytes()
    used = max(idx) + 1 if idx else 1
    out = bytes(0 if a < 128 else first + i for i, a in zip(idx, alpha))
    return w, h, out, [tuple(pal[3 * k:3 * k + 3]) for k in range(used)]


def png_files(name, w, h, pix, first, pal):
    """[(file name, bytes)] and the BASIC lines for (X, Y)."""
    rows = FILE_MAX // w
    files, loads = [], []
    for k, y in enumerate(range(0, h, rows)):
        fn = check_name(name, "" if k == 0 else f".{k + 1}")
        files.append((fn, pix[y * w:min(h, y + rows) * w]))
        loads.append(f'GLOAD "{fn}",X,{"Y" if y == 0 else f"Y+{y}"},{w}')
    pn = check_name(name, ".PAL")
    files.append((pn, bytes([first]) + bytes(c for rgb in pal for c in rgb)))
    return files, [f'PLOAD "{pn}"'] + loads


# ------------------------------------------------------------------- wav
def wav(path, rate=None, normalize=False):
    """(rate, signed bytes) of a WAV."""
    import numpy as np
    try:
        with wave.open(path, "rb") as f:
            ch, sw, fr, nf = f.getnchannels(), f.getsampwidth(), f.getframerate(), f.getnframes()
            raw = f.readframes(nf)
    except (wave.Error, EOFError) as e:
        raise AssetError(f"{path}: not a PCM WAV ({e})")
    if sw == 1:
        x = np.frombuffer(raw, np.uint8).astype(np.float64) - 128.0
        x /= 128.0
    elif sw in (2, 3, 4):
        b = np.frombuffer(raw, np.uint8).reshape(-1, sw)
        v = np.zeros(len(b), np.int64)
        for k in range(sw):                                 # little endian, signed
            v |= b[:, k].astype(np.int64) << (8 * k)
        v -= (v >> (8 * sw - 1)) << (8 * sw)
        x = v.astype(np.float64) / float(1 << (8 * sw - 1))
    else:
        raise AssetError(f"{path}: samples of {sw} bytes")
    x = x.reshape(-1, ch).mean(axis=1)                      # mono
    if rate is None:
        rate = fr
        while rate > RATE_MAX:
            rate //= 2
    if not 6 <= rate <= RATE_MAX:
        raise AssetError(f"--rate: 6-{RATE_MAX} Hz")
    if rate != fr:
        if rate < fr:                                       # a box filter against aliasing
            k = int(round(fr / rate))
            if k > 1:
                x = np.convolve(x, np.ones(k) / k, mode="same")
        n = int(len(x) * rate / fr)
        x = np.interp(np.arange(n) * fr / rate, np.arange(len(x)), x)
    if normalize and len(x) and np.abs(x).max() > 0:
        x = x / np.abs(x).max()
    s = np.clip(np.round(x * 127.0), -128, 127).astype(np.int64)
    if len(s) > FILE_MAX:
        raise AssetError(f"{path}: {len(s)} samples at {rate} Hz, a file holds {FILE_MAX} "
                         f"({FILE_MAX / rate:.1f} s); --rate lower, or a shorter sound")
    if not len(s):
        raise AssetError(f"{path}: no samples")
    return rate, bytes(int(v) & 0xFF for v in s)


# ------------------------------------------------------------------- main
def put(files, target, o):
    """The files to TARGET (sdcard.py put --data), through temporary files."""
    import sdcard
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        for fn, data in files:
            p = os.path.join(d, fn.replace(".", "_"))
            open(p, "wb").write(data)
            argv = [target, "put", p, fn, "--data"]
            if o.flash:
                argv += ["--flash", "--board", o.board]
            if o.force:
                argv += ["--force"]
            if sdcard.main(argv):
                raise AssetError(f"{fn}: could not be put on {target}")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Pictures and sounds for GLOAD, PLOAD and SLOAD "
                                 "(the Tang Nano 20K's BASIC)")
    ap.add_argument("kind", choices=("png", "wav"))
    ap.add_argument("file")
    ap.add_argument("name", help="the file's name for the BASIC (png: 12 characters at most)")
    ap.add_argument("target", nargs="?", help="where to put it (as tools/sdcard.py's TARGET)")
    ap.add_argument("--first", type=int, default=16, help="png: the first colour (16)")
    ap.add_argument("--colors", type=int, help="png: colours (all from --first on)")
    ap.add_argument("--rate", type=int, help="wav: the rate in Hz")
    ap.add_argument("--normalize", action="store_true", help="wav: the loudest sample at 127")
    ap.add_argument("--out", help="a folder for the files on the PC")
    ap.add_argument("--flash", action="store_true", help="TARGET is a flash image")
    ap.add_argument("--board", default="tang20k", help="--flash: its board (tang20k)")
    ap.add_argument("--force", action="store_true", help="write on a target that does not look ours")
    o = ap.parse_args(argv)
    try:
        if o.kind == "png":
            w, h, pix, pal = png(o.file, o.first, o.colors)
            files, basic = png_files(o.name, w, h, pix, o.first, pal)
            what = f"{w} x {h}, {len(pal)} colours from {o.first}, {len(files) - 1} file(s)"
        else:
            rate, data = wav(o.file, o.rate, o.normalize)
            files = [(check_name(o.name), data)]
            basic = [f'SLOAD n,"{files[0][0]}",{rate}']
            what = f"{len(data)} samples at {rate} Hz ({len(data) / rate:.2f} s)"
        if o.target is None or o.out:
            d = o.out or os.path.dirname(os.path.abspath(o.file))
            os.makedirs(d, exist_ok=True)
            for fn, data in files:
                open(os.path.join(d, fn), "wb").write(data)
            print(f"{o.file}: {what}: in {d}")
        if o.target:
            put(files, o.target, o)
            print(f"{o.file}: {what}: on {o.target}")
        print(":".join(basic))
        return 0
    except AssetError as e:
        print(f"assets: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
