"""TILEMAP, TPUT, PAINT, GSAVE and PSAVE in the BASIC (test "emu_gfx").

On the emulator's Tang Nano 20K, with a card for the files, the BASIC typed on the
keyboard and read back with PIXEL (and the palette with DEEK of PALDAT):
  - two 8 x 8 tiles drawn on page 1, a 2 x 2 map built with TPUT below the pages,
    TILEMAP onto page 0, then again with a fine scroll of 4 pixels;
  - PAINT up to a border (the inside of a square drawn with LINE) and of the area
    of a colour (the outside, within a CLIP);
  - GSAVE of that square and GLOAD of it elsewhere;
  - PSAVE of a colour, changed, PLOAD back; PSAVE of the whole palette.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

PALIDX, PALDAT = 0o176072 - 0x10000, 0o176074 - 0x10000

# (session: the lines typed, and what the screen must show, in order; a line
# ending with "~" gets more time after it)
SESSIONS = [
    (["SCREEN 1:PAGE 1,0:BOX 0,0,8,8,5:BOX 8,0,8,8,9:PAGE 0,0",
      "TPUT 0,960,1:TPUT 2,960,0:TPUT 0,961,0:TPUT 2,961,1",
      "TILEMAP 0,960,0,240,0,0,16,16",
      'PRINT "A";PIXEL(1,1);PIXEL(9,1);PIXEL(1,9);PIXEL(9,9)',
      "GCLS 0:TILEMAP 0,960,0,240,0,0,16,16,4,0",
      'PRINT "B";PIXEL(3,1);PIXEL(5,1)'],
     ["A 9  5  5  9", "B 9  5"]),
    (["SCREEN 1:LINE 50,50,70,50,7:LINE 70,50,70,70,7",
      "LINE 70,70,50,70,7:LINE 50,70,50,50,7",
      'PAINT 60,60,12,7:PRINT "C";PIXEL(60,60);PIXEL(51,51);PIXEL(50,50)~',
      "CLIP 30,30,90,90:PAINT 40,40,3:CLIP~",
      'PRINT "D";PIXEL(40,40);PIXEL(30,30);PIXEL(90,90);PIXEL(60,60);PIXEL(29,29)',
      'GSAVE "SD:BOX",50,50,21,21:GCLS 0:GLOAD "SD:BOX",100,100,21~',
      'PRINT "E";PIXEL(110,110);PIXEL(100,100);PIXEL(99,99)'],
     ["C 12  12  7", "D 3  3  3  12  0", "E 12  7  0"]),
    (["PALETTE 200,255,128,0:PSAVE \"SD:PAL\",200,1:PALETTE 200,0,0,0",
      f'PLOAD "SD:PAL":DOKE {PALIDX},200:PRINT "F";DEEK({PALDAT})',
      'PSAVE "SD:ALL":PRINT "G"~'],
     [f"F {(31 << 10) | (16 << 5)}", "G"]),
]


def keys(lines):
    import emu
    out = []
    for ln in lines:
        slow = ln.endswith("~")
        out.append(emu.keys_to_ps2(ln.rstrip("~") + "\n") + (" P" * 20 if slow else ""))
    return " ".join(out)


def check(d):
    import emu
    import sdcard
    os.makedirs(d, exist_ok=True)
    img = os.path.join(d, "card.img")
    if os.path.exists(img):
        os.remove(img)
    if sdcard.main(["create", img, "8"]):
        print("FAIL: emu_gfx: the card")
        return False
    exe = emu.build(quiet=True)
    path = emu.machine_path("tang20k")
    args = emu.prepare(path, os.path.join(d, "tang20k"), sd=False)
    n = 0
    for lines, screen in SESSIONS:
        for k in lines:
            if len(k) > 79:
                raise ValueError(f"line too long for the editor: {k}")
        r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "40", "--screen",
                                           "--sd", img, "--ps2", keys(lines), path],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=600)
        text = "".join(x.ljust(40)[:40] for x in r.stdout.splitlines())
        pos = 0
        for e in screen:
            k = text.find(e, pos)
            if k < 0 or "?" in text[pos:k]:
                print(f"FAIL: emu_gfx: missing {e!r} on the screen\n"
                      + "\n".join(r.stdout.splitlines()) + r.stderr[-300:])
                return False
            pos = k + len(e)
            n += 1
    if sdcard.main([img, "dir"]):
        print("FAIL: emu_gfx: the card's directory")
        return False
    print(f"PASS: TILEMAP, TPUT, PAINT, GSAVE and PSAVE ({n} checks)")
    return True


if __name__ == "__main__":
    sys.exit(0 if check(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "emu_gfx"))
             else 1)
