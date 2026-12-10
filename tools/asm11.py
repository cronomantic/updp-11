"""PDP-11 assembler: a MACRO-11 subset (docs/programming.md §4), from Python.

The assembler is as11, the toolchain's (toolchain/src/as11.c, docs/toolchain.md);
this module builds it with the PC's C compiler (as tools/emu.py does the
emulator) into toolchain/build/, again when a source is newer, and runs it with
the interface the Python assembler had:

  words, symbols = assemble(text)                 # words: {address: word}
  a = Assembler([include dirs]); words, symbols = a.run(text); a.entry  # entry or None
  a.run(text, path)   # source path: for the messages and the relative .include
  a.listing()         # the listing, after run; a.write_listing(path)
  a.bytes, a.words, a.sym
Errors: AsmError, with every error of the program (one per line).
The include directories end with sw/include (updp11_soc.mac, the SoC map).
parse_number(text): a number as the assembler reads it (octal, 10. decimal, 0x hex).

Command line: python tools/asm11.py source.s [-l source.lst] [-I dir]
              (without -l, lists address: word); or as11 itself.
"""
import argparse
import glob
import os
import re
import subprocess
import sys
import threading

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SRC = os.path.join(ROOT, "toolchain", "src")
BUILD = os.path.join(ROOT, "toolchain", "build")
EXE = os.path.join(BUILD, "as11" + (".exe" if os.name == "nt" else ""))
INCLUDE_DIR = os.path.join(ROOT, "sw", "include")

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


class AsmError(Exception):
    pass


def parse_number(tok):
    if re.fullmatch(r"0[xX][0-9a-fA-F]+", tok):
        return int(tok, 16)
    if re.fullmatch(r"[0-9]+\.", tok):
        return int(tok[:-1], 10)
    if re.fullmatch(r"[0-7]+", tok):
        return int(tok, 8)
    raise AsmError(f"invalid number: {tok}")


def tool(name):
    """The path of a tool of the toolchain (as11, ld11, ar11, cc11), built if needed."""
    return build(tool=name)


def build(quiet=True, tool="as11"):
    """Builds toolchain/build/<tool> (as11 by default) if a source is newer; returns
    its path."""
    exe = os.path.join(BUILD, tool + (".exe" if os.name == "nt" else ""))
    if tool == "cc11":                          # (its sources: toolchain/src/cc11/)
        srcs = glob.glob(os.path.join(SRC, "cc11", "*.c")) + glob.glob(os.path.join(SRC, "cc11", "*.h"))
    else:
        srcs = glob.glob(os.path.join(SRC, "*.c")) + glob.glob(os.path.join(SRC, "*.h"))
    if os.path.isfile(exe) and os.path.getmtime(exe) >= max(os.path.getmtime(f) for f in srcs):
        return exe
    import emu
    cc = emu.compiler()
    if cc is None:
        raise SystemExit("no host C compiler for as11 (gcc or clang; on Windows, MSYS2 ucrt64)")
    os.makedirs(BUILD, exist_ok=True)
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(cc) + os.pathsep + env.get("PATH", "")
    # (-D_DEFAULT_SOURCE: with -std=c11, glibc hides strdup and S_IFMT)
    # Built under another name and then renamed: another thread or process that wants the
    # tool at the same time never runs it half written
    tmp = os.path.join(BUILD, f"{tool}.{os.getpid()}.{threading.get_ident()}" +
                       (".exe" if os.name == "nt" else ""))
    if tool == "cc11":                          # (chibicc's flags: -fno-common, no -Wswitch)
        cmd = [cc, "-O2", "-std=c11", "-D_DEFAULT_SOURCE", "-fno-common", "-Wall", "-Wno-switch",
               "-o", tmp] + sorted(f for f in srcs if f.endswith(".c"))
    else:
        cmd = [cc, "-O2", "-std=c11", "-D_DEFAULT_SOURCE", "-Wall", "-Wextra", "-o", tmp,
               os.path.join(SRC, tool + ".c")]
    if os.name == "nt":
        cmd.insert(1, "-static")                # (no DLLs of the compiler next to it)
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise SystemExit(f"{tool} does not build:\n" + r.stdout + r.stderr)
    try:
        os.replace(tmp, exe)
    except OSError:                             # (Windows: another one, running, just put it)
        os.remove(tmp)
        if not os.path.isfile(exe):
            raise
    if not quiet:
        print(f"built {os.path.relpath(exe, ROOT)}", file=sys.stderr)
    return exe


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
        head, _, self._listing = r.stdout.decode("utf-8").partition("\nL\n")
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

    def expr(self, s):
        """An expression with the symbols of the last run, by the assembler's rules:
        left to right with no precedence, <> to group, 'c a character; 16 bits."""
        s = s.strip()
        if not s:
            raise AsmError("empty expression")
        toks = re.findall(r"'.|0[xX][0-9a-fA-F]+|[0-9]+\$|[0-9]+\.?|[A-Za-z_$.][A-Za-z0-9_$.]*"
                          r"|[-+*/&!<>]|\s+", s)
        if "".join(toks) != s:
            raise AsmError(f"invalid expression: {s}")
        toks = [t for t in toks if not t.isspace() or t.startswith("'")]

        def term(t):
            if t.startswith("'"):
                return ord(t[1])
            if re.match(r"[0-9]", t) and not t.endswith("$"):
                return parse_number(t)
            if t.upper() in self.sym:
                return self.sym[t.upper()]
            raise AsmError(f"undefined symbol: {t}")

        def group(i):
            total, op, neg, expect = 0, "+", False, True
            while i < len(toks) and toks[i] != ">":
                t = toks[i]
                i += 1
                if t in ("+", "-", "*", "/", "&", "!"):
                    if expect:
                        if t == "-":
                            neg = not neg
                        elif t != "+":
                            raise AsmError(f"invalid expression: {s}")
                    else:
                        op, expect = t, True
                    continue
                if not expect:
                    raise AsmError(f"invalid expression: {s}")
                if t == "<":
                    v, i = group(i)
                    if i >= len(toks) or toks[i] != ">":
                        raise AsmError(f"unbalanced <>: {s}")
                    i += 1
                else:
                    v = term(t)
                v = -v if neg else v
                if op == "/":
                    if v & 0xFFFF == 0:
                        raise AsmError("division by zero")
                    total = (total & 0xFFFF) // (v & 0xFFFF)
                else:
                    total = {"+": total + v, "-": total - v, "*": total * v, "&": total & v,
                             "!": total | v}[op]
                total &= 0xFFFF
                neg, expect = False, False
            if expect:
                raise AsmError(f"invalid expression: {s}")
            return total, i

        if not toks:
            raise AsmError(f"invalid expression: {s}")
        v, i = group(0)
        if i != len(toks):
            raise AsmError(f"invalid expression: {s}")
        return v

    def listing(self):
        """Address and code (octal and hex) beside each source line, then the symbols."""
        return self._listing

    def write_listing(self, path):
        with open(path, "w", encoding="utf-8") as f:
            f.write(self.listing())
        return path


def assemble(text, path=None):
    return Assembler().run(text, path)


def main():
    ap = argparse.ArgumentParser(description="PDP-11 assembler (a MACRO-11 subset): as11")
    ap.add_argument("source")
    ap.add_argument("-l", "--listing", help="write the listing to this file")
    ap.add_argument("-I", dest="include", action="append", default=[],
                    help="directory for .include (as many as needed)")
    o = ap.parse_args()
    a = Assembler(o.include)
    try:
        words, _ = a.run(open(o.source, encoding="utf-8").read(), o.source)
    except AsmError as e:
        sys.exit(f"{o.source}:\n{e}")
    if o.listing:
        a.write_listing(o.listing)
        print(f"{o.listing}: {len(words)} words")
    else:
        for adr in sorted(words):
            print(f"{adr:06o} ({adr:04X}): {words[adr]:06o} ({words[adr]:04X})")


if __name__ == "__main__":
    main()
