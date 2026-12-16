"""uPDP-11 debugger over the console UART (see docs/soc.md section 7).

Library and command line. The board enters debug mode on a BREAK followed by
the signature A5 5A C3 3C; it then accepts 6-byte commands and answers with 5,
with CRC-8 (polynomial 07). It leaves with EXIT or after 3 s without commands.

Command-line usage (numbers in octal; 0x... in hexadecimal):

  python tools/updp11dbg.py [-p COMn] regs              registers and PSW
  python tools/updp11dbg.py halt | run | step [n]       halt, continue, single step
  python tools/updp11dbg.py mem ADDR [N]                examine N words
  python tools/updp11dbg.py dep ADDR V1 V2 ...          deposit words
  python tools/updp11dbg.py set R V                     register (r0..r7, pc, sp, psw) = V
  python tools/updp11dbg.py bp 0|1 ADDR | off           breakpoint
  python tools/updp11dbg.py sw V                        console switches (177570)
  python tools/updp11dbg.py disp                        display register (177570)
  python tools/updp11dbg.py load prog.s [--run]         load (and run) a program

As a library:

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
STATUS_TEXT = {ST_OK: "ok", ST_CRC: "bad CRC", ST_CMD: "unknown command",
               ST_BUS: "bus error", ST_RUNNING: "the CPU is not halted"}
CAUSES = ["debugger", "HALT", "breakpoint", "step"]
REG_NAMES = ["R0", "R1", "R2", "R3", "R4", "R5", "SP", "PC", "PSW"]


def crc8(data, c=0):
    for b in data:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ 0x07) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


def packet(cmd, a=0, b=0):
    """6-byte command: cmd, a, b (16 bits, low byte first), CRC."""
    p = bytes([cmd, a & 0xFF, (a >> 8) & 0xFF, b & 0xFF, (b >> 8) & 0xFF])
    return p + bytes([crc8(p)])


class Reply:
    """5-byte reply: status, value (16 bits), info, CRC."""

    def __init__(self, raw):
        if len(raw) != 5:
            raise DebugError(f"incomplete reply ({len(raw)} bytes)")
        if crc8(raw[:4]) != raw[4]:
            raise DebugError("reply with bad CRC")
        self.status = raw[0]
        self.value = raw[1] | (raw[2] << 8)
        self.halted = bool(raw[3] & 1)
        self.cause = (raw[3] >> 1) & 3

    def __repr__(self):
        return (f"Reply({STATUS_TEXT.get(self.status, self.status)}, {self.value:06o}, "
                f"halted={self.halted}, cause={CAUSES[self.cause]})")


class DebugError(Exception):
    pass


class Debugger:
    def __init__(self, port=None, baud=115200, retries=3, ser=None):
        """port: port name; or ser: an already open serial.Serial (not closed)."""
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

    # ------------------------------------------------------------ link
    def enter(self):
        """BREAK + signature, until PING answers. The BREAK, by the driver or, if
        that does not work (the Tang Nano 9K's USB bridge does not make one), as a
        0 byte at 9600 bit/s: the line low for about 100 bits at 115200."""
        for k in range(4):
            self.ser.reset_input_buffer()
            if k % 2 == 0:
                self.ser.send_break(0.01)
            else:
                baud = self.ser.baudrate
                self.ser.baudrate = 9600
                self.ser.write(b"\0")
                self.ser.flush()
                time.sleep(0.005)
                self.ser.baudrate = baud
            time.sleep(0.003)           # the UART discards the BREAK frame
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
        raise DebugError("the board does not enter debug mode")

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
                time.sleep(0.01)        # the board discards the partial command
                continue
            if r.status == ST_CRC:
                last = DebugError("the board received the command with a bad CRC")
                continue
            return r
        raise last or DebugError("no reply")

    def check(self, r, what):
        if r.status != ST_OK:
            raise DebugError(f"{what}: {STATUS_TEXT.get(r.status, r.status)}")
        return r

    # ------------------------------------------------------------ commands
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
                raise DebugError("the CPU does not halt")

    def run(self):
        self.check(self.command(RUN), "RUN")

    def step(self):
        self.check(self.command(STEP), "STEP")
        return self.wait_halted()

    def rreg(self, n):
        return self.check(self.command(RREG, n), f"read {REG_NAMES[n]}").value

    def wreg(self, n, v):
        self.check(self.command(WREG, n, v), f"write {REG_NAMES[n]}")

    def regs(self):
        return [self.rreg(n) for n in range(9)]

    def rmem(self, addr):
        return self.check(self.command(RMEM, addr), f"read {addr:06o}").value

    def wmem(self, addr, v):
        self.check(self.command(WMEM, addr, v), f"write {addr:06o}")

    def wmemb(self, addr, v):
        self.check(self.command(WMEMB, addr, v & 0xFF), f"write byte {addr:06o}")

    def setbp(self, n, addr=None):
        self.check(self.command(SETBP, addr or 0, (n & 1) | (0x100 if addr is not None else 0)),
                   "breakpoint")

    def exit(self):
        self.command(EXIT)
        self.active = False

    def setsw(self, v):
        """Console switches (what the CPU reads at 177570)."""
        self.check(self.command(SETSW, v), "switches")

    def getdisp(self):
        """Display register (what the CPU writes to 177570)."""
        return self.check(self.command(GETDISP), "display").value

    def wmem_block(self, items, window=8):
        """Write [(address, word), ...] in batches of `window` commands without
        waiting for each reply (USB latency dominates when waiting one by one).
        The board copes: each command takes 6 bytes to arrive and its reply 5
        to leave. But on the Tang Nano 20K batches of 16 or more lose commands,
        and the retries made the writes 7 times slower; 8 is as fast as 12.
        Those that fail or do not answer are retried one by one."""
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
        """Deposit {address: word}; return how many."""
        self.wmem_block(sorted(words.items()))
        return len(words)


# ---------------------------------------------------------------- command line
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
        raise SystemExit(f"unknown register: {s}")
    return names[s]


def show_regs(d):
    v = d.regs()
    st = d.status()
    print("  ".join(f"{REG_NAMES[i]}={v[i]:06o} ({v[i]:04X})" for i in range(8)))
    p = v[8]
    flags = "".join(c if p & m else "-" for c, m in zip("NZVC", (8, 4, 2, 1)))
    print(f"PSW={p:06o} ({p:04X})  priority {(p >> 5) & 7}  {flags}  "
          f"({'halted: ' + CAUSES[st.cause] if st.halted else 'running'})")


def main():
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description="uPDP-11 debugger over the serial console")
    ap.add_argument("-p", "--port", help="serial port (otherwise the board is looked for)")
    ap.add_argument("-b", "--baud", type=int, default=115200)
    ap.add_argument("command")
    ap.add_argument("args", nargs="*")
    ap.add_argument("--run", action="store_true", help="load: run after loading")
    o = ap.parse_intermixed_args()      # (Python < 3.13: options between positionals)
    port = o.port
    if not port:
        import load
        port = load.find_port()
    with Debugger(port, o.baud) as d:
        c, a = o.command.lower(), o.args
        if c == "regs":
            if not d.status().halted:
                d.halt()
            show_regs(d)
        elif c == "halt":
            r = d.halt()
            print(f"halted at {r.value:06o} ({r.value:04X})")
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
            print(f"display: {v:06o} ({v:04X})")
        elif c == "load":
            import asm11
            asm = asm11.Assembler()
            asm.run(open(a[0], encoding="utf-8").read(), a[0])
            d.halt()
            t = time.time()
            n = d.load(asm.words)
            print(f"{n} words in {time.time() - t:.1f} s")
            entry = asm.entry if asm.entry is not None else min(asm.words)
            d.wreg(7, entry)
            d.wreg(8, 0o340)            # priority 7: no interrupt (pending from the
            if o.run:                   # program before) before its own vectors
                d.run()
                print(f"running from {entry:06o} ({entry:04X})")
        else:
            raise SystemExit(f"unknown command: {c}")


if __name__ == "__main__":
    main()
