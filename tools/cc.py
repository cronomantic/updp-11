"""Compila, carga y ejecuta programas en C para el uPDP-11 (GCC pdp11-aout).

Uso:
  python tools/cc.py compilar prog.c [otros.c otros.s ...] [-o prog] [--sin-eis] [--pila N] [-O2]
  python tools/cc.py modelo prog.c|prog.srec [--entrada TEXTO]   en el modelo ISA, con consola
  python tools/cc.py placa prog.c|prog.srec [-p COMn]            en la placa, por el depurador

Ver docs/c.md. La toolchain (tools/toolchain/construir.sh) está en WSL (Ubuntu)
o, en Linux, en el sistema: PDP11_PREFIX (por defecto $HOME/opt/pdp11) y, en
Windows, UPDP11_WSL (la distribución, por defecto Ubuntu). La libc del proyecto
(sw/c) se compila sola la primera vez en sw/c/build/<variante>, con EIS (-m40)
o sin EIS (-m10, --sin-eis). Siempre sin FPU (-msoft-float).

compilar deja prog.aout (a.out) y prog.srec (S-records, con direcciones);
modelo y placa compilan primero si se les da un .c. El programa empieza en
001000; main() devuelve su código en R0 y la CPU se para (HALT).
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
LIBFLAGS = ["-fno-tree-loop-distribute-patterns"]     # que memcpy no se llame a sí misma
START = 0o1000


class CcError(Exception):
    pass


# --------------------------------------------------------------------------
# La toolchain, en WSL o en el sistema
# --------------------------------------------------------------------------
WINDOWS = os.name == "nt"
DISTRO = os.environ.get("UPDP11_WSL", "Ubuntu")
_prefix = None


def run_tool(args, check=True):
    """Ejecuta una herramienta (lista de argumentos ya con rutas del lado de la toolchain)."""
    cmd = (["wsl.exe", "-d", DISTRO, "--exec"] + args) if WINDOWS else args
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if check and r.returncode != 0:
        raise CcError(f"{os.path.basename(args[0])}: {r.stderr.strip() or r.stdout.strip()}")
    return r


def available():
    """¿Está instalada la toolchain? (C es opcional: sin ella no hay pruebas de C)."""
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
    """Ruta de Windows -> ruta que ve la toolchain (WSL: /mnt/e/...)."""
    p = os.path.abspath(p)
    if not WINDOWS:
        return p
    drive, rest = os.path.splitdrive(p)
    return f"/mnt/{drive[0].lower()}" + rest.replace("\\", "/")


# --------------------------------------------------------------------------
# Biblioteca y compilación
# --------------------------------------------------------------------------
def variant(eis):
    return ("-m40", "eis") if eis else ("-m10", "sineis")


def newer(target, sources):
    return not os.path.isfile(target) or any(os.path.getmtime(s) > os.path.getmtime(target)
                                             for s in sources)


# Directorios con el updp11_soc.h (y updp11_soc.inc) de otro SoC, delante del
# del perfil clásico (sw/c/include): --soc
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
    """Compila crt0 y libc.a de la variante si hace falta. Devuelve (crt0.o, libc.a)."""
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
            compile_one(s, o, cpu, LIBFLAGS, soc=False)     # la libc solo usa la consola
            objs.append(o)
        if os.path.isfile(lib):
            os.remove(lib)
        run_tool([tool("ar"), "rcs", tpath(lib)] + [tpath(o) for o in objs])
    return crt0, lib


def compile_program(sources, out, eis=True, stack=None, opt=None):
    """Compila y enlaza; deja out.aout y out.srec. Devuelve la ruta del .srec."""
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
    # En a.out las secciones no guardan su dirección: objcopy las pone desde 0,
    # seguidas (texto y datos), aunque el código esté enlazado para START
    run_tool([tool("objcopy"), "-O", "srec", f"--change-addresses=0x{START:x}",
              tpath(aout), tpath(srec)])
    return srec


def load_srec(path):
    """{dirección: palabra} de un fichero S-record."""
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
    """Palabras de un programa: compila si es .c/.s, o lee un .srec."""
    if path.endswith(".srec"):
        return load_srec(path)
    out = os.path.join(BUILD, "obj", os.path.splitext(os.path.basename(path))[0])
    return load_srec(compile_program([path], out, eis, stack))


# --------------------------------------------------------------------------
# Ejecución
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
    """Carga por el depurador, ejecuta con la consola libre hasta el HALT. Devuelve (R0, salida)."""
    dbg.halt()
    for a in (0o177546, 0o177560, 0o177564):        # periféricos sin interrupciones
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
        if time.time() > check:                 # ¿ha parado?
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
    ap = argparse.ArgumentParser(description="C para el uPDP-11 (GCC pdp11-aout)")
    ap.add_argument("orden", choices=["compilar", "modelo", "placa"])
    ap.add_argument("fuentes", nargs="+")
    ap.add_argument("-o", "--salida")
    ap.add_argument("--sin-eis", action="store_true", help="código sin MUL/DIV/ASH/ASHC (-m10)")
    ap.add_argument("--pila", help="dirección inicial de la pila (octal; por defecto 160000)")
    ap.add_argument("-O", dest="opt", help="optimización (-O0, -O2...; por defecto -Os)")
    ap.add_argument("--entrada", default="", help="modelo: texto para la consola")
    ap.add_argument("-p", "--puerto")
    ap.add_argument("--soc", action="append", default=[],
                    help="directorio con el updp11_soc.h de otro SoC (tools/socgen.py)")
    a = ap.parse_args(argv)
    SOC_DIRS[:] = [os.path.abspath(d) for d in a.soc]
    eis = not a.sin_eis
    stack = int(a.pila, 8) if a.pila else None
    try:
        if a.orden == "compilar":
            out = a.salida or os.path.splitext(a.fuentes[0])[0]
            srec = compile_program(a.fuentes, out, eis, stack, f"-O{a.opt}" if a.opt else None)
            words = load_srec(srec)
            lo, hi = min(words), max(words)
            print(f"{srec}: {len(words)} palabras, {lo:06o}-{hi:06o} ({lo:04X}-{hi:04X})")
            return 0
        if len(a.fuentes) != 1:
            ap.error("modelo y placa: un solo fichero (.c, .s o .srec)")
        words = program(a.fuentes[0], eis, stack)
        if a.orden == "modelo":
            r0, out, steps = run_model(words, a.entrada.encode("latin-1"), eis=eis)
            sys.stdout.write(out.replace("\r", ""))
            print(f"\n[{steps} instrucciones; " +
                  (f"exit {r0} ({r0:06o})]" if r0 is not None else "no llegó al HALT]"))
            return 0 if r0 == 0 else 1
        from updp11dbg import Debugger
        import cargar
        with Debugger(a.puerto or cargar.find_port()) as dbg:
            r0, _ = run_board(dbg, words)
        print(f"\n[" + (f"exit {r0} ({r0:06o})]" if r0 is not None else "no llegó al HALT]"))
        return 0 if r0 == 0 else 1
    except CcError as e:
        print(f"ERROR: {e}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
