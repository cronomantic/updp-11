"""Flash de configuración de la Xyloni, con el depurador (docs/soc.md §8.9).

La flash (128 Mbit) va en el CS1 del SPI. El bitstream ocupa el principio; el
firmware que arranca la ROM (sw/monitor/xyloni.s) va en FL_FW = 0x200000, con
la cabecera de tools/firmware.py. Para usarla, la herramienta para la CPU, carga
sw/flash/escritor.s y el búfer en la RAM con el depurador y lo deja correr.

  python tools/flash.py [-p COMn] id                 fabricante, tipo y capacidad
  python tools/flash.py grabar prog.s [--arrancar]   firmware (asm11) en FL_FW
  python tools/flash.py borrar                       quita el firmware: la ROM entra
                                                     en el monitor
  python tools/flash.py leer DIR [N]                 N bytes (256) desde DIR
  python tools/flash.py escribir DIR fichero.bin     datos crudos en DIR (alineada a
                                                     4 KB, a partir de FL_FW)
  python tools/flash.py orden B1 B2 ...              bytes sueltos con el CS activo
                                                     (hexadecimal); muestra lo recibido

De fábrica, la flash trae un bitstream en 0x000000 y una aplicación RISC-V en
0x0E0000-0x13FFFF: la herramienta no escribe por debajo de FL_FW.
Las direcciones de la flash, en hexadecimal (0x opcional). Con --arrancar, tras
grabar salta a 174000 como en el arranque en frío y la ROM arranca el firmware;
si no, la CPU queda parada (BTN1 la reinicia).
"""
import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import firmware  # noqa: E402
from asm11 import Assembler, AsmError  # noqa: E402
from updp11dbg import Debugger, DebugError  # noqa: E402

INC = os.path.join(ROOT, "sw", "socs", "xyloni")
ESCRITOR = os.path.join(ROOT, "sw", "flash", "escritor.s")
BUF = 0o10000                   # búfer en la RAM: 010000-157777 (la pantalla está en 160000)
BUF_MAX = 0o150000              # 53.248 bytes
SECTOR = 4096
PSW_ALTA = 0o340                # prioridad 7: sin interrupciones mientras corre


class FlashError(Exception):
    pass


def ensamblar(path):
    asm = Assembler([INC])
    try:
        words, sym = asm.run(open(path, encoding="utf-8").read(), path)
    except AsmError as e:
        raise FlashError(f"{path}: {e}")
    return words, sym, asm.entry


class Flash:
    """Operaciones sobre la flash con una sesión del depurador abierta."""

    def __init__(self, dbg):
        self.d = dbg
        self.words, self.sym, self.entry = ensamblar(ESCRITOR)
        if max(self.words) >= BUF:
            raise FlashError("el escritor no cabe por debajo del búfer")
        if not self.d.status().halted:
            self.d.halt()
        self.d.load(self.words)

    def _op(self, op, adr=0, n=0, timeout=10.0):
        p = {"P_OP": op, "P_AHI": adr >> 16, "P_ALO": adr & 0xFFFF, "P_LEN": n, "P_BUF": BUF}
        self.d.wmem_block([(self.sym[k], v) for k, v in p.items()])
        self.d.wreg(6, self.sym["PILA"])
        self.d.wreg(8, PSW_ALTA)
        self.d.wreg(7, self.entry)
        self.d.run()
        t = time.time()
        while not self.d.status().halted:
            if time.time() - t > timeout:
                self.d.halt()
                raise FlashError("el escritor no termina (¿la flash no contesta?)")
            time.sleep(0.02)
        r0, r1, r2 = self.d.rreg(0), self.d.rreg(1), self.d.rreg(2)
        if r0 == 1:
            raise FlashError("operación desconocida")
        if r0 == 3:
            raise FlashError(f"la verificación falla en 0x{adr + r1 - BUF:06X}")
        if r0 != 0:
            raise FlashError(f"el escritor acaba con R0 = {r0:o}")
        return r1, r2

    def ident(self):
        return self._op(1)

    def leer(self, adr, n):
        total, out = n, bytearray()
        n += n % 2
        while n > 0:
            k = min(n, BUF_MAX)
            self._op(3, adr, k)
            for i in range(0, k, 2):
                w = self.d.rmem(BUF + i)
                out += bytes((w & 0xFF, w >> 8))
            adr, n = adr + k, n - k
        return bytes(out[:total])

    def escribir(self, adr, data):
        """Borra lo necesario desde adr (alineada a 4 KB), graba y verifica."""
        if adr % SECTOR:
            raise FlashError(f"0x{adr:06X} no está alineada a 4 KB")
        if adr < firmware.FL_FW:
            raise FlashError(f"0x{adr:06X}: por debajo de 0x{firmware.FL_FW:06X} está el bitstream")
        data = bytes(data) + (b"\xff" if len(data) % 2 else b"")
        step = BUF_MAX - BUF_MAX % SECTOR
        for off in range(0, len(data), step):
            part = data[off:off + step]
            self.d.wmem_block([(BUF + i, part[i] | (part[i + 1] << 8))
                               for i in range(0, len(part), 2)])
            sectors = (len(part) + SECTOR - 1) // SECTOR
            self._op(2, adr + off, len(part), timeout=5.0 + 0.5 * sectors)

    def orden(self, data):
        data = bytes(data) + (b"\x00" if len(data) % 2 else b"")
        self.d.wmem_block([(BUF + i, data[i] | (data[i + 1] << 8)) for i in range(0, len(data), 2)])
        self._op(4, 0, len(data))
        out = bytearray()
        for i in range(0, len(data), 2):
            w = self.d.rmem(BUF + i)
            out += bytes((w & 0xFF, w >> 8))
        return bytes(out)

    def borrar_fw(self):
        """Pone la cabecera del firmware a FF (borra su primer sector)."""
        self.escribir(firmware.FL_FW, b"\xff" * 16)

    def arrancar(self):
        self.d.wreg(8, PSW_ALTA)
        self.d.wreg(7, 0o174000)
        self.d.run()


def hexnum(s):
    s = s.strip().lower()
    return int(s[2:] if s.startswith("0x") else s, 16)


def volcado(adr, data):
    for i in range(0, len(data), 16):
        row = data[i:i + 16]
        txt = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
        print(f"{adr + i:06X}  {' '.join(f'{b:02X}' for b in row):<47}  {txt}")


def main():
    ap = argparse.ArgumentParser(description="Flash de configuración de la Xyloni")
    ap.add_argument("-p", "--port", help="puerto serie (si no, se busca la Xyloni)")
    ap.add_argument("orden", choices=["id", "grabar", "borrar", "leer", "escribir", "orden"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--arrancar", action="store_true",
                    help="grabar: arrancar el firmware al terminar")
    o = ap.parse_args()
    port = o.port
    if not port:
        import cargar
        port = cargar.find_port()
    try:
        with Debugger(port) as d:
            f = Flash(d)
            if o.orden == "id":
                m, tc = f.ident()
                cap = tc & 0xFF
                txt = f" ({(1 << cap) * 8 // 1024 // 1024} Mbit)" if 16 <= cap <= 28 else ""
                print(f"JEDEC ID: {m:02X} {tc >> 8:02X} {cap:02X}{txt}")
            elif o.orden == "grabar":
                if len(o.args) != 1:
                    ap.error("grabar FICHERO.s")
                words, _, entry = ensamblar(o.args[0])
                if entry is None:
                    raise FlashError(f"{o.args[0]}: sin dirección de entrada (.end inicio)")
                img = firmware.imagen(words, entry)
                f.escribir(firmware.FL_FW, img)
                print(f"firmware: {len(img) - 10} bytes de {min(words):06o} a {max(words) + 2:06o},"
                      f" entrada {entry:06o}, en 0x{firmware.FL_FW:06X}; verificado")
                if o.arrancar:
                    f.arrancar()
                    print("arrancando")
            elif o.orden == "borrar":
                f.borrar_fw()
                print("firmware borrado: la ROM entrará en el monitor")
            elif o.orden == "leer":
                adr = hexnum(o.args[0])
                n = int(o.args[1], 0) if len(o.args) > 1 else 256
                volcado(adr, f.leer(adr, n))
            elif o.orden == "orden":
                data = bytes(hexnum(x) for x in o.args)
                print(" ".join(f"{b:02X}" for b in f.orden(data)[:len(data)]))
            elif o.orden == "escribir":
                if len(o.args) != 2:
                    ap.error("escribir DIR FICHERO")
                data = open(o.args[1], "rb").read()
                f.escribir(hexnum(o.args[0]), data)
                print(f"{len(data)} bytes en 0x{hexnum(o.args[0]):06X}; verificado")
    except (FlashError, DebugError) as e:
        print(f"error: {e}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
