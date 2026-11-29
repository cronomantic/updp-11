"""Carga un programa PDP-11 en la placa a través del monitor de la ROM y lo ejecuta.

Uso:
  python tools/cargar.py programa.s [opciones]

  -p, --puerto COMn      puerto serie (por defecto, el canal C del FT4232H de la Xyloni)
  -b, --baudios N        115200 por defecto
  --entrada DIR          dirección de entrada (por defecto, la de ".end inicio")
  --no-verificar         no relee lo depositado con E
  --no-ejecutar          solo carga (y verifica)
  --sin-terminal         ejecuta y sale, sin quedarse como terminal

Pasos: ensambla con tools/asm11.py, sincroniza con el monitor (prompt "@ "),
deposita con órdenes D, relee con E y compara, lanza G y se queda como
terminal: muestra lo que escribe la placa y le envía el teclado. Ctrl+] o
Ctrl+C para salir.

Las direcciones del monitor se escriben en octal; aquí se muestran también en
hexadecimal.
"""
import argparse
import os
import re
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asm11 import Assembler, AsmError, parse_number  # noqa: E402

PROMPT = b"@ "
LINE_MAX = 60                       # el monitor admite 62 caracteres por línea
ROM_LO, ROM_HI = 0o172000, 0o174000
MON_LO = 0o017400                   # pila y búfer del monitor hasta 020000


class LoadError(Exception):
    pass


# --------------------------------------------------------------------------
# Diálogo con el monitor
# --------------------------------------------------------------------------
class Monitor:
    """Habla con el monitor por un puerto con write(bytes) y read(n) con espera."""

    def __init__(self, port, timeout=2.0):
        self.port = port
        self.timeout = timeout

    def _until(self, marker, timeout=None):
        buf = b""
        limit = time.monotonic() + (timeout or self.timeout)
        while marker not in buf:
            if time.monotonic() > limit:
                raise LoadError(f"el monitor no responde (recibido: {buf[-80:]!r})")
            buf += self.port.read(256)
        return buf

    def drain(self, quiet=0.3):
        """Descarta lo que llegue hasta que la línea quede en silencio."""
        last = time.monotonic()
        while time.monotonic() - last < quiet:
            if self.port.read(256):
                last = time.monotonic()

    def sync(self):
        """Lleva el monitor a un prompt limpio, sin prompts pendientes en la línea."""
        for _ in range(3):
            self.port.write(b"\r")
            try:
                self._until(PROMPT, 1.5)
            except LoadError:
                continue
            self.drain()
            # Una línea vacía más: debe contestar exactamente un prompt
            self.port.write(b"\r")
            try:
                self._until(PROMPT, 1.5)
            except LoadError:
                continue
            self.drain()
            return
        raise LoadError("no aparece el prompt \"@ \" del monitor: ¿placa programada? "
                        "Prueba a pulsar BTN1")

    def command(self, line):
        """Envía una orden y devuelve lo que responde (sin el eco ni el prompt)."""
        self.port.write(line.encode("ascii") + b"\r")
        out = self._until(PROMPT).decode("latin-1")
        body = out[:out.rfind("@ ")]
        if body.rstrip().endswith("?"):
            raise LoadError(f"el monitor rechaza la orden {line!r}")
        echo = body.find(line.upper())
        return body[echo + len(line):] if echo >= 0 else body

    def deposit(self, addr, values):
        """Deposita palabras consecutivas con órdenes D, en líneas de hasta LINE_MAX."""
        i = 0
        while i < len(values):
            line = f"D {addr + 2 * i:o}"
            while i < len(values) and len(line) + 1 + len(f"{values[i]:o}") <= LINE_MAX:
                line += f" {values[i]:o}"
                i += 1
            self.command(line)

    def examine(self, addr, n):
        out = self.command(f"E {addr:o} {n:o}")
        vals = {}
        for m in re.finditer(r"([0-7]{6}): ([0-7]{6}) [0-9A-F]{4}", out):
            vals[int(m.group(1), 8)] = int(m.group(2), 8)
        return [vals.get(addr + 2 * k) for k in range(n)]

    def go(self, addr):
        self.port.write(f"G {addr:o}\r".encode("ascii"))


# --------------------------------------------------------------------------
# Programa
# --------------------------------------------------------------------------
def assemble(path):
    asm = Assembler()
    try:
        words, _ = asm.run(open(path, encoding="utf-8").read(), path)
    except AsmError as e:
        raise LoadError(f"{path}: {e}")
    return words, asm.entry


def blocks(words):
    """Agrupa {dirección: palabra} en tramos consecutivos [(inicio, [palabras])]."""
    out = []
    for a in sorted(words):
        if out and a == out[-1][0] + 2 * len(out[-1][1]):
            out[-1][1].append(words[a])
        else:
            out.append((a, [words[a]]))
    return out


def check_range(words):
    for a in words:
        if ROM_LO <= a < ROM_HI:
            raise LoadError(f"el programa escribe en la ROM ({a:06o} / {a:04X})")
        if MON_LO <= a < 0o020000:
            print(f"aviso: {a:06o} ({a:04X}) está en la zona del monitor (pila y búfer); "
                  "la carga puede fallar")
            return


def load(mon, words, verify=True, log=print):
    bl = blocks(words)
    total = sum(len(v) for _, v in bl)
    t0 = time.monotonic()
    for a, vals in bl:
        mon.deposit(a, vals)
    log(f"depositadas {total} palabras en {len(bl)} tramo(s) en {time.monotonic() - t0:.1f} s")
    if verify:
        bad = []
        for a, vals in bl:
            for k in range(0, len(vals), 64):
                chunk = vals[k:k + 64]
                got = mon.examine(a + 2 * k, len(chunk))
                for j, (e, g) in enumerate(zip(chunk, got)):
                    if e != g:
                        bad.append((a + 2 * (k + j), e, g))
        if bad:
            a, e, g = bad[0]
            gs = "nada" if g is None else f"{g:06o}"
            raise LoadError(f"verificación: {len(bad)} palabra(s) distintas; la primera en "
                            f"{a:06o} ({a:04X}): {gs}, esperado {e:06o}")
        log("verificado con E")


# --------------------------------------------------------------------------
# Puerto serie y terminal
# --------------------------------------------------------------------------
def find_port():
    from serial.tools import list_ports
    ftdi = [p for p in list_ports.comports() if p.vid == 0x0403 and p.pid == 0x6011]
    if len(ftdi) == 1:
        return ftdi[0].device
    # FT4232H: el canal C (interfaz 2) es la UART de la Xyloni
    c = [p for p in ftdi if (p.serial_number or "").upper().endswith("C")]
    if len(c) == 1:
        return c[0].device
    ports = ", ".join(f"{p.device} ({p.description})" for p in list_ports.comports()) or "ninguno"
    raise LoadError(f"no encuentro la UART de la Xyloni; indícala con -p. Puertos: {ports}")


def terminal(port):
    """Muestra lo que llega y envía el teclado hasta Ctrl+] o Ctrl+C."""
    stop = threading.Event()

    def reader():
        while not stop.is_set():
            data = port.read(256)
            if data:
                sys.stdout.write(data.decode("latin-1").replace("\r\n", "\n").replace("\r", ""))
                sys.stdout.flush()

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    print("[terminal: Ctrl+] para salir]")
    try:
        if os.name == "nt":
            import msvcrt
            while True:
                if msvcrt.kbhit():
                    ch = msvcrt.getwch()
                    if ch == "\x1d":
                        break
                    if ch in ("\x00", "\xe0"):          # teclas especiales
                        msvcrt.getwch()
                        continue
                    port.write(("\r" if ch == "\n" else ch).encode("latin-1", "replace"))
                else:
                    time.sleep(0.01)
        else:
            for line in sys.stdin:
                port.write(line.rstrip("\n").encode("latin-1", "replace") + b"\r")
    except KeyboardInterrupt:
        pass
    stop.set()
    th.join(0.5)
    print("\n[fin del terminal]")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Carga y ejecuta un programa en el uPDP-11")
    ap.add_argument("programa")
    ap.add_argument("-p", "--puerto")
    ap.add_argument("-b", "--baudios", type=int, default=115200)
    ap.add_argument("--entrada")
    ap.add_argument("--no-verificar", action="store_true")
    ap.add_argument("--no-ejecutar", action="store_true")
    ap.add_argument("--sin-terminal", action="store_true")
    a = ap.parse_args(argv)

    try:
        words, entry = assemble(a.programa)
        if a.entrada:
            entry = parse_number(a.entrada)
        if not words:
            raise LoadError("el programa está vacío")
        check_range(words)
        if entry is None:
            entry = min(words)
            print(f"sin \".end inicio\": entrada en la primera dirección, {entry:06o} ({entry:04X})")
        lo, hi = min(words), max(words) + 2
        print(f"{a.programa}: {len(words)} palabras, {lo:06o}-{hi - 2:06o} "
              f"({lo:04X}-{hi - 2:04X}), entrada {entry:06o} ({entry:04X})")

        import serial
        name = a.puerto or find_port()
        port = serial.Serial(name, a.baudios, timeout=0.05)
        print(f"puerto {name} a {a.baudios} baudios")
        mon = Monitor(port)
        mon.sync()
        load(mon, words, verify=not a.no_verificar)
        if a.no_ejecutar:
            return 0
        mon.go(entry)
        print(f"G {entry:06o} ({entry:04X})")
        if a.sin_terminal:
            return 0
        terminal(port)
        return 0
    except LoadError as e:
        print(f"error: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
