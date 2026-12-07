"""The boot image (the BASIC: sw/basic/ with sw/libsys/) on the board SoC (sim/tb/tb_firmware.v);
with board "tang9k", on the Tang Nano 9K SoC (the RAM in the PSRAM model, the
firmware at the flash address of its description).

gen(dir): assembles the board ROM and builds the boot image (firmware.build: it goes
to fw.hex, for the flash), and writes to keys.hex what is typed: scan codes from set 2 with
the Spanish layout. check(dir): reads screen.txt (the screen dump) and compares
the rows with the expected ones.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import firmware  # noqa: E402
import font  # noqa: E402
import mkrom  # noqa: E402
import socgen  # noqa: E402
import keyboard  # noqa: E402

ROM = os.path.join(ROOT, "sw", "monitor", "xyloni.s")


def soc(board):
    return os.path.join(ROOT, "socs", board + ".toml")


def inc(board):
    return os.path.join(ROOT, "sw", "socs", board)


_BUILT = {}


def build(board):
    """The boot image of a board (firmware.build), built once per run."""
    if board not in _BUILT:
        _BUILT[board] = firmware.build(board, os.path.join(HERE, "build", "basic_" + board))
    return _BUILT[board]

SHIFT, ALTGR_E0, CAPS = 0x12, 0x11, 0x58
ENTER, BACKSPACE = 0x5A, 0x66
LEFT, RIGHT, DELETE, INSERT = 0x6B, 0x74, 0x71, 0x70      # with E0


def sources(board="xyloni"):
    mem = {"xyloni": ["sim/tb/sram_23aa02m.v"],
           "tang9k": ["rtl/periph/updp11_psram_phy.v", "sim/tb/hyperram_w955.v"],
           "tang20k": ["sim/tb/sdram_gw2ar.v"],
           "primer20k": ["sim/tb/ddr3_user_model.v", "rtl/usb/ulpi_kbd_host.v",
                         "rtl/usb/usbkbd_rom.v", "sim/tb/ulpi_kbd_model.v"]}[board]
    return socgen.Soc(soc(board)).rtl_files() + mem + ["sim/tb/spi_flash_model.v",
                                                       "sim/tb/tb_firmware.v"]


# ------------------------------------------------------------ typing
def key(code, ext=False):
    p = [0xE0] if ext else []
    return p + [code] + p + [0xF0, code]


def with_mod(mod, inner, ext=False):
    p = [0xE0] if ext else []
    return p + [mod] + inner + p + [0xF0, mod]


def text(s):
    """Keyboard bytes that type s with the Spanish layout."""
    t = keyboard.tables()
    n, sh, ag = t["TK_ESN"], t["TK_ESS"], t["TK_ESA"]
    acute = {"á": "a", "é": "e", "í": "i", "ó": "o", "ú": "u"}
    out = []
    for ch in s:
        if ch in acute:
            out += key(0x52) + text(acute[ch])
            continue
        c = keyboard.code(ch)
        if c in n:
            out += key(n.index(c))
        elif c in sh:
            out += with_mod(SHIFT, key(sh.index(c)))
        elif c in ag:
            out += with_mod(ALTGR_E0, key(ag.index(c)), ext=True)
        else:
            raise ValueError(f"cannot type {ch!r}")
    return out


LONG = "0123456789" * 4 + "abcde"
P = 'PRINT "'

SCRIPT = (text(P + 'hola"') + key(ENTER)
          + text(P + 'ñé!@"') + key(ENTER)
          + text(P + "abc") + key(LEFT, True) + key(LEFT, True) + key(DELETE, True)
          + key(ENTER)
          + text(P + LONG + '"') + key(ENTER)
          + text(P + 'Hola"') + key(ENTER)
          + text(P) + key(CAPS) + text("abc") + key(CAPS) + text('d"') + key(ENTER))

READY = "READY."
EXPECTED = ["uPDP-11 BASIC",
            None,                       # "NNNNN BYTES FREE"
            READY,
            P + 'hola"', "hola", READY,
            P + 'ñé!@"', "ñé!@", READY,
            P + "ac", "ac", READY,
            (P + LONG + '"')[:40], (P + LONG + '"')[40:], LONG[:40], LONG[40:], READY,
            P + 'Hola"', "Hola", READY,
            P + 'ABCd"', "ABCd", READY]

# (row, column, color)
COLORS = [(0, 0, 0x1E), (4, 0, 0x1F)]

# With a GPU (the Tang Nano 20K and the Tang Primer 20K): drawing, and PIXEL reading
# it back (the blitter, then a DMAOUT through the cache)
GPU_BOARDS = ("tang20k", "primer20k")
GFX = ["BOX 9,9,20,20,77:PRINT PIXEL(15,15)", "CIRCLE 99,99,30,9:PRINT PIXEL(99,69)"]
GFX_EXPECTED = [GFX[0], " 77", READY, GFX[1], " 9", READY]     # (the screen is full then)


# ------------------------------------------------------------ the USB keyboard (Primer 20K)
def usb_reports(codes):
    """The PS/2 bytes as the reports of a USB keyboard that would give them through
    rtl/usb's host (its own table, read from rtl/usb/usbkbd.s): one report per key
    pressed or released."""
    import re
    src = open(os.path.join(ROOT, "rtl", "usb", "usbkbd.s"), encoding="utf-8").read()
    inv = {}
    for u, v in re.findall(r"^\.tab\s+0x([0-9A-F]{2}),\s*0x([0-9A-F]{3})", src, re.M):
        if int(u, 16) < 0xE0:
            inv.setdefault(int(v, 16), int(u, 16))
    mods = {0x014: 0, 0x012: 1, 0x011: 2, 0x11F: 3, 0x114: 4, 0x059: 5, 0x111: 6, 0x127: 7}
    out, held, m, ext, brk = [], [], 0, False, False
    for b in codes:
        if b == 0xE0:
            ext = True
            continue
        if b == 0xF0:
            brk = True
            continue
        c = (0x100 if ext else 0) | b
        ext = False
        if c in mods:
            m = (m & ~(1 << mods[c])) if brk else (m | (1 << mods[c]))
        else:
            u = inv[c]
            if brk:
                held.remove(u)
            elif u not in held:
                held.append(u)
        brk = False
        k = (held + [0] * 6)[:6]
        out.append(m | sum(x << (16 + 8 * i) for i, x in enumerate(k)))
    return out


def script(board):
    s = SCRIPT
    if board in GPU_BOARDS:
        for line in GFX:
            s = s + text(line) + key(ENTER)
    return s


def expected(board):
    return EXPECTED + (GFX_EXPECTED if board in GPU_BOARDS else [])


def gen(d, board="xyloni"):
    os.makedirs(d, exist_ok=True)
    mkrom.build(ROM, 0o174000, 512, os.path.join(d, "rom"), [inc(board)])
    img = build(board).image
    with open(os.path.join(d, "fw.hex"), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in img))
    with open(os.path.join(d, "keys.hex"), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in script(board)))
    if board == "primer20k":
        with open(os.path.join(d, "usb.hex"), "w", newline="\n") as f:
            f.write("".join(f"{r:016x}\n" for r in usb_reports(script(board))))
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    print(f"firmware: {len(img) - 10} bytes; {len(script(board))} keyboard bytes")
    return []


def read_screen(d):
    ch = [[0] * 40 for _ in range(30)]
    co = [[0] * 40 for _ in range(30)]
    for line in open(os.path.join(d, "screen.txt")):
        f, c, a, b = line.split()
        ch[int(f)][int(c)] = int(a, 16)
        co[int(f)][int(c)] = int(b, 16)
    return ch, co


def row_text(row):
    inv = {v: k for k, v in keyboard.ES.items()}
    s = "".join(inv.get(c, chr(c)) for c in row)
    return s.rstrip(" ")


def check(d, board="xyloni"):
    path = os.path.join(d, "screen.txt")
    if not os.path.isfile(path):
        print("FAIL: no screen dump")
        return False
    ch, co = read_screen(d)
    ok = True
    for i, want in enumerate(expected(board)):
        got = row_text(ch[i])
        if want is None:
            if not got.endswith(" BYTES FREE"):
                print(f"FAIL: row {i}: {got!r}")
                ok = False
            continue
        if got != want:
            print(f"FAIL: row {i}: {got!r}, expected {want!r}")
            ok = False
    for i in range(len(expected(board)) + 1, 30):
        if row_text(ch[i]):
            print(f"FAIL: row {i} is not blank: {row_text(ch[i])!r}")
            ok = False
    for f, c, want in COLORS:
        if co[f][c] != want:
            print(f"FAIL: color at ({f}, {c}): {co[f][c]:02X}, expected {want:02X}")
            ok = False
    if ok:
        print(f"PASS: firmware (console and BASIC{', ' + board if board != 'xyloni' else ''})")
    return ok
