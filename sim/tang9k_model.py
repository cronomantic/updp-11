"""Model of the Tang Nano 9K for testing the firmware quickly (in Python, on top of the ISA model).

It is not the phase 10 emulator: it models what the firmware uses, at register
level, and runs the same binary as the board.
  - screen: the 160000-167777 window is memory; VGA_FRM advances every FRAME
    instructions; user characters (UADR/UDAT) and CSR, with the VBL interrupt
    (vector 314, BR4) if IE
  - PS/2 keyboard: a queue of bytes (scan codes) that arrive one at a time
    with an interrupt (vector 320, BR4) if IE
  - sound: keeps FRQ and VOL (and a log of changes)
  - SPI: instant transfers; CS1 goes to a modelled SPI flash
    (9F, 05, 06, 04, 03, 02, 20, D8, AB, B9), 4 MB as the board's P25Q32U
  - GPIO: IN = btn
  - timer TIM0 (CSR, CSB, CTR; prescaler, REP, DONE, IE: vector 304, BR6), at
    CYCLES clock cycles per instruction
  - mapping registers (KISAR0-7, MAPX0-7, SR0; 23-bit physical addresses)
    and the 8184 KB of RAM of the PSRAM: what is above the first 56 KB is in
    xmem; the I/O page (KISAR 177600 with MAPX 0 on page 7, or the last frame)
    is the 160000-177777 window
Usage:
  m = Tang9K()                      # zeroed memory, PC = 001000
  m.load(words)                     # {address: word}
  m.type_keys(bytes); m.run_until_wait()
  m.screen()                        # 30 rows of 40 codes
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
KEYBOARD = 0o176040
SOUND = 0o176050
SCREEN = 0o160000
KISAR = 0o172340
MAPX = 0o172360
SR0 = 0o177572
VEC_KBD = 0o320
VEC_VGA = 0o314
TIM0 = 0o176010
VEC_TIM0 = 0o304


class Flash:
    """Minimal SPI flash: byte-wise commands while CS is low."""

    def __init__(self, size=4 * 1024 * 1024):
        self.mem = bytearray(b"\xff" * size)
        self.wel = False
        self.asleep = False
        self.cmd = None
        self.n = 0
        self.adr = 0
        self.errors = []

    def select(self):
        self.cmd, self.n, self.adr = None, 0, 0

    def release(self):
        self.cmd = None

    def byte(self, b):
        n = self.n
        self.n += 1
        if n == 0:
            self.cmd = b
            if self.asleep and b != 0xAB:
                self.cmd = None
                return 0xFF
            if b == 0xAB:
                self.asleep = False
            elif b == 0xB9:
                self.asleep = True
            elif b == 0x06:
                self.wel = True
            elif b == 0x04:
                self.wel = False
            elif b not in (0x9F, 0x05, 0x03, 0x02, 0x20, 0xD8):
                self.errors.append(f"command {b:02X}")
            return 0xFF
        c = self.cmd
        if c == 0x9F:
            return (0x85, 0x60, 0x16)[n - 1] if n <= 3 else 0
        if c == 0x05:
            return 2 if self.wel else 0
        if c in (0x03, 0x02, 0x20, 0xD8):
            if n <= 3:
                self.adr = (self.adr << 8) | b
                if n == 3 and c in (0x20, 0xD8):
                    if not self.wel:
                        self.errors.append("erase without WEL")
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
                    self.errors.append("program without WEL")
                if self.wel or n > 4:
                    a = (self.adr & ~0xFF) | ((self.adr + n - 4) & 0xFF)
                    self.mem[a] &= b
                return 0xFF
        return 0xFF

    def end_command(self):
        if self.cmd == 0x02:
            self.wel = False
        self.cmd = None


class SDCard:
    """SD card in SPI mode, SDHC (block addressing): CMD0, 8, 55/41, 58, 16, 17
    and 24, byte by byte. Blocks that were never written read as E5. present =
    False models an empty slot (MISO stays high)."""

    def __init__(self, blocks=65536, hc=True):
        self.blocks = blocks
        self.hc = hc
        self.data = {}                  # block -> bytes(512)
        self.present = True
        self.ready = False              # ACMD41 done
        self.acmd = False               # the next command is an ACMD
        self.out = []                   # bytes still to send on MISO
        self.cmd = []                   # command bytes being received
        self.wblock = None              # CMD24: block being written
        self.wbuf = None                # None: waiting for the FE token
        self.errors = []

    def select(self):
        self.cmd = []
        self.out = []

    def release(self):
        self.cmd = []
        self.wblock = self.wbuf = None

    def read_block(self, n):
        return self.data.get(n, b"\xe5" * 512)

    def byte(self, b):
        if not self.present:
            return 0xFF
        r = self.out.pop(0) if self.out else 0xFF
        if self.wblock is not None:     # CMD24 data phase
            if self.wbuf is None:
                if b == 0xFE:
                    self.wbuf = bytearray()
            else:
                self.wbuf.append(b)
                if len(self.wbuf) == 514:       # 512 bytes and the CRC
                    self.data[self.wblock] = bytes(self.wbuf[:512])
                    self.wblock = self.wbuf = None
                    self.out = [0x05, 0x00, 0x00, 0xFF]   # data response, then busy
            return r
        if not self.cmd and (b & 0xC0) != 0x40:
            return r
        self.cmd.append(b)
        if len(self.cmd) < 6:
            return r
        idx, arg = self.cmd[0] & 0x3F, int.from_bytes(bytes(self.cmd[1:5]), "big")
        self.cmd = []
        acmd, self.acmd = self.acmd, False
        idle = 0x00 if self.ready else 0x01
        if idx == 0:
            self.ready = False
            self.out = [0xFF, 0x01]
        elif idx == 8:
            self.out = [0xFF, 0x01, 0x00, 0x00, 0x01, arg & 0xFF]
        elif idx == 55:
            self.acmd = True
            self.out = [0xFF, idle]
        elif idx == 41 and acmd:
            self.out = [0xFF, idle]     # busy once, then ready
            self.ready = True
        elif idx == 58:
            self.out = [0xFF, 0x00, 0xC0 if self.hc else 0x80, 0xFF, 0x80, 0x00]
        elif idx == 16:
            self.out = [0xFF, 0x00]
        elif idx in (17, 24):
            n = arg if self.hc else arg // 512
            if not self.ready or n >= self.blocks:
                self.errors.append(f"CMD{idx} {n}")
                self.out = [0xFF, 0x04]
            elif idx == 17:
                self.out = [0xFF, 0x00, 0xFF, 0xFE] + list(self.read_block(n)) + [0xFF, 0xFF]
            else:
                self.out = [0xFF, 0x00]
                self.wblock = n
        else:
            self.errors.append(f"CMD{idx}")
            self.out = [0xFF, 0x04]     # illegal command
        return r


class Tang9K(pdp11_isa.CPU):
    FRAME = 20000                       # instructions per frame (60 Hz)

    def __init__(self):
        super().__init__(odd_trap=True)     # like the board: trap to vector 4
        self.flash = Flash()
        self.sd = SDCard()
        self.kq = bytearray()           # keyboard bytes still to arrive
        self.k_done = False
        self.k_ie = False
        self.k_buf = 0
        self.k_gap = 0                  # instructions until the next byte
        self.frm = 0
        self.vbl = False
        self.vga_ie = False
        self.uch = False
        self.uadr = 0
        self.uram = bytearray(512)
        self.frq = 0
        self.vol = 0
        self.sounds = []                # (instruction, frq, vol)
        self.spi_cs = 0
        self.spi_dat = 0xFF
        self.spi_div = 255
        self.btn = 0
        self.steps = 0
        self.t_csr = 0                  # timer TIM0
        self.t_csb = 0
        self.t_ctr = 0
        self.t_pre = 0                  # cycles left of the prescaler step
        self.kisar = [0] * 8
        self.mapx = [0] * 8
        self.sr0 = 0
        self.xmem = bytearray(8 * 1024 * 1024)  # physical memory above 160000

    # ------------------------------------------------------------ I/O
    def io_r(self, a):
        if a == VGA:
            return ((0o200 if self.vbl else 0) | (0o100 if self.vga_ie else 0)
                    | (1 if self.uch else 0))
        if a == VGA + 2:
            return self.frm & 0xFFFF
        if a == VGA + 4:
            return self.uadr
        if a == VGA + 6:
            v = self.uram[self.uadr]
            self.uadr = (self.uadr + 1) & 0o777
            return v
        if a == KEYBOARD:
            return (0o200 if self.k_done else 0) | (0o100 if self.k_ie else 0)
        if a == KEYBOARD + 2:
            self.k_done = False
            return self.k_buf
        if a == SOUND:
            return self.frq
        if a == SOUND + 2:
            return self.vol
        if a == SPI0:
            return (self.spi_cs << 8) | 0o200
        if a == SPI0 + 2:
            return self.spi_dat
        if a == SPI0 + 4:
            return self.spi_div
        if KISAR <= a < KISAR + 16:
            return self.kisar[(a - KISAR) >> 1]
        if MAPX <= a < MAPX + 16:
            return self.mapx[(a - MAPX) >> 1]
        if a == SR0:
            return self.sr0
        if a == GPIO0 + 6:
            return self.btn
        if a == TIM0:
            return self.t_csr
        if a == TIM0 + 2:
            return self.t_csb
        if a == TIM0 + 4:
            return self.t_ctr
        if GPIO0 <= a < GPIO0 + 0o100:
            return 0
        return None

    def io_w(self, a, v):
        if a == VGA:
            if not v & 0o200:
                self.vbl = False
            self.vga_ie = bool(v & 0o100)
            self.uch = bool(v & 1)
            return True
        if a == VGA + 4:
            self.uadr = v & 0o777
            return True
        if a == VGA + 6:
            self.uram[self.uadr] = v & 0xFF
            self.uadr = (self.uadr + 1) & 0o777
            return True
        if a == KEYBOARD:
            self.k_ie = bool(v & 0o100)
            return True
        if a == SOUND:
            self.frq = v
            self.sounds.append((self.steps, self.frq, self.vol))
            return True
        if a == SOUND + 2:
            self.vol = v & 0xF
            self.sounds.append((self.steps, self.frq, self.vol))
            return True
        if a == SPI0:
            cs = (v >> 8) & 3
            if (cs & 2) and not (self.spi_cs & 2):
                self.flash.select()
            if not (cs & 2) and (self.spi_cs & 2):
                self.flash.end_command()
            if (cs & 1) and not (self.spi_cs & 1):
                self.sd.select()
            if not (cs & 1) and (self.spi_cs & 1):
                self.sd.release()
            self.spi_cs = cs
            return True
        if a == SPI0 + 2:
            b = v & 0xFF
            if self.spi_cs & 2:
                self.spi_dat = self.flash.byte(b)
            elif self.spi_cs & 1:
                self.spi_dat = self.sd.byte(b)
            else:
                self.spi_dat = 0xFF
            return True
        if a == SPI0 + 4:
            self.spi_div = v & 0xFF
            return True
        if KISAR <= a < KISAR + 16:
            self.kisar[(a - KISAR) >> 1] = v & 0o177600
            return True
        if MAPX <= a < MAPX + 16:
            self.mapx[(a - MAPX) >> 1] = v & 1
            return True
        if a == SR0:
            self.sr0 = v & 1
            return True
        if a == TIM0:
            if v & 1 and not self.t_csr & 1:      # RUN: load the count
                self.t_ctr = self.t_csb
                self.t_pre = 0
            self.t_csr = (v & 0o77577) | (self.t_csr & 0o100200 & v)
            return True
        if a == TIM0 + 2:
            self.t_csb = v
            self.t_ctr = v
            return True
        if GPIO0 <= a < GPIO0 + 0o100:
            return True
        return False

    def xlate(self, a):
        """Virtual address -> (address for the 64 KB view, or None; physical
        address in xmem, or None)."""
        if not self.sr0:
            return a, None
        p = a >> 13
        k = self.kisar[p] >> 7
        if p == 7 and k == 0o777 and not self.mapx[p]:
            return 0o160000 | (a & 0o17777), None     # the I/O page
        fr = (self.mapx[p] << 9) | k
        if fr >= 1023:                  # the last frame: the I/O page too
            return 0o160000 | (a & 0o17777), None
        phys = (fr << 13) | (a & 0o17777)
        if phys < 0o160000:
            return phys, None
        return None, phys

    def rw(self, a):
        a, x = self.xlate(a & 0xFFFF)
        if x is not None:
            if x & 1:
                raise pdp11_isa.OddAddress(x)
            return self.xmem[x] | (self.xmem[x + 1] << 8)
        if a >= 0o170000 and not self.is_psw(a):
            v = self.io_r(a & 0xFFFE)
            if v is not None:
                return v & 0xFFFF
        return super().rw(a)

    def rb(self, a):
        a, x = self.xlate(a & 0xFFFF)
        if x is not None:
            return self.xmem[x]
        if a >= 0o170000 and not self.is_psw(a):
            v = self.io_r(a & 0xFFFE)
            if v is not None:
                return (v >> 8) & 0xFF if a & 1 else v & 0xFF
        return super().rb(a)

    def ww(self, a, v):
        a, x = self.xlate(a & 0xFFFF)
        if x is not None:
            if x & 1:
                raise pdp11_isa.OddAddress(x)
            self.xmem[x] = v & 0xFF
            self.xmem[x + 1] = (v >> 8) & 0xFF
            return
        if a >= 0o170000 and not self.is_psw(a) and self.io_w(a, v & 0xFFFF):
            return
        super().ww(a, v)

    def wb(self, a, v):
        a, x = self.xlate(a & 0xFFFF)
        if x is not None:
            self.xmem[x] = v & 0xFF
            return
        if a >= 0o170000 and not self.is_psw(a):
            w = self.io_r(a & 0xFFFE)
            if w is not None:
                w = (w & 0x00FF) | ((v & 0xFF) << 8) if a & 1 else (w & 0xFF00) | (v & 0xFF)
                if self.io_w(a & 0xFFFE, w):
                    return
        super().wb(a, v)

    # ------------------------------------------------------------ use
    def load(self, words, pc=0o1000):
        for a, w in words.items():
            self.mem[a] = w & 0xFF
            self.mem[a + 1] = w >> 8
        self.r[7] = pc
        self.psw = 0o340

    def type_keys(self, data):
        self.kq.extend(data)

    CYCLES = 21                         # 25 MHz clock cycles per instruction (about)
    PRESCALE = (1, 8, 64, 1024)

    def timer(self):
        if not self.t_csr & 1:
            return
        self.t_pre -= self.CYCLES
        while self.t_pre <= 0 and self.t_csr & 1:
            self.t_pre += self.PRESCALE[(self.t_csr >> 2) & 3]
            self.t_ctr = (self.t_ctr - 1) & 0xFFFF
            if self.t_ctr == 0:
                if self.t_csr & 0o200:
                    self.t_csr |= 0o100000          # OVF
                self.t_csr |= 0o200                 # DONE
                self.t_csr ^= 0o40                  # OUT
                if self.t_csr & 2:
                    self.t_ctr = self.t_csb or 0x10000
                else:
                    self.t_csr &= ~1

    def tick(self):
        self.steps += 1
        self.timer()
        if self.steps % self.FRAME == 0:
            self.frm += 1
            self.vbl = True
        if self.kq and not self.k_done:
            if self.k_gap > 0:
                self.k_gap -= 1
            else:
                self.k_buf = self.kq.pop(0)
                self.k_done = True
                self.k_gap = 300
        prio = (self.psw >> 5) & 7
        if prio < 6 and self.t_csr & 0o300 == 0o300:
            self.interrupt(VEC_TIM0)
        elif prio < 4:
            if self.k_done and self.k_ie:
                self.interrupt(VEC_KBD)
            elif self.vbl and self.vga_ie:
                self.interrupt(VEC_VGA)
        self.step()

    def run_for(self, n):
        for _ in range(n):
            if self.halted:
                return
            self.tick()

    def run_until_wait(self, wait_pc, limit=50_000_000):
        """Runs until no keys are left and the firmware passes wait_pc (the
        entry of k_getc) several times with no key: it is waiting for another."""
        n, passes = 0, 0
        while n < limit and not self.halted:
            self.tick()
            n += 1
            if self.r[7] == wait_pc:
                if self.kq or self.k_done:
                    passes = 0
                else:
                    passes += 1
                    if passes > 3:
                        return n
        return n

    def screen(self):
        out = []
        for f in range(30):
            row = []
            for c in range(40):
                a = SCREEN + 2 * (f * 40 + c)
                row.append(self.mem[a] | (self.mem[a + 1] << 8))
            out.append(row)
        return out
