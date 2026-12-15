"""Builds the native utilities (docs/utils.md): Files, Memory, System, Edit and Asm,
an executable of each for each board (cc11 --board: the flash's slots and the
RAM's frames are the board's), build/utils/<board>/<NAME>.px; and with Asm the
board's library for its programs, LIBSYS.A.

  python sw/utils/build.py [--board B]... [UTILITY]...

Put one on the card with tools/sdcard.py put (or on the flash with
tools/flash.py basic put) and run it from the BASIC: RUN "SD:FILES".
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
CC11 = os.path.join(ROOT, "toolchain", "build", "cc11" + (".exe" if os.name == "nt" else ""))
BOARDS = ("tang9k", "tang20k", "primer20k")

# utility: (its file name on the machine, its sources in sw/utils/<utility>, and
# cc11's options among them: --bank N, for the code of those that follow)
UTILS = {
    "asm": ("ASM", ["-DASM", "-DMAXF=128", "-I", "../edit", "-I", "../../../toolchain/src", "asm_sym.c", "asm_expr.c", "asm_line.c",
                    "../edit/text.c", "../edit/keys.s", "../common/disk.c",
                    "--bank", "1", "../edit/edit.c", "--bank", "2", "build.c", "asm_ins.c", "--bank", "3", "asm_mac.c",
                    "--bank", "4", "asm_link.c", "asm_src.c", "../edit/undo.c", "--bank", "0"]),
    "edit": ("EDIT", ["edit.c", "text.c", "undo.c", "keys.s", "../common/disk.c"]),
    "files": ("FILES", ["files.c", "../common/disk.c"]),
    "memory": ("MEMORY", ["memory.c", "disasm.c"]),
    "system": ("SYSTEM", ["system.c"]),
}


def build(util, board, out=None, defines=(), quiet=False):
    """The executable of util for board (raises on an error) -> its path"""
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import asm11
    import images
    asm11.tool("cc11")
    images.build(board)                         # (the board's run-time for cc11)
    name, sources = UTILS[util]
    out = out or os.path.join(ROOT, "build", "utils", board)
    os.makedirs(out, exist_ok=True)
    px = os.path.join(out, name + ".px")
    common = os.path.join(HERE, "common")
    cmd = [CC11, "--board", board, "-I", common, "-o", px]
    cmd += [f"-D{d}" for d in defines]
    cmd += [os.path.join(HERE, util, s) if "/" in s or "." in s else s for s in sources] + [os.path.join(common, "ui.c")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"cc11 failed ({util}, {board}):\n{r.stdout}{r.stderr}")
    if not quiet:
        print(f"{px}: {os.path.getsize(px)} bytes")
    if util == "asm":
        library(board, out, quiet)
    return px


def library(board, out=None, quiet=False):
    """LIBSYS.A: the board's libsys.a for Asm, with only what its linker needs -> its path"""
    import asm11
    out = out or os.path.join(ROOT, "build", "utils", board)
    lib = os.path.join(out, "LIBSYS.A")
    r = subprocess.run([asm11.tool("ar11"), "s", lib, os.path.join(ROOT, "build", board, "cc11", "libsys.a")],
                       capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"ar11 failed ({board}):\n{r.stderr}")
    if not quiet:
        print(f"{lib}: {os.path.getsize(lib)} bytes")
    return lib


def main(argv=None):
    ap = argparse.ArgumentParser(description="Builds the native utilities.")
    ap.add_argument("utils", nargs="*", choices=[[]] + list(UTILS), metavar="UTILITY",
                    help="files, memory, system, edit, asm (all of them by default)")
    ap.add_argument("--board", action="append", choices=BOARDS)
    a = ap.parse_args(argv)
    try:
        for board in a.board or BOARDS:
            for util in a.utils or UTILS:
                build(util, board)
    except RuntimeError as e:
        print(e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
