"""Type a BASIC program into the running board, as if from its keyboard.

  python tools/typein.py [-p COMn] [--board B] prog.bas [--new] [--run]

The firmware's console reads the PS/2 keyboard only; this tool puts the
characters into its keyboard buffer (kb_buf, a ring of 16) through the
debugger, with the CPU running, waiting for room as the BASIC takes them, so
each line is entered as if typed (and checked as such). --new types NEW
first; --run, RUN at the end. The program is UTF-8 text (the Spanish letters
become the console's codes, as in tools/sdcard.py). For a long program,
tools/flash.py basic put is faster.
"""
import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
BOARD = "tang9k"                    # --board: whose boot image runs there


def symbols():
    """kb_buf, kb_head and kb_tail of the boot image (built as it is now)."""
    import firmware
    sym = firmware.build(BOARD).sym
    return sym["KB_BUF"], sym["KB_HEAD"], sym["KB_TAIL"]


class Typist:
    N = 16                              # KB_N in sw/libsys/keyboard.s

    def __init__(self, dbg, buf, head, tail):
        self.d, self.buf, self.head, self.tail = dbg, buf, head, tail

    def key(self, code, timeout=30.0):
        t0 = time.time()
        while True:                     # room in the ring?
            head, tail = self.d.rmem(self.head), self.d.rmem(self.tail)
            if (tail + 1) % self.N != head:
                break
            if time.time() - t0 > timeout:
                raise RuntimeError("the BASIC does not take the keys (is it running?)")
            time.sleep(0.005)
        a = self.buf + tail
        w = self.d.rmem(a & ~1)
        w = (w & 0x00FF) | (code << 8) if a & 1 else (w & 0xFF00) | code
        self.d.wmem(a & ~1, w)
        self.d.wmem(self.tail, (tail + 1) % self.N)

    def line(self, data):
        for c in data:
            self.key(c)
        self.key(13)                    # Enter


def main():
    ap = argparse.ArgumentParser(description="type a BASIC program into the board")
    ap.add_argument("file")
    ap.add_argument("-p", "--port", help="serial port (otherwise the board is looked for)")
    ap.add_argument("--new", action="store_true", help="type NEW first")
    ap.add_argument("--run", action="store_true", help="type RUN at the end")
    ap.add_argument("--board", default="tang9k", choices=("tang9k", "tang20k", "primer20k"),
                    help="the board (its boot image gives the keyboard buffer)")
    o = ap.parse_args()
    global BOARD
    BOARD = o.board
    import load
    import sdcard
    from updp11dbg import Debugger, DebugError
    try:
        lines = sdcard.to_console(open(o.file, encoding="utf-8").read()).split(b"\n")[:-1]
        port = o.port or load.find_port()
        with Debugger(port) as d:
            t = Typist(d, *symbols())
            if o.new:
                t.line(b"NEW")
            for n, line in enumerate(lines, 1):
                t.line(line)
                print(f"\r{n}/{len(lines)} lines", end="", flush=True)
            if o.run:
                t.line(b"RUN")
        print()
    except (sdcard.CardError, DebugError, load.LoadError, RuntimeError, OSError) as e:
        print(f"\ntypein: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
