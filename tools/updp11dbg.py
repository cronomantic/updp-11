"""Depurador de uPDP-11 por la UART de la consola (ver docs/soc.md §7).

Biblioteca y línea de órdenes. La placa entra en modo depuración con un BREAK
seguido de la firma A5 5A C3 3C; después acepta órdenes de 6 bytes y contesta
con 5, con CRC-8 (polinomio 07). Sale con EXIT o tras 3 s sin órdenes.

Uso desde la línea de órdenes (números en octal; 0x... en hexadecimal):

  python tools/updp11dbg.py [-p COMn] regs              registros y PSW
  python tools/updp11dbg.py halt | run | step [n]       parar, continuar, paso a paso
  python tools/updp11dbg.py mem DIR [N]                 examinar N palabras
  python tools/updp11dbg.py dep DIR V1 V2 ...           depositar palabras
  python tools/updp11dbg.py set R V                     registro (r0..r7, pc, sp, psw) = V
  python tools/updp11dbg.py bp 0|1 DIR | off            punto de ruptura
  python tools/updp11dbg.py sw V                        interruptores de la consola (177570)
  python tools/updp11dbg.py disp                        registro de visualización (177570)
  python tools/updp11dbg.py load prog.s [--run]         cargar (y ejecutar) un programa

Como biblioteca:

  with Debugger("COM15") as d:
      d.halt(); print(d.regs())
"""
import argparse
import os
import sys
import time

SIGNATURE = bytes([0xA5, 0x5A, 0xC3, 0x3C])

PING, STATUS, HALT, RUN, STEP, RREG, WREG, RMEM, WMEM, WMEMB, SETBP, EXIT, SETSW, GETDISP = \
    range(1, 15)
ST_OK, ST_CRC, ST_CMD, ST_BUS, ST_RUNNING = range(5)
STATUS_TEXT = {ST_OK: "bien", ST_CRC: "CRC mal", ST_CMD: "orden desconocida",
               ST_BUS: "error de bus", ST_RUNNING: "la CPU no está parada"}
CAUSES = ["depurador", "HALT", "punto de ruptura", "paso"]
REG_NAMES = ["R0", "R1", "R2", "R3", "R4", "R5", "SP", "PC", "PSW"]


def crc8(data, c=0):
    for b in data:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ 0x07) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


def packet(cmd, a=0, b=0):
    """Orden de 6 bytes: cmd, a, b (16 bits, el byte bajo primero), CRC."""
    p = bytes([cmd, a & 0xFF, (a >> 8) & 0xFF, b & 0xFF, (b >> 8) & 0xFF])
    return p + bytes([crc8(p)])


class Reply:
    """Respuesta de 5 bytes: estado, valor (16 bits), info, CRC."""

    def __init__(self, raw):
        if len(raw) != 5:
            raise DebugError(f"respuesta incompleta ({len(raw)} bytes)")
        if crc8(raw[:4]) != raw[4]:
            raise DebugError("respuesta con CRC mal")
        self.status = raw[0]
        self.value = raw[1] | (raw[2] << 8)
        self.halted = bool(raw[3] & 1)
        self.cause = (raw[3] >> 1) & 3

    def __repr__(self):
        return (f"Reply({STATUS_TEXT.get(self.status, self.status)}, {self.value:06o}, "
                f"parada={self.halted}, causa={CAUSES[self.cause]})")


class DebugError(Exception):
    pass


class Debugger:
    def __init__(self, port=None, baud=115200, retries=3, ser=None):
        """port: nombre del puerto; o ser: un serial.Serial ya abierto (no se cierra)."""
        if ser is None:
            import serial
            ser = serial.Serial(port, baud, timeout=0.2)
            self.own = True
        else:
            self.own = False
        self.ser = ser
        self.retries = retries
        self.active = False

    def __enter__(self):
        self.enter()
        return self

    def __exit__(self, *exc):
        try:
            if self.active:
                self.exit()
        finally:
            if self.own:
                self.ser.close()

    # ------------------------------------------------------------ enlace
    def enter(self):
        """BREAK + firma, hasta que PING contesta."""
        for _ in range(3):
            self.ser.reset_input_buffer()
            self.ser.send_break(0.01)
            time.sleep(0.003)           # la UART descarta la trama del BREAK
            self.ser.write(SIGNATURE)
            self.ser.flush()
            time.sleep(0.01)
            self.ser.reset_input_buffer()
            try:
                r = self.command(PING, retry=False)
                if r.value == 0x5501:
                    self.active = True
                    return r
            except DebugError:
                pass
        raise DebugError("la placa no entra en modo depuración")

    def command(self, cmd, a=0, b=0, retry=True):
        last = None
        for _ in range(self.retries if retry else 1):
            self.ser.write(packet(cmd, a, b))
            raw = self.ser.read(5)
            try:
                r = Reply(raw)
            except DebugError as e:
                last = e
                self.ser.reset_input_buffer()
                time.sleep(0.01)        # la placa descarta la orden a medias
                continue
            if r.status == ST_CRC:
                last = DebugError("la placa recibió la orden con CRC mal")
                continue
            return r
        raise last or DebugError("sin respuesta")

    def check(self, r, what):
        if r.status != ST_OK:
            raise DebugError(f"{what}: {STATUS_TEXT.get(r.status, r.status)}")
        return r

    # ------------------------------------------------------------ órdenes
    def status(self):
        return self.command(STATUS)

    def halt(self, wait=True):
        self.check(self.command(HALT), "HALT")
        return self.wait_halted() if wait else None

    def wait_halted(self, timeout=1.0):
        t = time.time()
        while True:
            r = self.status()
            if r.halted:
                return r
            if time.time() - t > timeout:
                raise DebugError("la CPU no se para")

    def run(self):
        self.check(self.command(RUN), "RUN")

    def step(self):
        self.check(self.command(STEP), "STEP")
        return self.wait_halted()

    def rreg(self, n):
        return self.check(self.command(RREG, n), f"leer {REG_NAMES[n]}").value

    def wreg(self, n, v):
        self.check(self.command(WREG, n, v), f"escribir {REG_NAMES[n]}")

    def regs(self):
        return [self.rreg(n) for n in range(9)]

    def rmem(self, addr):
        return self.check(self.command(RMEM, addr), f"leer {addr:06o}").value

    def wmem(self, addr, v):
        self.check(self.command(WMEM, addr, v), f"escribir {addr:06o}")

    def wmemb(self, addr, v):
        self.check(self.command(WMEMB, addr, v & 0xFF), f"escribir byte {addr:06o}")

    def setbp(self, n, addr=None):
        self.check(self.command(SETBP, addr or 0, (n & 1) | (0x100 if addr is not None else 0)),
                   "punto de ruptura")

    def exit(self):
        self.command(EXIT)
        self.active = False

    def setsw(self, v):
        """Interruptores de la consola (lo que lee la CPU en 177570)."""
        self.check(self.command(SETSW, v), "interruptores")

    def getdisp(self):
        """Registro de visualización (lo que la CPU escribe en 177570)."""
        return self.check(self.command(GETDISP), "visualización").value

    def wmem_block(self, items, window=64):
        """Escribe [(dirección, palabra), ...] en tandas de `window` órdenes sin
        esperar cada respuesta (la latencia del USB domina si se espera una a
        una). La placa lo aguanta: cada orden tarda 6 bytes en llegar y su
        respuesta 5 en salir. Las que fallen o no contesten se repiten una a una."""
        items = list(items)
        for i in range(0, len(items), window):
            chunk = items[i:i + window]
            self.ser.write(b"".join(packet(WMEM, a, v) for a, v in chunk))
            raw = self.ser.read(5 * len(chunk))
            retry = []
            for k, (a, v) in enumerate(chunk):
                try:
                    r = Reply(raw[5 * k:5 * k + 5])
                    if r.status != ST_OK:
                        retry.append((a, v))
                except DebugError:
                    retry = chunk[k:] if not retry else retry + chunk[k:]
                    break
            if retry:
                time.sleep(0.01)
                self.ser.reset_input_buffer()
                for a, v in retry:
                    self.wmem(a, v)

    def load(self, words):
        """Deposita {dirección: palabra}; devuelve cuántas."""
        self.wmem_block(sorted(words.items()))
        return len(words)


# ---------------------------------------------------------------- línea de órdenes
def num(s):
    s = s.strip()
    if s.lower().startswith("0x"):
        return int(s, 16) & 0xFFFF
    return int(s, 8) & 0xFFFF


def reg_index(s):
    s = s.upper()
    names = {n: i for i, n in enumerate(REG_NAMES)}
    names["R6"], names["R7"] = 6, 7
    if s not in names:
        raise SystemExit(f"registro desconocido: {s}")
    return names[s]


def show_regs(d):
    v = d.regs()
    st = d.status()
    print("  ".join(f"{REG_NAMES[i]}={v[i]:06o} ({v[i]:04X})" for i in range(8)))
    p = v[8]
    flags = "".join(c if p & m else "-" for c, m in zip("NZVC", (8, 4, 2, 1)))
    print(f"PSW={p:06o} ({p:04X})  prioridad {(p >> 5) & 7}  {flags}  "
          f"({'parada: ' + CAUSES[st.cause] if st.halted else 'en marcha'})")


def main():
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description="Depurador de uPDP-11 por la consola serie")
    ap.add_argument("-p", "--port", help="puerto serie (si no, se busca la Xyloni)")
    ap.add_argument("-b", "--baud", type=int, default=115200)
    ap.add_argument("orden")
    ap.add_argument("args", nargs="*")
    ap.add_argument("--run", action="store_true", help="load: ejecutar al cargar")
    o = ap.parse_args()
    port = o.port
    if not port:
        import cargar
        port = cargar.find_port()
    with Debugger(port, o.baud) as d:
        c, a = o.orden.lower(), o.args
        if c == "regs":
            if not d.status().halted:
                d.halt()
            show_regs(d)
        elif c == "halt":
            r = d.halt()
            print(f"parada en {r.value:06o} ({r.value:04X})")
        elif c == "run":
            d.run()
        elif c == "step":
            for _ in range(int(a[0]) if a else 1):
                r = d.step()
                print(f"PC={r.value:06o} ({r.value:04X})")
        elif c == "mem":
            addr, n = num(a[0]) & 0xFFFE, (int(a[1]) if len(a) > 1 else 1)
            for i in range(n):
                v = d.rmem((addr + 2 * i) & 0xFFFF)
                print(f"{(addr + 2 * i) & 0xFFFF:06o}: {v:06o} {v:04X}")
        elif c == "dep":
            addr = num(a[0]) & 0xFFFE
            for i, v in enumerate(a[1:]):
                d.wmem((addr + 2 * i) & 0xFFFF, num(v))
        elif c == "set":
            if not d.status().halted:
                d.halt()
            d.wreg(reg_index(a[0]), num(a[1]))
        elif c == "bp":
            n = int(a[0])
            d.setbp(n, None if a[1].lower() == "off" else num(a[1]))
        elif c == "sw":
            d.setsw(num(a[0]))
        elif c == "disp":
            v = d.getdisp()
            print(f"visualización: {v:06o} ({v:04X})")
        elif c == "load":
            import asm11
            asm = asm11.Assembler()
            asm.run(open(a[0], encoding="utf-8").read(), a[0])
            d.halt()
            t = time.time()
            n = d.load(asm.words)
            print(f"{n} palabras en {time.time() - t:.1f} s")
            entry = asm.entry if asm.entry is not None else min(asm.words)
            d.wreg(7, entry)
            if o.run:
                d.run()
                print(f"en marcha desde {entry:06o} ({entry:04X})")
        else:
            raise SystemExit(f"orden desconocida: {c}")


if __name__ == "__main__":
    main()
