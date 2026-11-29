"""Modelo de la Xyloni para probar el firmware deprisa (en Python, sobre el modelo ISA).

No es el emulador de la fase 10: modela lo que usa el firmware, a nivel de
registros, y ejecuta el mismo binario que la placa.
  - pantalla: la ventana 160000-167777 es memoria; VGA_FRM avanza cada FRAME
    instrucciones; caracteres de usuario (UADR/UDAT) y CSR
  - teclado PS/2: una cola de bytes (códigos de exploración) que entran de uno en
    uno con interrupción (vector 320, BR4) si IE
  - sonido: guarda FRQ y VOL (y un registro de cambios)
  - SPI: transferencias instantáneas; el CS1 va a una flash W25Q128 modelada
    (9F, 05, 06, 04, 03, 02, 20, D8, AB, B9), de 16 MB
  - GPIO: IN = btn
Uso:
  m = Xyloni()                      # memoria a cero, PC = 001000
  m.cargar(words)                   # {dirección: palabra}
  m.teclear(bytes); m.correr_hasta_espera()
  m.pantalla()                      # 30 filas de 40 códigos
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "model"))
import pdp11_isa  # noqa: E402

GPIO0 = 0o176000
SPI0 = 0o176020
VGA = 0o176030
TECLADO = 0o176040
SONIDO = 0o176050
PANT = 0o160000
VEC_TECLADO = 0o320


class Flash:
    """W25Q128 mínima: órdenes por bytes con el CS bajo."""

    def __init__(self, size=16 * 1024 * 1024):
        self.mem = bytearray(b"\xff" * size)
        self.wel = False
        self.dormida = False
        self.cmd = None
        self.n = 0
        self.adr = 0
        self.errores = []

    def seleccionar(self):
        self.cmd, self.n, self.adr = None, 0, 0

    def soltar(self):
        self.cmd = None

    def byte(self, b):
        n = self.n
        self.n += 1
        if n == 0:
            self.cmd = b
            if self.dormida and b != 0xAB:
                self.cmd = None
                return 0xFF
            if b == 0xAB:
                self.dormida = False
            elif b == 0xB9:
                self.dormida = True
            elif b == 0x06:
                self.wel = True
            elif b == 0x04:
                self.wel = False
            elif b not in (0x9F, 0x05, 0x03, 0x02, 0x20, 0xD8):
                self.errores.append(f"orden {b:02X}")
            return 0xFF
        c = self.cmd
        if c == 0x9F:
            return (0xEF, 0x70, 0x18)[n - 1] if n <= 3 else 0
        if c == 0x05:
            return 2 if self.wel else 0
        if c in (0x03, 0x02, 0x20, 0xD8):
            if n <= 3:
                self.adr = (self.adr << 8) | b
                if n == 3 and c in (0x20, 0xD8):
                    if not self.wel:
                        self.errores.append("borrar sin WEL")
                    else:
                        size = 4096 if c == 0x20 else 65536
                        a = self.adr & ~(size - 1)
                        self.mem[a:a + size] = b"\xff" * size
                        self.wel = False
                return 0xFF
            if c == 0x03:
                v = self.mem[(self.adr + n - 4) % len(self.mem)]
                return v
            if c == 0x02:
                if not self.wel and n == 4:
                    self.errores.append("grabar sin WEL")
                if self.wel or n > 4:
                    a = (self.adr & ~0xFF) | ((self.adr + n - 4) & 0xFF)
                    self.mem[a] &= b
                return 0xFF
        return 0xFF

    def fin_orden(self):
        if self.cmd == 0x02:
            self.wel = False
        self.cmd = None


class Xyloni(pdp11_isa.CPU):
    FRAME = 20000                       # instrucciones por cuadro (60 Hz)

    def __init__(self):
        super().__init__(odd_trap=True)     # como la placa: trap al vector 4
        self.flash = Flash()
        self.kq = bytearray()           # bytes del teclado por llegar
        self.k_done = False
        self.k_ie = False
        self.k_buf = 0
        self.k_gap = 0                  # instrucciones hasta el siguiente byte
        self.frm = 0
        self.vbl = False
        self.uch = False
        self.uadr = 0
        self.uram = bytearray(512)
        self.frq = 0
        self.vol = 0
        self.sonidos = []               # (instrucción, frq, vol)
        self.spi_cs = 0
        self.spi_dat = 0xFF
        self.spi_div = 255
        self.btn = 0
        self.pasos = 0

    # ------------------------------------------------------------ E/S
    def io_r(self, a):
        if a == VGA:
            return (0o200 if self.vbl else 0) | (1 if self.uch else 0)
        if a == VGA + 2:
            return self.frm & 0xFFFF
        if a == VGA + 4:
            return self.uadr
        if a == VGA + 6:
            v = self.uram[self.uadr]
            self.uadr = (self.uadr + 1) & 0o777
            return v
        if a == TECLADO:
            return (0o200 if self.k_done else 0) | (0o100 if self.k_ie else 0)
        if a == TECLADO + 2:
            self.k_done = False
            return self.k_buf
        if a == SONIDO:
            return self.frq
        if a == SONIDO + 2:
            return self.vol
        if a == SPI0:
            return (self.spi_cs << 8) | 0o200
        if a == SPI0 + 2:
            return self.spi_dat
        if a == SPI0 + 4:
            return self.spi_div
        if a == GPIO0 + 6:
            return self.btn
        if GPIO0 <= a < GPIO0 + 0o100:
            return 0
        return None

    def io_w(self, a, v):
        if a == VGA:
            if not v & 0o200:
                self.vbl = False
            self.uch = bool(v & 1)
            return True
        if a == VGA + 4:
            self.uadr = v & 0o777
            return True
        if a == VGA + 6:
            self.uram[self.uadr] = v & 0xFF
            self.uadr = (self.uadr + 1) & 0o777
            return True
        if a == TECLADO:
            self.k_ie = bool(v & 0o100)
            return True
        if a == SONIDO:
            self.frq = v
            self.sonidos.append((self.pasos, self.frq, self.vol))
            return True
        if a == SONIDO + 2:
            self.vol = v & 0xF
            self.sonidos.append((self.pasos, self.frq, self.vol))
            return True
        if a == SPI0:
            cs = (v >> 8) & 3
            if (cs & 2) and not (self.spi_cs & 2):
                self.flash.seleccionar()
            if not (cs & 2) and (self.spi_cs & 2):
                self.flash.fin_orden()
            self.spi_cs = cs
            return True
        if a == SPI0 + 2:
            b = v & 0xFF
            self.spi_dat = self.flash.byte(b) if self.spi_cs & 2 else 0xFF
            return True
        if a == SPI0 + 4:
            self.spi_div = v & 0xFF
            return True
        if GPIO0 <= a < GPIO0 + 0o100:
            return True
        return False

    def rw(self, a):
        a &= 0xFFFF
        if a >= 0o170000 and not self.is_psw(a):
            v = self.io_r(a & 0xFFFE)
            if v is not None:
                return v & 0xFFFF
        return super().rw(a)

    def rb(self, a):
        a &= 0xFFFF
        if a >= 0o170000 and not self.is_psw(a):
            v = self.io_r(a & 0xFFFE)
            if v is not None:
                return (v >> 8) & 0xFF if a & 1 else v & 0xFF
        return super().rb(a)

    def ww(self, a, v):
        a &= 0xFFFF
        if a >= 0o170000 and not self.is_psw(a) and self.io_w(a, v & 0xFFFF):
            return
        super().ww(a, v)

    def wb(self, a, v):
        a &= 0xFFFF
        if a >= 0o170000 and not self.is_psw(a):
            w = self.io_r(a & 0xFFFE)
            if w is not None:
                w = (w & 0x00FF) | ((v & 0xFF) << 8) if a & 1 else (w & 0xFF00) | (v & 0xFF)
                if self.io_w(a & 0xFFFE, w):
                    return
        super().wb(a, v)

    # ------------------------------------------------------------ uso
    def cargar(self, words, pc=0o1000):
        for a, w in words.items():
            self.mem[a] = w & 0xFF
            self.mem[a + 1] = w >> 8
        self.r[7] = pc
        self.psw = 0o340

    def teclear(self, data):
        self.kq.extend(data)

    def paso(self):
        self.pasos += 1
        if self.pasos % self.FRAME == 0:
            self.frm += 1
            self.vbl = True
        if self.kq and not self.k_done:
            if self.k_gap > 0:
                self.k_gap -= 1
            else:
                self.k_buf = self.kq.pop(0)
                self.k_done = True
                self.k_gap = 300
        if self.k_done and self.k_ie and ((self.psw >> 5) & 7) < 4:
            self.interrupt(VEC_TECLADO)
        self.step()

    def correr(self, n):
        for _ in range(n):
            if self.halted:
                return
            self.paso()

    def correr_hasta_espera(self, pc_espera, limite=50_000_000):
        """Corre hasta que no quedan teclas y el firmware pasa varias veces por
        pc_espera (la entrada de k_getc) sin tecla: espera a que se pulse otra."""
        n, vueltas = 0, 0
        while n < limite and not self.halted:
            self.paso()
            n += 1
            if self.r[7] == pc_espera:
                if self.kq or self.k_done:
                    vueltas = 0
                else:
                    vueltas += 1
                    if vueltas > 3:
                        return n
        return n

    def pantalla(self):
        out = []
        for f in range(30):
            row = []
            for c in range(40):
                a = PANT + 2 * (f * 40 + c)
                row.append(self.mem[a] | (self.mem[a + 1] << 8))
            out.append(row)
        return out
