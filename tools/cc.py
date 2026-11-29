"""Compiles, loads and runs C programs for the uPDP-11 (GCC pdp11-aout).

Usage:
  python tools/cc.py compile prog.c [other.c other.s ...] [-o prog] [--no-eis] [--stack N] [-O2]
  python tools/cc.py model prog.c|prog.srec [--input TEXT]       on the ISA model, with console
  python tools/cc.py board prog.c|prog.srec [-p COMn]            on the board, through the debugger

See docs/c.md. The toolchain (tools/toolchain/build.sh) lives in WSL (Ubuntu)
or, on Linux, in the system: PDP11_PREFIX (default $HOME/opt/pdp11) and, on
Windows, UPDP11_WSL (the distribution, default Ubuntu). The project's libc
(sw/c) is built automatically the first time in sw/c/build/<variant>, with
EIS (-m40) or without EIS (-m10, --no-eis). Always without FPU (-msoft-float).

compile leaves prog.aout (a.out) and prog.srec (S-records, with addresses);
model and board compile first when given a .c. The program starts at
001000; main() returns its code in R0 and the CPU stops (HALT).
"""
import argparse
import glob
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
SWC = os.path.join(ROOT, "sw", "c")
BUILD = os.path.join(SWC, "build")
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, HERE)

TARGET = "pdp11-aout"
CFLAGS = ["-msoft-float", "-Os", "-Wall", "-ffreestanding", "-fno-builtin"]
LIBFLAGS = ["-fno-tree-loop-distribute-patterns"]     # so that memcpy does not call itself
START = 0o1000


class CcError(Exception):
    pass


# --------------------------------------------------------------------------
# The toolchain, in WSL or in the system
# --------------------------------------------------------------------------
WINDOWS = os.name == "nt"
DISTRO = os.environ.get("UPDP11_WSL", "Ubuntu")
_prefix = None


def run_tool(args, check=True):
    """Run a tool (argument list with paths already as the toolchain sees them)."""
    cmd = (["wsl.exe", "-d", DISTRO, "--exec"] + args) if WINDOWS else args
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if check and r.returncode != 0:
        raise CcError(f"{os.path.basename(args[0])}: {r.stderr.strip() or r.stdout.strip()}")
    return r


def available():
    """Is the toolchain installed? (C is optional: without it there are no C tests.)"""
    try:
        return run_tool(["test", "-x", tool("gcc")], check=False).returncode == 0
    except (OSError, CcError):
        return False


def prefix():
    global _prefix
    if _prefix is None:
        p = os.environ.get("PDP11_PREFIX")
        if not p:
            home = run_tool(["sh", "-c", "echo $HOME"]).stdout.strip()
            p = home + "/opt/pdp11"
        _prefix = p
    return _prefix


def tool(name):
    return f"{prefix()}/bin/{TARGET}-{name}"


def tpath(p):
    """Windows path -> path as the toolchain sees it (WSL: /mnt/e/...)."""
    p = os.path.abspath(p)
    if not WINDOWS:
        return p
    drive, rest = os.path.splitdrive(p)
    return f"/mnt/{drive[0].lower()}" + rest.replace("\\", "/")


# --------------------------------------------------------------------------
# Library and compilation
# --------------------------------------------------------------------------
def variant(eis):
    return ("-m40", "eis") if eis else ("-m10", "noeis")


def newer(target, sources):
    return not os.path.isfile(target) or any(os.path.getmtime(s) > os.path.getmtime(target)
                                             for s in sources)


# Directories with the updp11_soc.h (and updp11_soc.inc) of another SoC, ahead
# of the classic profile's one (sw/c/include): --soc
SOC_DIRS = []


def includes(soc=True):
    dirs = (SOC_DIRS if soc else []) + [os.path.join(SWC, "include")]
    return [x for d in dirs for x in ("-I", tpath(d))]


def compile_one(src, obj, cpu, extra=(), soc=True):
    if src.endswith(".s"):
        run_tool([tool("as"), *includes(soc), "-o", tpath(obj), tpath(src)])
    else:
        run_tool([tool("gcc"), *CFLAGS, cpu, *extra, *includes(soc),
                  "-c", "-o", tpath(obj), tpath(src)])


def library(eis):
    """Build the variant's crt0 and libc.a if needed. Return (crt0.o, libc.a)."""
    cpu, name = variant(eis)
    d = os.path.join(BUILD, name)
    os.makedirs(d, exist_ok=True)
    headers = glob.glob(os.path.join(SWC, "include", "*.h"))
    crt0 = os.path.join(d, "crt0.o")
    if newer(crt0, [os.path.join(SWC, "crt0.s")]):
        compile_one(os.path.join(SWC, "crt0.s"), crt0, cpu, soc=False)
    srcs = sorted(glob.glob(os.path.join(SWC, "lib", "*.c")) + glob.glob(os.path.join(SWC, "lib", "*.s")))
    lib = os.path.join(d, "libc.a")
    if newer(lib, srcs + headers):
        objs = []
        for s in srcs:
            o = os.path.join(d, os.path.splitext(os.path.basename(s))[0] + ".o")
            compile_one(s, o, cpu, LIBFLAGS, soc=False)     # the libc only uses the console
            objs.append(o)
        if os.path.isfile(lib):
            os.remove(lib)
        run_tool([tool("ar"), "rcs", tpath(lib)] + [tpath(o) for o in objs])
    return crt0, lib


def compile_program(sources, out, eis=True, stack=None, opt=None):
    """Compile and link; leave out.aout and out.srec. Return the path of the .srec."""
    cpu, name = variant(eis)
    crt0, lib = library(eis)
    d = os.path.join(BUILD, "obj")
    os.makedirs(d, exist_ok=True)
    objs = []
    for s in sources:
        o = os.path.join(d, os.path.splitext(os.path.basename(s))[0] + f".{name}.o")
        compile_one(s, o, cpu, [opt] if opt else [])
        objs.append(o)
    aout, srec = out + ".aout", out + ".srec"
    ld = [tool("gcc"), "-msoft-float", cpu, "-nostdlib", "-T", tpath(os.path.join(SWC, "updp11.ld")),
          "-o", tpath(aout), tpath(crt0)] + [tpath(o) for o in objs] + [tpath(lib), "-lgcc"]
    if stack is not None:
        ld.append(f"-Wl,--defsym,__stack={stack}")
    run_tool(ld)
    # In a.out the sections do not keep their address: objcopy places them from 0,
    # one after the other (text and data), although the code is linked for START
    run_tool([tool("objcopy"), "-O", "srec", f"--change-addresses=0x{START:x}",
              tpath(aout), tpath(srec)])
    return srec


def load_srec(path):
    """{address: word} from an S-record file."""
    data = {}
    for line in open(path):
        line = line.strip()
        if not line.startswith("S") or line[1] not in "123":
            continue
        alen = {"1": 2, "2": 3, "3": 4}[line[1]]
        raw = bytes.fromhex(line[2:])
        addr = int.from_bytes(raw[1:1 + alen], "big")
        for i, b in enumerate(raw[1 + alen:-1]):
            data[addr + i] = b
    words = {}
    for a in sorted(data):
        w = a & ~1
        words[w] = words.get(w, 0) | (data[a] << (8 if a & 1 else 0))
    return words


def program(path, eis=True, stack=None):
    """Words of a program: compile it if it is .c/.s, or read a .srec."""
    if path.endswith(".srec"):
        return load_srec(path)
    out = os.path.join(BUILD, "obj", os.path.splitext(os.path.basename(path))[0])
    return load_srec(compile_program([path], out, eis, stack))


# --------------------------------------------------------------------------
# Execution
# --------------------------------------------------------------------------
def run_model(words, text_in=b"", max_steps=50_000_000, eis=True):
    import pdp11_isa
    XCSR, XBUF, RCSR, RBUF = 0o177564, 0o177566, 0o177560, 0o177562

    class Cpu(pdp11_isa.CPU):
        def __init__(self):
            super().__init__(psw_mmio=True, odd_trap=True, eis=eis)
            self.out = bytearray()
            self.inq = bytearray(text_in)
            self.rdone, self.rbuf = False, 0

        def _dev(self, a):
            a &= 0xFFFE
            if a == XCSR:
                return 0o200
            if a == RCSR:
                if not self.rdone and self.inq:
                    self.rbuf, self.rdone = self.inq.pop(0), True
                return 0o200 if self.rdone else 0
            if a == RBUF:
                self.rdone = False
                return self.rbuf
            return None

        def rw(self, a):
            v = self._dev(a)
            return super().rw(a) if v is None else v

        def rb(self, a):
            v = self._dev(a)
            return super().rb(a) if v is None else (v >> 8 if a & 1 else v & 0xFF)

        def ww(self, a, v):
            if (a & 0xFFFE) == XBUF:
                self.out.append(v & 0xFF)
            else:
                super().ww(a, v)

        def wb(self, a, v):
            if (a & 0xFFFF) == XBUF:
                self.out.append(v & 0xFF)
            else:
                super().wb(a, v)

    cpu = Cpu()
    for a, w in words.items():
        cpu.mem[a], cpu.mem[a + 1] = w & 0xFF, w >> 8
    cpu.r[7], cpu.psw = START, 0o340
    steps = 0
    while not cpu.halted and steps < max_steps:
        if cpu.waiting:
            break
        cpu.step()
        steps += 1
    return (cpu.r[0] if cpu.halted else None), cpu.out.decode("latin-1"), steps


def run_board(dbg, words, timeout=60.0, echo=True):
    """Load through the debugger, run with the console released until HALT. Return (R0, output)."""
    dbg.halt()
    for a in (0o177546, 0o177560, 0o177564):        # peripherals without interrupts
        dbg.wmem(a, 0)
    dbg.wmem_block(sorted(words.items()))
    dbg.wreg(8, 0o340)
    dbg.wreg(6, 0o160000)
    dbg.wreg(7, START)
    dbg.run()
    dbg.exit()
    ser, out, t0, check = dbg.ser, b"", time.time(), time.time() + 1
    while time.time() - t0 < timeout:
        b = ser.read(256)
        if b:
            out += b
            if echo:
                sys.stdout.write(b.decode("latin-1").replace("\r", ""))
                sys.stdout.flush()
        if time.time() > check:                 # has it stopped?
            check = time.time() + 1
            dbg.enter()
            st = dbg.status()
            if st.halted:
                return dbg.rreg(0), out.decode("latin-1")
            dbg.exit()
    dbg.enter()
    dbg.halt()
    return None, out.decode("latin-1")


def main(argv=None):
    ap = argparse.ArgumentParser(description="C for the uPDP-11 (GCC pdp11-aout)")
    ap.add_argument("command", choices=["compile", "model", "board"])
    ap.add_argument("sources", nargs="+")
    ap.add_argument("-o", "--output")
    ap.add_argument("--no-eis", action="store_true", help="code without MUL/DIV/ASH/ASHC (-m10)")
    ap.add_argument("--stack", help="initial stack address (octal; default 160000)")
    ap.add_argument("-O", dest="opt", help="optimization (-O0, -O2...; default -Os)")
    ap.add_argument("--input", default="", help="model: text for the console")
    ap.add_argument("-p", "--port")
    ap.add_argument("--soc", action="append", default=[],
                    help="directory with the updp11_soc.h of another SoC (tools/socgen.py)")
    a = ap.parse_args(argv)
    SOC_DIRS[:] = [os.path.abspath(d) for d in a.soc]
    eis = not a.no_eis
    stack = int(a.stack, 8) if a.stack else None
    try:
        if a.command == "compile":
            out = a.output or os.path.splitext(a.sources[0])[0]
            srec = compile_program(a.sources, out, eis, stack, f"-O{a.opt}" if a.opt else None)
            words = load_srec(srec)
            lo, hi = min(words), max(words)
            print(f"{srec}: {len(words)} words, {lo:06o}-{hi:06o} ({lo:04X}-{hi:04X})")
            return 0
        if len(a.sources) != 1:
            ap.error("model and board: a single file (.c, .s or .srec)")
        words = program(a.sources[0], eis, stack)
        if a.command == "model":
            r0, out, steps = run_model(words, a.input.encode("latin-1"), eis=eis)
            sys.stdout.write(out.replace("\r", ""))
            print(f"\n[{steps} instructions; " +
                  (f"exit {r0} ({r0:06o})]" if r0 is not None else "did not reach HALT]"))
            return 0 if r0 == 0 else 1
        from updp11dbg import Debugger
        import load
        with Debugger(a.port or load.find_port()) as dbg:
            r0, _ = run_board(dbg, words)
        print(f"\n[" + (f"exit {r0} ({r0:06o})]" if r0 is not None else "did not reach HALT]"))
        return 0 if r0 == 0 else 1
    except CcError as e:
        print(f"ERROR: {e}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
