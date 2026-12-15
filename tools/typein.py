"""Type a BASIC program into the running board, as if from its keyboard.

  python tools/typein.py [-p COMn] [--board B] prog.bas [--new] [--run]
  python tools/typein.py [-p COMn] [--board B] --keys TEXT

The firmware's console reads the PS/2 keyboard only; this tool puts the
characters into its keyboard buffer (kb_buf, a ring of 16) through the
debugger, waiting for room as the BASIC takes them, so each line is entered as
if typed (and checked as such). --new types NEW first; --run, RUN at the end.
The program is UTF-8 text (the Spanish letters become the console's codes, as
in tools/sdcard.py). A blank line is an Enter alone: nothing for the BASIC, an
answer for a program that waits for a key. For a long program, tools/flash.py
basic put is faster.

--keys types only the keys of TEXT, with no Enter at the end, for a program
that takes them one by one (the utilities, docs/utils.md): \\n is Enter, \\t
Tab, \\b Backspace, \\e Esc, \\\\ a backslash, and \\xHH any code of the console
(docs/firmware.md section 2: \\x01 to \\x04 the arrows, \\x05 Home, \\x0B Delete).
Esc is not a character: it sets libsys's kb_break, once the program has read
what was typed before; what is typed after it waits until the program reads it
(5 s at most: the BASIC leaves it there at its prompt). There are no Ctrl keys,
End or Page Up here: those go from the keyboard itself to the program.

The keys go to whatever runs: the BASIC, or an executable started from it
(docs/loader.md), which has its own copy of libsys and so its own buffer, at
other addresses, in its own frames. So the buffer is looked for at every key,
with the CPU halted for a moment (if it ran): the keyboard vector (VEC_KBD)
gives the running libsys's kb_isr, kb_put is at the same distance from it as
in the boot image, and kb_put's code gives kb_buf, kb_head and kb_tail. The
key waits while the keyboard's interrupt is off (IE in KBD_CSR): exec turns it
off when switching, and k_init, on either side, empties the buffer before
turning it on again; and while the vector leads to no such code. As from a
real keyboard, what is typed while the BASIC loads an executable stays in the
BASIC's buffer (k_init empties it when the program ends): wait for the program
before typing for it.
"""
import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
BOARD = "tang9k"                    # --board: whose boot image runs there


VEC_KBD = 0o320                     # the keyboard's vector (every board's SoC)
KBD_CSR = 0o176040                  # and its CSR: IE is bit 6
KBD_IE = 0o100
# kb_put in sw/libsys/keyboard.s: None, a word to skip, else what must be there
#   mov r1,-(sp); mov kb_tail,r1; movb r0,kb_buf(r1); inc r1; bic #177760,r1;
#   cmp r1,kb_head
KB_PUT = (0o010146, 0o016701, None, 0o110061, None, 0o005201, 0o042701, 0o177760,
          0o020167, None)
SCAN = 0o4000                       # bytes looked through after kb_isr, if needed


def symbols():
    """How far kb_put is from kb_isr, and kb_break from kb_buf, in the boot
    image (built as it is now)."""
    import firmware
    sym = firmware.build(BOARD).sym
    return sym["KB_PUT"] - sym["KB_ISR"], sym["KB_BREAK"] - sym["KB_BUF"]


ESC = -1                                # (in a list of keys)


def parse_keys(text):
    """The codes of --keys' text (ESC for \\e); ValueError if it is not right."""
    import sdcard
    codes = {"n": 13, "t": 9, "b": 8, "e": ESC, "\\": 92}
    out, i = [], 0
    while i < len(text):
        if text[i] != "\\":
            out += sdcard.to_console(text[i], blank=True)[:-1]
            i += 1
        elif text[i + 1:i + 2] == "x" and len(text) >= i + 4:
            out.append(int(text[i + 2:i + 4], 16))
            i += 4
        elif text[i + 1:i + 2] in codes and i + 1 < len(text):
            out.append(codes[text[i + 1]])
            i += 2
        else:
            raise ValueError(f"--keys: {text[i:i + 4]!r}?")
    return out


class Typist:
    N = 16                              # KB_N in sw/libsys/keyboard.s
    ESC_WAIT = 5.0                      # s for a program to read an Esc

    def __init__(self, dbg, put_off=None, break_off=None):
        self.d, self.put_off, self.break_off = dbg, put_off, break_off
        self.known = {}                 # kb_isr -> kb_put
        self.esc = None                 # when the last Esc was typed, if the last key

    def _is_put(self, a):
        """kb_buf, kb_head, kb_tail if kb_put's code is at a (else None)."""
        w = []
        for want in KB_PUT:
            v = self.d.rmem(a + 2 * len(w))
            if want is not None and v != want:
                return None
            w.append(v)
        return w[4], (a + 20 + w[9]) & 0xFFFF, (a + 6 + w[2]) & 0xFFFF

    def where(self):
        """kb_buf, kb_head and kb_tail of the libsys that runs now, or None;
        with the CPU halted."""
        isr = self.d.rmem(VEC_KBD)
        if isr in self.known:
            r = self._is_put(self.known[isr])
            if r:
                return r
        if self.put_off is not None and (r := self._is_put((isr + self.put_off) & 0xFFFF)):
            self.known[isr] = (isr + self.put_off) & 0xFFFF
            return r
        if not 0o1000 <= isr < 0o160000:
            return None
        for a in range(isr, min(isr + SCAN, 0o160000 - 20), 2):
            if self.d.rmem(a) == KB_PUT[0] and (r := self._is_put(a)):
                self.known[isr] = a
                return r
        return None

    def _try(self, code):
        """Put code in the buffer if there is room: True if done. The CPU is
        halted meanwhile, and left as it was."""
        halted = self.d.status().halted
        if not halted:
            self.d.halt()
        try:
            if not self.d.rmem(KBD_CSR) & KBD_IE:
                return False            # (switching, or before k_init)
            w = self.where()
            if not w:
                return False
            buf, head_a, tail_a = w
            head, tail = self.d.rmem(head_a), self.d.rmem(tail_a)
            if code == ESC:             # (read what came before? and the last Esc?)
                a = (buf + self.break_off) & 0xFFFF
                if head != tail or self.d.rmem(a):
                    return False
                self.d.wmem(a, 1)
                self.esc = time.time()
                return True
            if self.esc is not None:    # (or this key would go before the Esc)
                if time.time() - self.esc < self.ESC_WAIT and self.d.rmem((buf + self.break_off) & 0xFFFF):
                    return False
                self.esc = None
            if (tail + 1) % self.N == head:
                return False
            a = buf + tail
            v = self.d.rmem(a & ~1)
            v = (v & 0x00FF) | (code << 8) if a & 1 else (v & 0xFF00) | code
            self.d.wmem(a & ~1, v)
            self.d.wmem(tail_a, (tail + 1) % self.N)
            return True
        finally:
            if not halted:
                self.d.run()

    def key(self, code, timeout=30.0):
        t0 = time.time()
        while not self._try(code):      # room in the ring?
            if time.time() - t0 > timeout:
                raise RuntimeError("nothing takes the keys (is the BASIC running?)")
            time.sleep(0.005)

    def line(self, data):
        for c in data:
            self.key(c)
        self.key(13)                    # Enter


def main():
    ap = argparse.ArgumentParser(description="type a BASIC program into the board")
    ap.add_argument("file", nargs="?")
    ap.add_argument("--keys", metavar="TEXT", help="these keys instead of a file: \\n Enter, \\e Esc...")
    ap.add_argument("-p", "--port", help="serial port (otherwise the board is looked for)")
    ap.add_argument("--new", action="store_true", help="type NEW first")
    ap.add_argument("--run", action="store_true", help="type RUN at the end")
    ap.add_argument("--board", default="tang9k", choices=("tang9k", "tang20k", "primer20k"),
                    help="the board (its boot image gives the keyboard buffer)")
    o = ap.parse_args()
    if (o.file is None) == (o.keys is None) or (o.keys is not None and (o.new or o.run)):
        ap.error("a file, or --keys alone")
    global BOARD
    BOARD = o.board
    import load
    import sdcard
    from updp11dbg import Debugger, DebugError
    try:
        if o.keys is not None:
            keys = parse_keys(o.keys)
        else:
            lines = sdcard.to_console(open(o.file, encoding="utf-8").read(), blank=True).split(b"\n")[:-1]
        port = o.port or load.find_port()
        with Debugger(port) as d:
            t = Typist(d, *symbols())
            if o.keys is not None:
                for c in keys:
                    t.key(c)
                print(f"{len(keys)} keys")
                return 0
            if o.new:
                t.line(b"NEW")
            for n, line in enumerate(lines, 1):
                t.line(line)
                print(f"\r{n}/{len(lines)} lines", end="", flush=True)
            if o.run:
                t.line(b"RUN")
        print()
    except (sdcard.CardError, DebugError, load.LoadError, RuntimeError, ValueError, OSError) as e:
        print(f"\ntypein: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
