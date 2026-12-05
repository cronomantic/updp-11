"""Pixel art and sounds written as text, to C tables for a program of the
uPDP-11's GPU and sound by samples (docs/gpu.md, docs/audio.md), and the
user-defined characters of the text screen (docs/soc.md section 8.6).

Usage:
  python tools/pixart.py ART.txt [-o OUT] [--png SHEET.png] [--wav DIR]

OUT names the two files written, OUT.c and OUT.h (by default, ART without its
extension). With --png, a picture of the sheet (each pixel 3 x 3) to look at;
with --wav, each sound as a WAV file in DIR, to listen to.

The art file is text; ';' starts a comment, blank lines separate entries.

  palette FIRST             the colours' numbers start at FIRST (16 by
                            default: the text's 16 colours stay as they are)
  colour C RRGGBB [NAME]    the character C is that colour (hex, 8 bits a
                            component); '.' is always colour 0, the one BLIT
                            and the tiles leave out (transparent). With a
                            NAME, OUT.h gives its number as COL_NAME
  sheet X Y                 where the program will put the sheet in the VRAM
                            (written to OUT.h as ART_SHEET_X, ART_SHEET_Y)
  tile NAME                 an 8 x 8 tile: the 8 rows that follow
  sprite NAME               a picture: the rows that follow, up to a blank
                            line; every row as wide as the first
  char NAME [INK [PAPER]]   a user-defined character: the 8 rows that
                            follow, 8 dots each, '#' the ink and '.' the
                            paper; INK and PAPER are the text's colours
                            (0-15; 15 and 0 by default), for its CELL_NAME
  bits NAME                 a bitmap for a program to shift and draw into
                            characters itself: the rows that follow, up to a
                            blank line, '#' and '.', as wide as a multiple
                            of 8
  tone NAME                 a sound for the square-wave voice (docs/soc.md
                            section 8.8): the lines that follow, up to a
                            blank line, each a step of it:
      note F FRAMES [V]       F Hz for FRAMES 60ths of a second, volume V
                              (0-15, 12 by default)
      sweep F0 F1 FRAMES [V0 [V1]]   sliding from F0 to F1 (exponentially),
                              the volume from V0 to V1
      noise F0 F1 FRAMES [V0 [V1]]   a random F0-F1 every frame (the square
                              wave's noise), the volume from V0 to V1
      rest FRAMES             silence
      mml TEXT                notes as BASIC's PLAY has them (docs/basic.md):
                              T tempo, O octave, L length, V volume (0-15),
                              < >, A-G with # + -, a length and dots, R; each
                              note sounds 7/8 of its length
  sound NAME RATE SECONDS   a sound by synthesis: the lines that follow, each
                            "key value...", up to a blank line:
      wave square|saw|triangle|sine|noise   (square by default)
      freq F0 [F1]          Hz, sliding from F0 to F1 (exponentially)
      volume V              0-1 (1 by default)
      attack S              seconds to full volume (0 by default)
      decay exp|linear      how it fades after the attack (exp by default)
      noise N               0-1: that much white noise mixed in
      crush N               the noise held N samples (a rougher sound)
      seed N                the noise's own seed (sounds are reproducible)

The sheet is 256 pixels wide: the tiles first, 32 to a row (as TILEMAP wants
them, docs/gpu.md section 5), then the sprites, packed in rows by height.
The characters take the codes C0-FF in their order (64 at most).

OUT.h gives, for each tile, TILE_NAME (its number); for each sprite,
SPR_NAME_X, SPR_NAME_Y, SPR_NAME_W, SPR_NAME_H (in the VRAM: the sheet's
place added); for each sound, SND_NAME (its number), and the tables:
  ART_PAL_FIRST, ART_PAL_N, art_pal[]       the colours, 5-5-5
  ART_SHEET_W, ART_SHEET_H, art_sheet[]     the sheet, one byte a pixel, two
                                            a word (the low byte first: as
                                            the GPU's WRITE takes them)
  ART_SND_N, art_snd_off[], art_snd_len[], art_snd_rate[], art_snd[]
                                            the sounds, signed bytes two a
                                            word in the same way, one after
                                            the other, each from a word
                                            (art_snd_off: in bytes)
  ART_BITS_N, art_bits[]                    the bitmaps: each row's bytes in
                                            turn, the leftmost dot in bit 7;
                                            BITS_NAME is the bitmap
                                            (art_bits + its start),
                                            BITS_NAME_W its bytes a row and
                                            BITS_NAME_H its rows
  ART_TONES_N, art_tones[]                  the tones: steps of three words
                                            (FRQ, VOL, frames), each tone
                                            ending in 0, 0, 0; TONE_NAME is
                                            the tone (art_tones + its start)
  ART_CHARS_N, art_chars[]                  the characters: 8 bytes each,
                                            the top row first, the leftmost
                                            dot in bit 7 (as UDAT takes them)
and, for each character, CH_NAME (its code) and CELL_NAME (the screen's word:
the code, the ink in bits 11-8, the paper in 15-12). A table is only written
when there is something in it (with its count, and its macros).
"""

import argparse
import math
import os
import random
import re
import struct
import sys

SHEET_W = 256
TILE = 8
CHAR0, CHARS = 0o300, 64
WAVES = ("square", "saw", "triangle", "sine", "noise")
STEP_HZ = 1562500               # the square voice: f = STEP_HZ / (FRQ + 1)


class ArtError(Exception):
    pass


class Art:
    def __init__(self):
        self.first = 16
        self.colours = {}           # char -> (r, g, b)
        self.order = []             # chars in the order of their colours
        self.names = {}             # char -> the colour's name (COL_NAME)
        self.sheet_xy = (0, 0)
        self.tiles = []             # (name, rows)
        self.sprites = []           # (name, rows)
        self.sounds = []            # (name, rate, seconds, {key: [values]})
        self.chars = []             # (name, rows, ink, paper)
        self.tones = []             # (name, [(frq, vol, frames)])
        self.bits = []              # (name, rows)


def c_name(name, where):
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*", name):
        raise ArtError(f"{where}: {name!r} is not a name (letters, digits, _)")
    return name.upper()


def read(path):
    """The art file, as an Art."""
    art = Art()
    with open(path, encoding="utf-8") as f:
        lines = [l.split(";", 1)[0].rstrip() for l in f]
    names = set()
    i = 0

    def block(start, where):
        """The lines from start up to a blank one."""
        rows = []
        j = start
        while j < len(lines) and lines[j].strip():
            rows.append(lines[j].strip())
            j += 1
        if not rows:
            raise ArtError(f"{where}: no lines")
        return rows, j

    while i < len(lines):
        line = lines[i].strip()
        where = f"{path}:{i + 1}"
        i += 1
        if not line:
            continue
        w = line.split()
        if w[0] == "palette" and len(w) == 2:
            art.first = int(w[1])
            if not 1 <= art.first <= 255:
                raise ArtError(f"{where}: palette 1-255")
        elif w[0] == "colour" and len(w) in (3, 4) and len(w[1]) == 1:
            c, rgb = w[1], w[2]
            if len(w) == 4:
                art.names[c] = c_name(w[3], where)
            if c == "." or c in art.colours:
                raise ArtError(f"{where}: {c!r} again")
            if not re.fullmatch(r"[0-9A-Fa-f]{6}", rgb):
                raise ArtError(f"{where}: {rgb!r}: RRGGBB in hex")
            art.colours[c] = tuple(int(rgb[k:k + 2], 16) for k in (0, 2, 4))
            art.order.append(c)
        elif w[0] == "sheet" and len(w) == 3:
            art.sheet_xy = (int(w[1]), int(w[2]))
        elif w[0] in ("tile", "sprite") and len(w) == 2:
            name = c_name(w[1], where)
            if (w[0], name) in names:
                raise ArtError(f"{where}: {name} again")
            names.add((w[0], name))
            rows, i = block(i, where)
            width = len(rows[0])
            if any(len(r) != width for r in rows):
                raise ArtError(f"{where}: {name}: rows of different widths")
            if w[0] == "tile" and (width != TILE or len(rows) != TILE):
                raise ArtError(f"{where}: {name}: a tile is 8 x 8")
            if width > SHEET_W:
                raise ArtError(f"{where}: {name}: wider than the sheet")
            for r in rows:
                for ch in r:
                    if ch != "." and ch not in art.colours:
                        raise ArtError(f"{where}: {name}: {ch!r} has no colour")
            (art.tiles if w[0] == "tile" else art.sprites).append((name, rows))
        elif w[0] == "char" and 2 <= len(w) <= 4:
            name = c_name(w[1], where)
            if ("char", name) in names:
                raise ArtError(f"{where}: {name} again")
            names.add(("char", name))
            ink, paper = (int(v) for v in (w[2:] + ["15", "0"][len(w) - 2:])[:2])
            if not (0 <= ink <= 15 and 0 <= paper <= 15):
                raise ArtError(f"{where}: {name}: the colours are 0-15")
            rows, i = block(i, where)
            if len(rows) != 8 or any(len(r) != 8 or set(r) - set("#.") for r in rows):
                raise ArtError(f"{where}: {name}: a character is 8 rows of 8 '#' or '.'")
            if len(art.chars) == CHARS:
                raise ArtError(f"{where}: more than {CHARS} characters")
            art.chars.append((name, rows, ink, paper))
        elif w[0] == "bits" and len(w) == 2:
            name = c_name(w[1], where)
            if ("bits", name) in names:
                raise ArtError(f"{where}: {name} again")
            names.add(("bits", name))
            rows, i = block(i, where)
            if (len(rows[0]) % 8 or any(len(r) != len(rows[0]) for r in rows) or
                    any(set(r) - set("#.") for r in rows)):
                raise ArtError(f"{where}: {name}: rows of '#' and '.', as wide as a multiple of 8")
            art.bits.append((name, rows))
        elif w[0] == "tone" and len(w) == 2:
            name = c_name(w[1], where)
            if ("tone", name) in names:
                raise ArtError(f"{where}: {name} again")
            names.add(("tone", name))
            rows, i = block(i, where)
            art.tones.append((name, tone_steps(rows, len(art.tones), f"{where}: {name}")))
        elif w[0] == "sound" and len(w) == 4:
            name = c_name(w[1], where)
            if ("sound", name) in names:
                raise ArtError(f"{where}: {name} again")
            names.add(("sound", name))
            rate, secs = int(w[2]), float(w[3])
            if not 1000 <= rate <= 48000 or not 0 < secs <= 5:
                raise ArtError(f"{where}: rate 1000-48000 Hz, 0-5 seconds")
            rows, i = block(i, where)
            params = {}
            for r in rows:
                kv = r.split()
                if kv[0] not in ("wave", "freq", "volume", "attack", "decay", "noise",
                                 "crush", "seed"):
                    raise ArtError(f"{where}: {name}: {kv[0]!r}?")
                params[kv[0]] = kv[1:]
            if params.get("wave", ["square"])[0] not in WAVES:
                raise ArtError(f"{where}: {name}: wave {' | '.join(WAVES)}")
            art.sounds.append((name, rate, secs, params))
        else:
            raise ArtError(f"{where}: {line!r}?")
    if art.first + len(art.order) > 256:
        raise ArtError(f"{path}: {len(art.order)} colours from {art.first}: past 255")
    return art


def frq(f):
    """The square voice's FRQ for f Hz (0: silence, with volume 0)."""
    return max(0, min(65535, round(STEP_HZ / f) - 1)) if f > 0 else 0


NOTES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def mml_steps(text, where):
    """PLAY's notes as (Hz, volume, frames) steps."""
    t = text.upper().replace(" ", "")
    tempo, octave, length, vol = 120, 4, 4, 12
    steps, i, frac = [], 0, 0.0

    def number(default):
        nonlocal i
        j = i
        while i < len(t) and t[i].isdigit():
            i += 1
        return int(t[j:i]) if i > j else default

    while i < len(t):
        c = t[i]
        i += 1
        if c in "TOLV":
            n = number(None)
            if n is None:
                raise ArtError(f"{where}: {c} wants a number")
            if c == "T":
                tempo = n
            elif c == "O":
                octave = n
            elif c == "L":
                length = n
            else:
                vol = n
        elif c in "<>":
            octave += 1 if c == ">" else -1
        elif c in NOTES or c == "R":
            semi = NOTES.get(c, 0)
            if c != "R" and i < len(t) and t[i] in "#+-":
                semi += -1 if t[i] == "-" else 1
                i += 1
            n = number(length)
            dots = 0
            while i < len(t) and t[i] == ".":
                dots += 1
                i += 1
            secs = 240.0 / tempo / n * (2 - 0.5 ** dots)
            frac += secs * 60
            frames = int(frac)
            frac -= frames
            if c == "R":
                steps.append((0, 0, frames))
            else:
                hz = 440.0 * 2 ** ((12 * (octave + 1) + semi - 69) / 12)
                on = max(1, frames * 7 // 8)
                steps.append((hz, vol, on))
                steps.append((0, 0, frames - on))
        else:
            raise ArtError(f"{where}: {c!r} in the MML")
    return steps


def tone_steps(rows, seed, where):
    """A tone's lines as (FRQ, VOL, frames) steps, the like ones together."""
    rnd = random.Random(seed + 1)
    steps = []
    for r in rows:
        w = r.split()
        try:
            if w[0] == "note" and len(w) in (3, 4):
                steps.append((float(w[1]), int(w[3]) if len(w) == 4 else 12, int(w[2])))
            elif w[0] in ("sweep", "noise") and 4 <= len(w) <= 6:
                f0, f1, n = float(w[1]), float(w[2]), int(w[3])
                v0 = int(w[4]) if len(w) > 4 else 12
                v1 = int(w[5]) if len(w) > 5 else v0
                for k in range(n):
                    u = k / max(n - 1, 1)
                    v = round(v0 + (v1 - v0) * u)
                    if w[0] == "sweep":
                        f = f0 * (f1 / f0) ** u
                    else:
                        f = f0 * (f1 / f0) ** rnd.random()
                    steps.append((f, v, 1))
            elif w[0] == "rest" and len(w) == 2:
                steps.append((0, 0, int(w[1])))
            elif w[0] == "mml":
                steps += mml_steps(r[3:], where)
            else:
                raise ArtError(f"{where}: {r!r}?")
        except ValueError:
            raise ArtError(f"{where}: {r!r}: numbers?")
    out = []
    for f, v, n in steps:
        if n <= 0:
            continue
        if not 0 <= v <= 15:
            raise ArtError(f"{where}: volume 0-15")
        s = (frq(f), v, n) if v else (0, 0, n)
        if out and out[-1][:2] == s[:2] and out[-1][2] + n < 65536:
            out[-1] = (s[0], s[1], out[-1][2] + n)
        else:
            out.append(s)
    if not out:
        raise ArtError(f"{where}: no steps")
    return out


def char_bytes(rows):
    """A character's 8 rows as bytes, the leftmost dot in bit 7."""
    return bytes(sum(0x80 >> k for k, ch in enumerate(r) if ch == "#") for r in rows)


def sheet(art):
    """(height, the pixels by rows, {sprite name: (x, y, w, h)} in the sheet)."""
    index = {c: art.first + k for k, c in enumerate(art.order)}
    index["."] = 0
    tile_rows = (len(art.tiles) + 31) // 32 * TILE
    # the sprites by height, tallest first, in rows (shelves) across the sheet
    places = {}
    x, y, shelf = 0, tile_rows, 0
    for name, rows in sorted(art.sprites, key=lambda s: -len(s[1])):
        w, h = len(rows[0]), len(rows)
        if x + w > SHEET_W:
            x, y, shelf = 0, y + shelf, 0
        places[name] = (x, y, w, h)
        x += w + (w & 1)                # (each on an even x)
        shelf = max(shelf, h)
    height = y + shelf
    height += height & 1
    pix = bytearray(SHEET_W * height)
    for n, (name, rows) in enumerate(art.tiles):
        tx, ty = n % 32 * TILE, n // 32 * TILE
        for r, row in enumerate(rows):
            for c, ch in enumerate(row):
                pix[(ty + r) * SHEET_W + tx + c] = index[ch]
    for name, rows in art.sprites:
        sx, sy, w, h = places[name]
        for r, row in enumerate(rows):
            for c, ch in enumerate(row):
                pix[(sy + r) * SHEET_W + sx + c] = index[ch]
    return height, pix, places


def synth(name, rate, secs, p):
    """The sound as signed bytes."""
    n = int(rate * secs)
    wave = p.get("wave", ["square"])[0]
    f = [float(v) for v in p.get("freq", ["440"])]
    f0, f1 = f[0], f[-1]
    vol = float(p.get("volume", ["1"])[0])
    attack = float(p.get("attack", ["0"])[0])
    decay = p.get("decay", ["exp"])[0]
    noise = float(p.get("noise", ["0"])[0])
    crush = max(1, int(p.get("crush", ["1"])[0]))
    rnd = random.Random(int(p.get("seed", ["1"])[0]))
    out = bytearray(n)
    phase = 0.0
    held = 0.0
    for k in range(n):
        t = k / n
        freq = f0 * (f1 / f0) ** t if f0 > 0 and f1 > 0 else f0 + (f1 - f0) * t
        phase = (phase + freq / rate) % 1.0
        if k % crush == 0:
            held = rnd.uniform(-1, 1)
        if wave == "square":
            s = 1.0 if phase < 0.5 else -1.0
        elif wave == "saw":
            s = 2 * phase - 1
        elif wave == "triangle":
            s = 4 * phase - 1 if phase < 0.5 else 3 - 4 * phase
        elif wave == "sine":
            s = math.sin(2 * math.pi * phase)
        else:
            s = held
        s = s * (1 - noise) + held * noise
        secs_in = k / rate
        if attack and secs_in < attack:
            env = secs_in / attack
        else:
            u = (secs_in - attack) / max(secs - attack, 1e-9)
            env = (1 - u) if decay == "linear" else math.exp(-5 * u) * (1 - u)
        v = int(round(s * env * vol * 127))
        out[k] = max(-127, min(127, v)) & 0xFF
    return bytes(out)


def rgb555(r, g, b):
    return (r >> 3) << 10 | (g >> 3) << 5 | b >> 3


def c_words(data, per=10):
    """Bytes (an even number) as words in octal, the low byte first."""
    vals = [f"0{data[i] | data[i + 1] << 8:o}" for i in range(0, len(data), 2)]
    return ",\n".join("    " + ", ".join(vals[i:i + per]) for i in range(0, len(vals), per))


def write(art, out, src):
    height, pix, places = sheet(art)
    sx, sy = art.sheet_xy
    sounds = [(name, rate, synth(name, rate, secs, p)) for name, rate, secs, p in art.sounds]
    base = os.path.basename(out)
    guard = re.sub(r"\W", "_", base).upper() + "_H"
    h = [f"/* {base}.h - GENERATED by tools/pixart.py from {src}: do not edit by hand. */",
         f"#ifndef {guard}", f"#define {guard}", "",
         f"#define ART_PAL_FIRST {art.first}", f"#define ART_PAL_N {len(art.order)}"]
    if height:
        h += [f"#define ART_SHEET_X {sx}", f"#define ART_SHEET_Y {sy}",
              f"#define ART_SHEET_W {SHEET_W}", f"#define ART_SHEET_H {height}"]
    h += [f"#define ART_SND_N {len(sounds)}", f"#define ART_CHARS_N {len(art.chars)}",
          f"#define ART_TONES_N {len(art.tones)}", f"#define ART_BITS_N {len(art.bits)}", ""]
    for k, ch in enumerate(art.order):
        if ch in art.names:
            h.append(f"#define COL_{art.names[ch]} {art.first + k}")
    if art.names:
        h.append("")
    for n, (name, _) in enumerate(art.tiles):
        h.append(f"#define TILE_{name} {n}")
    if art.tiles:
        h.append("")
    for name, _ in art.sprites:
        x, y, w, ht = places[name]
        h.append(f"#define SPR_{name}_X {sx + x}")
        h.append(f"#define SPR_{name}_Y {sy + y}")
        h.append(f"#define SPR_{name}_W {w}")
        h.append(f"#define SPR_{name}_H {ht}")
    if art.sprites:
        h.append("")
    for n, (name, _, _) in enumerate(sounds):
        h.append(f"#define SND_{name} {n}")
    if sounds:
        h.append("")
    for n, (name, _, ink, paper) in enumerate(art.chars):
        code = CHAR0 + n
        cell = code | ink << 8 | paper << 12
        h.append(f"#define CH_{name} 0{code:o}".ljust(40) + f"/* {code:02X} */")
        h.append(f"#define CELL_{name} 0{cell:o}".ljust(40) +
                 f"/* {cell:04X}: ink {ink}, paper {paper} */")
    if art.chars:
        h.append("")
    bits_at, bdata = [], bytearray()
    for name, rows in art.bits:
        bits_at.append(len(bdata))
        for r in rows:
            bdata += char_bytes([r[k:k + 8] for k in range(0, len(r), 8)])
    for (name, rows), at in zip(art.bits, bits_at):
        h.append(f"#define BITS_{name} (art_bits + {at})")
        h.append(f"#define BITS_{name}_W {len(rows[0]) // 8}")
        h.append(f"#define BITS_{name}_H {len(rows)}")
    if art.bits:
        h.append("")
    tone_at, words = [], []
    for name, steps in art.tones:
        tone_at.append(len(words))
        for st in steps:
            words += list(st)
        words += [0, 0, 0]
    for (name, steps), at in zip(art.tones, tone_at):
        h.append(f"#define TONE_{name} (art_tones + {at})".ljust(40) +
                 f"/* {sum(n for _, _, n in steps)} frames */")
    if art.tones:
        h.append("")
    if art.order:
        h.append("extern const unsigned short art_pal[];")
    if height:
        h.append("extern const unsigned short art_sheet[];")
    if sounds:
        h += ["extern const unsigned short art_snd_off[], art_snd_len[], art_snd_rate[];",
              "extern const unsigned short art_snd[];"]
    if art.chars:
        h.append("extern const unsigned char art_chars[];")
    if art.tones:
        h.append("extern const unsigned short art_tones[];")
    if art.bits:
        h.append("extern const unsigned char art_bits[];")
    h += ["", "#endif", ""]
    offs, data = [], bytearray()
    for name, rate, s in sounds:
        offs.append(len(data))
        data += s
        data += b"\0" * (len(data) & 1)     # (each on a word)
    c = [f"/* {base}.c - GENERATED by tools/pixart.py from {src}: do not edit by hand. */",
         f'#include "{base}.h"', ""]
    if art.order:
        c += ["const unsigned short art_pal[] = {",
              ",\n".join(f"    0{rgb555(*art.colours[ch]):o}" for ch in art.order), "};", ""]
    if height:
        c += ["const unsigned short art_sheet[] = {", c_words(pix), "};", ""]
    if sounds:
        c += ["const unsigned short art_snd_off[] = { " + ", ".join(str(o) for o in offs) + " };",
              "const unsigned short art_snd_len[] = { " +
              ", ".join(str(len(s)) for _, _, s in sounds) + " };",
              "const unsigned short art_snd_rate[] = { " +
              ", ".join(str(r) for _, r, _ in sounds) + " };",
              "const unsigned short art_snd[] = {", c_words(data), "};", ""]
    if art.chars:
        rows = []
        for name, r, _, _ in art.chars:
            rows.append("    " + ", ".join(f"0{b:o}" for b in char_bytes(r)) + f",   /* {name} */")
        c += ["const unsigned char art_chars[] = {", "\n".join(rows), "};", ""]
    if art.bits:
        rows = []
        for (name, r), at in zip(art.bits, bits_at):
            n = len(r) * len(r[0]) // 8
            vals = [f"0{b:o}" for b in bdata[at:at + n]]
            rows.append(f"    /* {name} */\n" + ",\n".join(
                "    " + ", ".join(vals[k:k + 12]) for k in range(0, len(vals), 12)) + ",")
        c += ["const unsigned char art_bits[] = {", "\n".join(rows), "};", ""]
    if art.tones:
        rows = []
        for (name, steps), at in zip(art.tones, tone_at):
            vals = [f"{f}, {v}, {n}" for f, v, n in steps] + ["0, 0, 0"]
            rows.append(f"    /* {name} */\n" + ",\n".join(
                "    " + ", ".join(vals[k:k + 4]) for k in range(0, len(vals), 4)) + ",")
        c += ["const unsigned short art_tones[] = {", "\n".join(rows), "};", ""]
    for path, text in ((out + ".h", h), (out + ".c", c)):
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(text))
    return height, pix, sounds


# The text's 16 colours as the VGA makes them: 2 bits a component (RRGGBB)
TEXT_PAL = [0o00, 0o02, 0o10, 0o12, 0o40, 0o42, 0o44, 0o52,
            0o25, 0o27, 0o35, 0o37, 0o65, 0o67, 0o75, 0o77]


def text_rgb(c):
    p = TEXT_PAL[c & 15]
    return ((p >> 4 & 3) * 85, (p >> 2 & 3) * 85, (p & 3) * 85)


def write_png(art, height, pix, path, scale=3):
    """The sheet, and under it the characters (16 a row, each with a dot of
    space around it, in their colours)."""
    from PIL import Image
    pal = [(0, 0, 0)] * 256
    pal[0] = (255, 0, 255)                  # the transparent colour, to see it
    for k, ch in enumerate(art.order):
        pal[art.first + k] = art.colours[ch]
    crows = (len(art.chars) + 15) // 16 * 9
    img = Image.new("RGB", (SHEET_W * scale, (height + crows) * scale), (40, 40, 40))
    px = img.load()

    def dot(x, y, col):
        for dy in range(scale):
            for dx in range(scale):
                px[x * scale + dx, y * scale + dy] = col
    for y in range(height):
        for x in range(SHEET_W):
            dot(x, y, pal[pix[y * SHEET_W + x]])
    for n, (_, rows, ink, paper) in enumerate(art.chars):
        x0, y0 = n % 16 * 9, height + n // 16 * 9
        for r, row in enumerate(rows):
            for c, ch in enumerate(row):
                dot(x0 + c, y0 + r, text_rgb(ink if ch == "#" else paper))
    img.save(path)


def write_wav(sounds, d):
    os.makedirs(d, exist_ok=True)
    for name, rate, s in sounds:
        data = bytes((b + 128) & 0xFF for b in s)          # signed to WAV's unsigned
        with open(os.path.join(d, name.lower() + ".wav"), "wb") as f:
            f.write(b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " +
                    struct.pack("<IHHIIHH", 16, 1, 1, rate, rate, 1, 8) +
                    b"data" + struct.pack("<I", len(data)) + data)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Pixel art and sounds as text to C tables.")
    ap.add_argument("art")
    ap.add_argument("-o", "--out")
    ap.add_argument("--png")
    ap.add_argument("--wav")
    a = ap.parse_args(argv)
    out = a.out or os.path.splitext(a.art)[0]
    try:
        art = read(a.art)
        height, pix, sounds = write(art, out, os.path.basename(a.art))
    except (ArtError, OSError, ValueError) as e:
        print(f"pixart: {e}", file=sys.stderr)
        return 1
    if a.png:
        write_png(art, height, pix, a.png)
    if a.wav:
        write_wav(sounds, a.wav)
    snd = sum(len(s) for _, _, s in sounds)
    print(f"{out}.c: {len(art.tiles)} tiles, {len(art.sprites)} sprites, {len(art.order)} colours,"
          f" sheet {SHEET_W} x {height} ({SHEET_W * height} bytes), {len(sounds)} sounds"
          f" ({snd} bytes), {len(art.chars)} characters, {len(art.tones)} tones, {len(art.bits)} bitmaps")
    return 0


if __name__ == "__main__":
    sys.exit(main())
