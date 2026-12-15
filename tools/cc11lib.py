"""cc11's run-time for a board: what cc11 links a program (.px) with
(docs/cc11.md section 5), into build/<board>/cc11/:

  crt0.o, crtend.o  the start (sw/cc11/crt0.s) and the end (crtend.s)
  libc.a            sw/cc11/libc, what picolibc asks of the system (the
                    console and the file descriptors, libsys's files, _exit,
                    sbrk, libsys's errors, setjmp), and libsys's entries as
                    C functions (tools/libsys_c.py, a stub each)
  libpico.a         picolibc, the C library (tools/picolibc.py: built once
                    for every board, copied here)
  libcc11.a         sw/cc11/libcc11 (long, long long, float, double...)
  libsys.a          libsys for the board (tools/firmware.py)

Built with the board's symbols (sw/socs/<board>), when a source is newer.
tools/images.py builds it with the other images of a profile.

  build(board) -> {name: path}
  python tools/cc11lib.py BOARD...
"""
import glob
import os
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from buildlock import one_at_a_time  # noqa: E402

CC11 = os.path.join(ROOT, "sw", "cc11")
LIBC = os.path.join(CC11, "libc")
LIBCC11 = os.path.join(CC11, "libcc11")
CC11_INCLUDE = os.path.join(ROOT, "toolchain", "src", "cc11", "include")
INCLUDE = os.path.join(CC11, "include")
PICO = os.path.join(CC11, "picolibc")
# the headers of a C program: ours (updp11.h, libsys.h), the board's,
# picolibc's (its configuration, its headers), then cc11's (stddef.h...)
PICO_INCLUDES = [PICO, os.path.join(PICO, "libc", "include")]


class BuildError(Exception):
    pass


def sources(board):
    import firmware
    return (glob.glob(os.path.join(CC11, "*.s")) + glob.glob(os.path.join(LIBC, "*")) +
            glob.glob(os.path.join(LIBCC11, "*.s")) + glob.glob(os.path.join(INCLUDE, "*")) +
            glob.glob(os.path.join(ROOT, "sw", "socs", board, "*")) +
            [os.path.abspath(__file__), os.path.join(ROOT, "tools", "libsys_c.py")] +
            firmware.sources())


def run(cmd, what):
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        raise BuildError(f"{what}: {(r.stderr or r.stdout).strip()}")


@one_at_a_time(lambda board="tang9k", out=None, *a, **k: out or os.path.join(ROOT, "build", board, "cc11"))
def build(board="tang9k", out=None, soc_dir=None, force=False, libsys=None):
    """The run-time of a board into out (build/<board>/cc11 by default), with
    the SoC's symbols of soc_dir; libsys: its libsys.a if already built (the
    firmware's, tools/images.py), else it is built here."""
    import asm11
    import firmware
    import libsys_c
    import picolibc
    out = out or os.path.join(ROOT, "build", board, "cc11")
    soc_dir = soc_dir or os.path.join(ROOT, "sw", "socs", board)
    names = ("crt0.o", "crtend.o", "libc.a", "libpico.a", "libcc11.a", "libsys.a")
    p = {n: os.path.join(out, n) for n in names}
    tools = [asm11.tool(t) for t in ("as11", "ld11", "ar11", "cc11")]
    try:
        pico = picolibc.build()                 # (up to date: only its dates looked at)
    except picolibc.BuildError as e:
        raise BuildError(f"picolibc: {e}")
    if not force and all(os.path.isfile(f) for f in p.values()) and \
            min(os.path.getmtime(f) for f in p.values()) >= \
            max(os.path.getmtime(f) for f in sources(board) + tools + [pico]):
        return p
    obj = os.path.join(out, "obj")
    shutil.rmtree(obj, ignore_errors=True)
    os.makedirs(obj)
    inc = [soc_dir, firmware.LIBSYS_DIR, asm11.INCLUDE_DIR]

    def assemble(src, o):
        cmd = [asm11.tool("as11"), "-o", o, "-l", o[:-2] + ".lst"]
        for i in inc:
            cmd += ["-I", i]
        run(cmd + [src], f"as11 {os.path.basename(src)}")
        return o

    def compile_c(src, o):
        s = o[:-2] + ".s"
        incs = [INCLUDE, soc_dir] + PICO_INCLUDES + [CC11_INCLUDE]
        run([asm11.tool("cc11"), "-S"] + sum([["-I", i] for i in incs], []) + ["-o", s, src],
            f"cc11 {os.path.basename(src)}")
        return assemble(s, o)

    def archive(lib, objs):
        if os.path.exists(lib):
            os.remove(lib)
        run([asm11.tool("ar11"), "c", lib] + objs, f"ar11 {os.path.basename(lib)}")

    for n in ("crt0", "crtend"):
        assemble(os.path.join(CC11, n + ".s"), p[n + ".o"])
    objs = [assemble(os.path.join(LIBC, "sys.s"), os.path.join(obj, "sys.o"))]
    for src in sorted(glob.glob(os.path.join(LIBC, "*.c"))):
        objs.append(compile_c(src, os.path.join(obj, os.path.basename(src)[:-2] + ".o")))
    for s in libsys_c.write_stubs(os.path.join(obj, "stubs")):
        objs.append(assemble(s, s[:-2] + ".o"))
    archive(p["libc.a"], objs)
    lobjs = []
    for f in sorted(os.listdir(LIBCC11)):
        src = os.path.join(LIBCC11, f)
        o = os.path.join(obj, "cc11_" + f[:-2] + ".o")
        if f.endswith(".s"):
            lobjs.append(assemble(src, o))
        elif f.endswith(".c"):
            lobjs.append(compile_c(src, o))
    archive(p["libcc11.a"], lobjs)
    if not (libsys and os.path.isfile(libsys)):
        try:
            libsys = os.path.join(firmware.build(board, os.path.join(out, "fw"), soc_dir=soc_dir).dir,
                                  "libsys.a")
        except firmware.BuildError as e:
            raise BuildError(f"libsys: {e}")
    shutil.copyfile(libsys, p["libsys.a"])
    shutil.copyfile(pico, p["libpico.a"])
    return p


if __name__ == "__main__":
    for b in sys.argv[1:] or ["tang9k"]:
        try:
            print("\n".join(build(b, force=True).values()))
        except BuildError as e:
            raise SystemExit(f"cc11lib {b}: {e}")
