"""Reel (test "reel"): the demonstration of sw/demos/reel, a film in the extra
memory played by the GPU's DMA, run with --exec on the emulator's Tang Nano
20K and Tang Primer 20K.

Built with -D DEBUG and SHOWN=240 (held at its 240th frame shown, 8 s of the
film), at 30 s:
  - its 64 frames (1200 KB) made in the extra memory, past 4 MB (MAPX5);
  - its checks passed: every frame's sum read back through the mapping and
    words of it through libsys's banks (MEMORY OK), a frame to the VRAM and
    back by DMAIN and DMAOUT (DMA OK);
  - the film in the picture: its frame within the screen, in many colours;
  - the same screen and picture on both boards (but the frames dropped);
  - and run from the BASIC of the Tang Nano 20K (RUN "SD:REEL"), where the film
    lies below 4 MB and the BASIC has left the GPU's CLIP on its drawing page:
    its checks passed too (Reel sets CLIP to the whole VRAM: the second page
    and the DMA's check, past that page, were cut on the board, 2026-12-12).

  python sim/reel_check.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import emulate, game_build, read_bmp  # noqa: E402

BOARDS = ("tang20k", "primer20k")
SHOWN = 240


def check(d):
    import asm11
    import images
    build = game_build(os.path.join(ROOT, "sw", "demos", "reel"))
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("tang20k")                     # (with cc11's run-time)
    px = build.build(os.path.join(d, "reel.px"), ["DEBUG", f"SHOWN={SHOWN}"], quiet=True)
    bad, info = [], []
    screens = {}
    for board in BOARDS:
        screens[board] = emulate(d, board, px, 30, shot=os.path.join(d, f"reel_{board}.bmp"))
    lines = screens[BOARDS[0]]
    text = "\n".join(lines)
    m = re.search(r"FRAMES (\d+) OF 160 X 120,\s+(\d+) KB", text)
    if not m or int(m.group(1)) != 64:
        bad.append(f"the reel: {m.group(0) if m else 'no FRAMES line'}")
    m = re.search(r"FROM ([0-9A-F]{6}) TO ([0-9A-F]{6})", text)
    if not m or int(m.group(2), 16) < 0x400000:
        bad.append(f"the reel's place: {m.group(0) if m else 'none'} (not past 4 MB)")
    else:
        info.append(f"at {m.group(1)}-{m.group(2)}")
    for want in ("MEMORY OK", "DMA OK"):
        if want not in re.sub(r"\s+", " ", text):
            bad.append(f"no {want!r}")
    m = re.search(r"S(\d{5}) F(\d+)", text)
    if not m or int(m.group(1)) != SHOWN:
        bad.append(f"the frames shown: {m.group(0) if m else 'none'}")
    for board in BOARDS[1:]:
        a = [re.sub(r"F\d+", "F", x) for x in screens[BOARDS[0]]]
        b = [re.sub(r"F\d+", "F", x) for x in screens[board]]
        if a != b:
            bad.append(f"{board}'s screen is not the {BOARDS[0]}'s")
    first = read_bmp(os.path.join(d, f"reel_{BOARDS[0]}.bmp"))
    for board in BOARDS[1:]:
        if read_bmp(os.path.join(d, f"reel_{board}.bmp"))[:28 * 16] != first[:28 * 16]:
            bad.append(f"{board}'s picture is not the {BOARDS[0]}'s")
    # the film: 160 x 120 pixels of the bitmap at (80, 48), doubled in the picture
    film = [px for y in range(96, 96 + 240) for px in first[y][160:160 + 320]]
    colours = len(set(film))
    dark = sum(1 for p in film if max(p) < 40)
    if colours < 32 or dark > len(film) // 2:
        bad.append(f"the film: {colours} colours, {dark} of {len(film)} pixels dark")
    info.append(f"the film in {colours} colours")

    # from the BASIC: the film where the BASIC leaves room, CLIP as it leaves it
    import utils_check
    img = utils_check.card(d, "tang20k", [(px, "REEL", False)])
    lines = utils_check.emulate(d, "tang20k", img, ['RUN "SD:REEL"\n', "P", "P"], 40)
    text = re.sub(r"\s+", " ", "\n".join(lines))
    for want in ("MEMORY OK", "DMA OK"):
        if want not in text:
            bad.append(f"from the BASIC: no {want!r}")
    m = re.search(r"FROM ([0-9A-F]{6}) TO ([0-9A-F]{6})", text)
    if m:
        info.append(f"from the BASIC at {m.group(1)}-{m.group(2)}")
    else:
        bad.append("from the BASIC: no FROM line")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Reel (64 frames in the extra memory, its checks, the film by DMA on "
          f"{len(BOARDS)} boards): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "reel")) else 1)
