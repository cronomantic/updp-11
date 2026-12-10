"""Load a PDP-11 program into the board through the ROM monitor and run it.

Usage:
  python tools/load.py program.s [options]

  -p, --port COMn        serial port (default: the board's, if only one is found)
  -b, --baud N           115200 by default
  --entry ADDR           entry address (default: the one from ".end start")
  --no-verify            do not read back what was deposited with E
  --no-run               only load (and verify)
  --no-terminal          run and exit, without staying as a terminal

Steps: assemble with tools/asm11.py, synchronise with the monitor (prompt "@ "),
deposit with D commands, read back with E and compare, start with G and stay
as a terminal: show what the board writes and send it the keyboard. Ctrl+] or
Ctrl+C to quit.

Monitor addresses are written in octal; here they are also shown in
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
LINE_MAX = 60                       # the monitor accepts 62 characters per line
ROM_LO, ROM_HI = 0o174000, 0o176000
MON_LO = 0o017400                   # monitor stack and buffer up to 020000


class LoadError(Exception):
    pass


# --------------------------------------------------------------------------
# Dialogue with the monitor
# --------------------------------------------------------------------------
class Monitor:
    """Talks to the monitor through a port with write(bytes) and a blocking read(n)."""

    def __init__(self, port, timeout=2.0):
        self.port = port
        self.timeout = timeout

    def _until(self, marker, timeout=None):
        buf = b""
        limit = time.monotonic() + (timeout or self.timeout)
        while marker not in buf:
            if time.monotonic() > limit:
                raise LoadError(f"the monitor does not answer (received: {buf[-80:]!r})")
            buf += self.port.read(256)
        return buf

    def drain(self, quiet=0.3):
        """Discard whatever arrives until the line goes quiet."""
        last = time.monotonic()
        while time.monotonic() - last < quiet:
            if self.port.read(256):
                last = time.monotonic()

    def sync(self):
        """Bring the monitor to a clean prompt, with no prompts pending on the line."""
        for _ in range(3):
            self.port.write(b"\r")
            try:
                self._until(PROMPT, 1.5)
            except LoadError:
                continue
            self.drain()
            # One more empty line: it must answer exactly one prompt
            self.port.write(b"\r")
            try:
                self._until(PROMPT, 1.5)
            except LoadError:
                continue
            self.drain()
            return
        raise LoadError("the monitor prompt \"@ \" does not appear: is the board programmed? "
                        "Try pressing BTN1")

    def command(self, line):
        """Send a command and return the reply (without the echo or the prompt)."""
        self.port.write(line.encode("ascii") + b"\r")
        out = self._until(PROMPT).decode("latin-1")
        body = out[:out.rfind("@ ")]
        if body.rstrip().endswith("?"):
            raise LoadError(f"the monitor rejects the command {line!r}")
        echo = body.find(line.upper())
        return body[echo + len(line):] if echo >= 0 else body

    def deposit(self, addr, values):
        """Deposit consecutive words with D commands, in lines of up to LINE_MAX."""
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
# Program
# --------------------------------------------------------------------------
def assemble(path):
    asm = Assembler()
    try:
        words, _ = asm.run(open(path, encoding="utf-8").read(), path)
    except AsmError as e:
        raise LoadError(f"{path}: {e}")
    return words, asm.entry


def blocks(words):
    """Group {address: word} into consecutive runs [(start, [words])]."""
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
            raise LoadError(f"the program writes into the ROM ({a:06o} / {a:04X})")
        if MON_LO <= a < 0o020000:
            print(f"warning: {a:06o} ({a:04X}) is in the monitor area (stack and buffer); "
                  "loading may fail")
            return


def load(mon, words, verify=True, log=print):
    bl = blocks(words)
    total = sum(len(v) for _, v in bl)
    t0 = time.monotonic()
    for a, vals in bl:
        mon.deposit(a, vals)
    log(f"deposited {total} words in {len(bl)} run(s) in {time.monotonic() - t0:.1f} s")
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
            gs = "nothing" if g is None else f"{g:06o}"
            raise LoadError(f"verify: {len(bad)} word(s) differ; the first at "
                            f"{a:06o} ({a:04X}): {gs}, expected {e:06o}")
        log("verified with E")


# --------------------------------------------------------------------------
# Serial port and terminal
# --------------------------------------------------------------------------
def find_port():
    """The board's UART: the Tang boards' debugger (BL702 or BL616) shows up as an
    FT2232 (0403:6010) with JTAG on its first interface and the UART on the second."""
    from serial.tools import list_ports
    ftdi = [p for p in list_ports.comports() if p.vid == 0x0403 and p.pid == 0x6010]
    if len(ftdi) == 1:
        return ftdi[0].device
    # interface 1 (channel B): ":1.1" in the USB location, or a serial number ending in B
    c = [p for p in ftdi if (p.location or "").endswith(".1")
         or (p.serial_number or "").upper().endswith("B")]
    if len(c) == 1:
        return c[0].device
    ports = ", ".join(f"{p.device} ({p.description})" for p in list_ports.comports()) or "none"
    raise LoadError(f"cannot find the board's UART; give it with -p. Ports: {ports}")


def terminal(port):
    """Show what arrives and send the keyboard until Ctrl+] or Ctrl+C."""
    stop = threading.Event()

    def reader():
        while not stop.is_set():
            data = port.read(256)
            if data:
                sys.stdout.write(data.decode("latin-1").replace("\r\n", "\n").replace("\r", ""))
                sys.stdout.flush()

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    print("[terminal: Ctrl+] to quit]")
    try:
        if os.name == "nt":
            import msvcrt
            while True:
                if msvcrt.kbhit():
                    ch = msvcrt.getwch()
                    if ch == "\x1d":
                        break
                    if ch in ("\x00", "\xe0"):          # special keys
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
    print("\n[end of terminal]")


def main(argv=None):
    ap = argparse.ArgumentParser(description="Load and run a program on the uPDP-11")
    ap.add_argument("program")
    ap.add_argument("-p", "--port")
    ap.add_argument("-b", "--baud", type=int, default=115200)
    ap.add_argument("--entry")
    ap.add_argument("--no-verify", action="store_true")
    ap.add_argument("--no-run", action="store_true")
    ap.add_argument("--no-terminal", action="store_true")
    a = ap.parse_args(argv)

    try:
        words, entry = assemble(a.program)
        if a.entry:
            entry = parse_number(a.entry)
        if not words:
            raise LoadError("the program is empty")
        check_range(words)
        if entry is None:
            entry = min(words)
            print(f"no \".end start\": entry at the first address, {entry:06o} ({entry:04X})")
        lo, hi = min(words), max(words) + 2
        print(f"{a.program}: {len(words)} words, {lo:06o}-{hi - 2:06o} "
              f"({lo:04X}-{hi - 2:04X}), entry {entry:06o} ({entry:04X})")

        import serial
        name = a.port or find_port()
        port = serial.Serial(name, a.baud, timeout=0.05)
        print(f"port {name} at {a.baud} baud")
        mon = Monitor(port)
        mon.sync()
        load(mon, words, verify=not a.no_verify)
        if a.no_run:
            return 0
        mon.go(entry)
        print(f"G {entry:06o} ({entry:04X})")
        if a.no_terminal:
            return 0
        terminal(port)
        return 0
    except LoadError as e:
        print(f"error: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
