"""The toolchain's assembler (toolchain/src/as11.c) from Python, with asm11's interface.

  a = Assembler([include dirs]); words, symbols = a.run(text, path); a.entry
  a.listing(), a.write_listing(path); a.words, a.bytes, a.sym
  assemble(text, path) -> (words, symbols)
Errors: AsmError, with the same text as asm11's (every error of the program,
one per line). The include directories end with sw/include, as in asm11.

build() compiles as11 with the PC's C compiler (as tools/emu.py does the
emulator) into toolchain/build/, again when a source is newer.
"""
import glob
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SRC = os.path.join(ROOT, "toolchain", "src")
BUILD = os.path.join(ROOT, "toolchain", "build")
EXE = os.path.join(BUILD, "as11" + (".exe" if os.name == "nt" else ""))
INCLUDE_DIR = os.path.join(ROOT, "sw", "include")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


class AsmError(Exception):
    pass


def build(quiet=True):
    """Builds toolchain/build/as11 if a source is newer; returns its path."""
    srcs = glob.glob(os.path.join(SRC, "*.c")) + glob.glob(os.path.join(SRC, "*.h"))
    if os.path.isfile(EXE) and os.path.getmtime(EXE) >= max(os.path.getmtime(f) for f in srcs):
        return EXE
    import emu
    cc = emu.compiler()
    if cc is None:
        raise SystemExit("no host C compiler (gcc or clang; on Windows, MSYS2 ucrt64)")
    os.makedirs(BUILD, exist_ok=True)
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(cc) + os.pathsep + env.get("PATH", "")
    cmd = [cc, "-O2", "-std=c11", "-Wall", "-Wextra", "-o", EXE, os.path.join(SRC, "as11.c")]
    if os.name == "nt":
        cmd.insert(1, "-static")                # (no DLLs of the compiler next to it)
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise SystemExit("as11 does not build:\n" + r.stdout + r.stderr)
    if not quiet:
        print(f"built {os.path.relpath(EXE, ROOT)}", file=sys.stderr)
    return EXE


class Assembler:
    def __init__(self, include_dirs=()):
        self.include_dirs = list(include_dirs) + [INCLUDE_DIR]
        self.sym = {}
        self.bytes = {}
        self.entry = None
        self._listing = ""

    def run(self, text, path=None):
        cmd = [build(), "--dump"]
        for d in self.include_dirs:
            cmd += ["-I", d]
        if path:
            cmd += ["--name", path]
        r = subprocess.run(cmd + ["-"], input=text.encode("utf-8"), capture_output=True)
        if r.returncode != 0:
            raise AsmError(r.stderr.decode("utf-8", "replace").rstrip("\n"))
        out = r.stdout.decode("utf-8")
        head, _, self._listing = out.partition("\nL\n")
        self.sym, self.bytes, self.entry = {}, {}, None
        for ln in head.split("\n"):
            k = ln[:1]
            if k == "E":
                self.entry = None if ln[2:] == "-" else int(ln[2:], 8)
            elif k == "S":
                _, name, v = ln.split(" ")
                self.sym[name] = int(v, 8)
            elif k == "B":
                _, a, data = ln.split(" ")
                a = int(a, 8)
                for i, b in enumerate(bytes.fromhex(data)):
                    self.bytes[a + i] = b
        return self.words, self.sym

    @property
    def words(self):
        w = {}
        for a in sorted(self.bytes):
            e = a & 0xFFFE
            w[e] = self.bytes.get(e, 0) | (self.bytes.get(e + 1, 0) << 8)
        return w

    def listing(self):
        return self._listing

    def write_listing(self, path):
        with open(path, "w", encoding="utf-8") as f:
            f.write(self.listing())
        return path


def assemble(text, path=None):
    return Assembler().run(text, path)
