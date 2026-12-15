"""Builds the compiled images of a machine profile, for the emulator.

Usage:
  python tools/images.py [profile ...]        (all the profiles of socs/ by default)
  python tools/images.py PROFILE -o DIR       into DIR instead of build/<profile>/

A profile is a SoC description, socs/<profile>.toml (or a path to one). Its
[emulator] section names the sources of the ROM and of the firmware; this tool
assembles them with the profile's symbols (sw/socs/<profile>/) and writes
build/<profile>/:
  rom.bin        the ROM, as many bytes as the ROM has (low byte first)
  rom.sym        its symbols, for the debugger ('NAME octal' lines)
  font.bin       the character ROM of the VGA (2,048 bytes), if there is a VGA
  firmware.img   the boot image (the BASIC with libsys, built by tools/firmware.py:
                 its objects, listings and map in basic/), with its header, as it goes
                 on the board's flash at the [flash] firmware address
  fw.sym         its symbols
  cc11/          cc11's run-time for C programs (tools/cc11lib.py): crt0.o,
                 libc.a, libsys.a, libcc11.a, crtend.o
  rom.lst        the ROM's listing
These are the files the profile's machine file (emu/socs/<profile>.emu, by
tools/socgen.py) names: the emulator only reads them, it assembles nothing.
An image is built again only if a source is newer.
"""
import argparse
import glob
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
TOOLS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TOOLS)

import firmware  # noqa: E402
import font  # noqa: E402
import socgen  # noqa: E402
from asm11 import AsmError  # noqa: E402
from buildlock import one_at_a_time  # noqa: E402


class ImageError(Exception):
    pass


def toml_path(profile):
    """socs/<profile>.toml, or profile itself if it is a file."""
    if os.path.isfile(profile):
        return os.path.abspath(profile)
    p = os.path.join(ROOT, "socs", profile + ".toml")
    if os.path.isfile(p):
        return p
    raise ImageError(f"{profile}: no such profile (nor socs/{profile}.toml)")


def name(toml):
    return os.path.splitext(os.path.basename(toml))[0]


def out_dir(profile):
    """build/<profile>/, where the profile's images go."""
    return os.path.join(ROOT, "build", name(toml_path(profile)))


def write_syms(path, sym, lo=0, hi=0o200000):
    """Symbols for the debugger: 'NAME octal' lines, only the ones whose value
    is an address in [lo, hi) (labels; not small constants)."""
    with open(path, "w") as f:
        for nm, v in sorted(sym.items(), key=lambda x: x[1]):
            if lo <= v < hi and not nm.startswith(".") and "@" not in nm:
                f.write(f"{nm} {v:o}\n")
    return path


def assemble(src, inc):
    from asm11 import Assembler
    asm = Assembler(inc)
    words, sym = asm.run(open(src, encoding="utf-8").read(), src)
    return asm, words, sym


def newest(soc):
    """The newest time of what the images depend on."""
    deps = [soc.path, font.FONT] + [os.path.join(TOOLS, f) for f in
                                    ("asm11.py", "firmware.py", "font.py", "images.py")]
    deps += glob.glob(os.path.join(ROOT, "toolchain", "src", "*"))   # (the assembler, as11)
    for ext in ("s", "mac", "inc"):
        deps += glob.glob(os.path.join(ROOT, "sw", "**", "*." + ext), recursive=True)
    deps += glob.glob(os.path.join(os.path.dirname(soc.outputs()["asm11"]), "*"))
    return max(os.path.getmtime(f) for f in deps if os.path.isfile(f))


def run_time(toml, soc, out, inc):
    """cc11's run-time for a profile with libsys (the BASIC's): build/<profile>/cc11
    (tools/cc11lib.py), when a source is newer."""
    if not soc.emu_fw:
        return
    import cc11lib
    try:
        cc11lib.build(name(toml), os.path.join(out, "cc11"), soc_dir=inc[0],
                      libsys=os.path.join(out, "basic", "libsys.a"))
    except cc11lib.BuildError as e:
        raise ImageError(f"cc11's run-time: {e}")


@one_at_a_time(lambda profile, out=None, *a, **k: out or out_dir(profile))
def build(profile, out=None, force=False, quiet=True):
    """Builds the images of a profile (a name or a .toml) into out
    (build/<profile>/ by default); returns {kind: path} of the ones it has:
    rom, rom_sym, font, firmware, fw_sym."""
    toml = toml_path(profile)
    soc = socgen.Soc(toml)
    out = out or os.path.join(ROOT, "build", name(toml))
    os.makedirs(out, exist_ok=True)
    inc = [os.path.dirname(soc.outputs()["asm11"])]
    p = {}
    if soc.emu_rom:
        p["rom"], p["rom_sym"] = os.path.join(out, "rom.bin"), os.path.join(out, "rom.sym")
    if any(d.kind == "vga" for d in soc.devs):
        p["font"] = os.path.join(out, "font.bin")
    if soc.emu_fw:
        p["firmware"], p["fw_sym"] = os.path.join(out, "firmware.img"), os.path.join(out, "fw.sym")
    if not force and p and all(os.path.isfile(f) for f in p.values()) and \
            min(os.path.getmtime(f) for f in p.values()) >= newest(soc):
        run_time(toml, soc, out, inc)
        return p
    if soc.emu_rom:
        base, size = soc.rom_base, soc.rom_kb * 1024
        src = os.path.join(ROOT, soc.emu_rom)
        asm, words, sym = assemble(src, inc)
        write_syms(p["rom_sym"], sym, base, base + size)
        asm.write_listing(os.path.join(out, "rom.lst"))
        rom = bytearray(size)
        for a, w in words.items():
            if not base <= a < base + size:
                raise ImageError(f"{soc.emu_rom}: word at {a:06o} outside the ROM")
            rom[a - base] = w & 0xFF
            rom[a - base + 1] = w >> 8
        with open(p["rom"], "wb") as f:
            f.write(rom)
    if "font" in p:
        data, _ = font.read()
        with open(p["font"], "wb") as f:
            f.write(data)
    if soc.emu_fw:                      # the boot image: the BASIC with libsys
        if soc.emu_fw.rstrip("/") != "sw/basic":
            raise ImageError(f"[emulator] firmware = {soc.emu_fw!r}: the boot image is "
                             f"the BASIC, \"sw/basic\" (tools/firmware.py)")
        try:
            b = firmware.build(name(toml), os.path.join(out, "basic"), soc_dir=inc[0])
        except firmware.BuildError as e:
            raise ImageError(str(e))
        write_syms(p["fw_sym"], b.sym, min(b.words), max(b.words) + 2)
        with open(p["firmware"], "wb") as f:
            f.write(b.image)
    run_time(toml, soc, out, inc)
    if not quiet:
        print(f"{name(toml)}: {', '.join(os.path.relpath(f, ROOT) for f in p.values())}")
    return p


def main(argv):
    ap = argparse.ArgumentParser(description="Builds the compiled images of machine profiles.")
    ap.add_argument("profiles", nargs="*", help="profiles (socs/<profile>.toml); all by default")
    ap.add_argument("-o", "--out", help="output directory (only with one profile)")
    ap.add_argument("-f", "--force", action="store_true", help="build even if up to date")
    o = ap.parse_args(argv)
    profiles = o.profiles or sorted(name(t) for t in glob.glob(os.path.join(ROOT, "socs", "*.toml")))
    if o.out and len(profiles) != 1:
        ap.error("-o: one profile")
    try:
        for pr in profiles:
            build(pr, o.out, o.force, quiet=False)
    except (ImageError, socgen.SocError, AsmError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
