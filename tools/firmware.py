"""Firmware image for the flash of a board (sw/monitor/boot.s).

The ROM reads it from the flash on CS1 of the SPI, at the address of the SoC
description ([flash] firmware: 0 on the Tang Nano 9K, FL_FW; 0x200000 on the
Tang Nano 20K and the Tang Primer 20K):
  +0  FW_MAG (050165, "uP")      +6  entry point
  +2  load address                +10 sum of the words (modulo 2^16)
  +4  number of words             +12 the words
All in 16-bit words, low byte first.

  image(words, entry) -> bytes   (words: {address: word}, contiguous or not:
                                   gaps between the first and last are filled with 0)
  layout(board) -> Layout         the flash of socs/<board>.toml: size, firmware,
                                   first slot and slots (the files of the firmware)
  build(board) -> Built           the boot image (the BASIC): words, symbols, entry
  px_words(path) -> Px            an executable (.px) as words for a boot image

The BASIC is an executable (docs/toolchain.md §5): sw/basic/ linked with the
modules of libsys (sw/libsys/) it uses, each source assembled into an object
(as11 -o) with the board's symbols (sw/socs/<board>/), libsys into a library
(ar11), all linked into build/<board>/basic/basic.px (ld11). The boot image is
that executable in the ROM's format (px_words, image): the ROM copies it and
jumps to its entry. docs/toolchain.md §6, §7.
"""
import os
import subprocess
from collections import namedtuple

from buildlock import one_at_a_time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
LIBSYS_DIR = os.path.join(ROOT, "sw", "libsys")
BASIC_DIR = os.path.join(ROOT, "sw", "basic")
LIBSYS = ["sys.s", "emt.s", "editor.s", "screen.s", "keyboard.s", "keymaps.s", "stcore.s",
          "xmem.s", "sound.s", "gfx.s", "samples.s", "exec.s"]
BASIC = ["start.s", "basic.s", "bexpr.s", "bvar.s", "bio.s", "bplay.s", "storage.s", "bxmem.s",
         "bgfx.s", "bsample.s", "tail.s"]                  # (tail.s: last, its .data)
BASE = 0o1000
ROM_HIT = 0o17772               # what the old ROMs wrote over: 017772-017776

Built = namedtuple("Built", "words sym entry image dir px")
Px = namedtuple("Px", "words entry stack flags")


class BuildError(Exception):
    pass


def sources():
    """Every source of the boot image (for knowing when to build it again)."""
    import glob
    return [f for d in (LIBSYS_DIR, os.path.join(LIBSYS_DIR, "obj"), BASIC_DIR)
            for f in glob.glob(os.path.join(d, "*.*"))]


@one_at_a_time(lambda board="tang9k", d=None, *a, **k: d or os.path.join(ROOT, "build", board, "basic"))
def build(board="tang9k", d=None, order=None, soc_dir=None):
    """The boot image of a board, built into d (build/<board>/basic by default),
    with the SoC's symbols of soc_dir (sw/socs/<board> by default).
    order: the objects in this order instead (a list of file names of both
    directories), without the library (for comparing layouts)."""
    import asm11
    d = d or os.path.join(ROOT, "build", board, "basic")
    os.makedirs(d, exist_ok=True)
    inc = [soc_dir or os.path.join(ROOT, "sw", "socs", board), LIBSYS_DIR, BASIC_DIR,
           asm11.INCLUDE_DIR]
    objs = {}
    for f in LIBSYS + BASIC:                    # (libsys: its objects are obj/<module>.s)
        src = os.path.join(LIBSYS_DIR, "obj", f) if f in LIBSYS else os.path.join(BASIC_DIR, f)
        o = os.path.join(d, f[:-2] + ".o")
        cmd = [asm11.tool("as11"), "-o", o, "-l", o[:-2] + ".lst"]
        for i in inc:
            cmd += ["-I", i]
        r = subprocess.run(cmd + [src], capture_output=True, text=True)
        if r.returncode:
            raise BuildError(r.stderr.strip())
        objs[f] = o
    if order:
        inputs = [objs[f] for f in order]
    else:
        lib = os.path.join(d, "libsys.a")
        if os.path.exists(lib):
            os.remove(lib)
        r = subprocess.run([asm11.tool("ar11"), "c", lib] + [objs[f] for f in LIBSYS],
                           capture_output=True, text=True)
        if r.returncode:
            raise BuildError(r.stderr.strip())
        inputs = [objs[f] for f in BASIC] + [lib]
    px, sym, mp = (os.path.join(d, n) for n in ("basic.px", "basic.sym", "basic.map"))
    r = subprocess.run([asm11.tool("ld11"), "--base", f"{BASE:o}", "-o", px, "--sym", sym,
                        "-M", mp] + inputs, capture_output=True, text=True)
    if r.returncode:
        raise BuildError(r.stderr.strip())
    try:
        x = px_words(px)
    except ValueError as e:
        raise BuildError(str(e))
    words = x.words
    syms = {}
    for line in open(sym, encoding="utf-8"):
        name, v = line.split()
        syms[name] = int(v, 8)
    # The ROMs before 2026-12-04 wrote over 017772-017776 while copying the image
    # (their stack was at 020000): start.s puts those words back from rom_fix
    fix = syms.get("ROM_FIX")
    if fix is not None and ROM_HIT in words:
        words[fix] = 1
        for k in range(3):
            words[fix + 2 + 2 * k] = words.get(ROM_HIT + 2 * k, 0)
    return Built(words, syms, x.entry, image(words, x.entry), d, px)


def px_words(path):
    """The executable at path (toolchain/src/obj.h) as {address: word}: its
    resident segments, the part of each not in the file (bss) as zeros, for a
    boot image (the ROM zeroes nothing). Its sum is checked; a banked segment
    cannot be in a boot image (the ROM maps nothing)."""
    data = open(path, "rb").read()

    def w(i):
        return data[i] | (data[i + 1] << 8)
    if len(data) < 16 or data[:4] != b"uPX1" or w(4) != 1:
        raise ValueError(f"{path}: not an executable (uPX1, version 1)")
    flags, entry, stack, nseg, want = w(6), w(8), w(10), w(12), w(14)
    words, total = {}, 0
    for k in range(nseg):
        h = 16 + 12 * k
        addr, fsize, msize, bank = w(h), w(h + 2), w(h + 4), w(h + 6)
        off = w(h + 8) | (w(h + 10) << 16)
        if bank:
            raise ValueError(f"{path}: segment {k} is in bank {bank}: a boot image "
                             "holds only resident segments")
        seg = data[off:off + fsize]
        if len(seg) != fsize:
            raise ValueError(f"{path}: segment {k} goes past the end of the file")
        if addr & 1:
            raise ValueError(f"{path}: segment {k} at an odd address")
        for i in range(0, max(fsize, msize), 2):
            v = (seg[i] if i < fsize else 0) | ((seg[i + 1] if i + 1 < fsize else 0) << 8)
            if i < fsize:
                total += v
            words[addr + i] = v
    if total & 0xFFFF != want:
        raise ValueError(f"{path}: its sum does not match")
    return Px(words, entry, stack, flags)

FL_FW = 0x000000                # the Tang Nano 9K's (layout gives a board's)
FW_MAG = 0o050165
BOARDS = ("tang9k", "tang20k", "primer20k")   # the boards with a flash ([flash] in their description)

Layout = namedtuple("Layout", "size fw slots nslots")


def layout(board="tang9k"):
    import socgen
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    s = socgen.Soc(os.path.join(root, "socs", board + ".toml"))
    if not s.flash:
        raise ValueError(f"{board}: its description has no [flash]")
    return Layout(s.fl_size, s.fl_fw, s.fl_slots, s.fl_nslots)


def image(words, entry):
    if not words:
        raise ValueError("empty firmware")
    lo, hi = min(words), max(words)
    data = [words.get(a, 0) for a in range(lo, hi + 2, 2)]
    head = [FW_MAG, lo, len(data), entry, sum(data) & 0xFFFF]
    out = bytearray()
    for w in head + data:
        out += bytes((w & 0xFF, w >> 8))
    return bytes(out)
