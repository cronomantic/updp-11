"""The flash of a board, through the debugger (docs/soc.md section 8.9).

The flash is on CS1 of the SPI. The firmware booted by the ROM
(sw/monitor/boot.s) goes at FL_FW, with the header from tools/firmware.py: on
the Tang Nano 9K (--board tang9k, the default: 32 Mbit, all ours) at 0; on the
Tang Nano 20K (--board tang20k: 64 Mbit, the configuration flash) at 0x200000,
after the bitstream, and on the Tang Primer 20K (--board primer20k: 32 Mbit, the
configuration flash) too. The addresses come from the SoC description ([flash]). To use it, the tool halts the CPU, loads
sw/flash/writer.s and the buffer into RAM with the debugger and lets it run.

  python tools/flash.py [-p COMn] id                 manufacturer, type and capacity
  python tools/flash.py program                      the boot image (the BASIC with libsys,
                                                     tools/firmware.py) at FL_FW
  python tools/flash.py program prog.s               or another program (asm11) instead
  python tools/flash.py erase                        remove the firmware: the ROM
                                                     enters the monitor
  python tools/flash.py read ADDR [N]                N bytes (256) from ADDR
  python tools/flash.py write ADDR file.bin          raw data at ADDR (4 KB aligned,
                                                     from FL_FW up)
  python tools/flash.py cmd B1 B2 ...                raw bytes with CS active
                                                     (hexadecimal); shows what came back
  python tools/flash.py basic dir                    the BASIC programs on the flash
  python tools/flash.py basic get NAME [FILE]        a program to a text file (- = screen)
  python tools/flash.py basic put FILE [NAME]        a text file as a program, or an
                                                     executable (.px) as it is
  python tools/flash.py basic del NAME               delete a program

The basic commands use the slots of the firmware (docs/basic.md §7), as
tools/sdcard.py does on a card.

Every command loads the writer into the RAM, over what was running (the
BASIC's tables among it): when done, the board boots again as from a cold
boot, jumping to 174000 (the ROM boots the firmware and that runs BOOT if
there is one; with no firmware, after erase, it enters the monitor), unless
--noboot, which leaves the CPU halted (BTN1 resets it). On an error the CPU
stays halted. --boot, which program once needed, is still accepted.

Where the flash is also the configuration flash, the bitstream is at 0x000000:
the tool does not write below the firmware's address.
Flash addresses are in hexadecimal (0x optional).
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

INC = os.path.join(ROOT, "sw", "socs", "tang9k")     # (main: the board's)
BOARD = "tang9k"
WRITER = os.path.join(ROOT, "sw", "flash", "writer.s")
BUF = 0o10000                   # buffer in RAM: 010000-157777 (the screen is at 160000)
BUF_MAX = 0o150000              # 53.248 bytes
SECTOR = 4096
PSW_HIGH = 0o340                # priority 7: no interrupts while it runs


class FlashError(Exception):
    pass


def assemble_file(path, listing=False):
    """With listing, also path.lst (beside the source)."""
    asm = Assembler([INC])
    try:
        words, sym = asm.run(open(path, encoding="utf-8").read(), path)
    except AsmError as e:
        raise FlashError(f"{path}: {e}")
    if listing:
        asm.write_listing(os.path.splitext(path)[0] + ".lst")
    return words, sym, asm.entry


class Flash:
    """Flash operations with an open debugger session."""

    fw = firmware.FL_FW                 # the firmware's address (main: the board's)

    def __init__(self, dbg):
        self.d = dbg
        self.words, self.sym, self.entry = assemble_file(WRITER)
        if max(self.words) >= BUF:
            raise FlashError("the writer does not fit below the buffer")
        if not self.d.status().halted:
            self.d.halt()
        self.d.load(self.words)

    def _op(self, op, adr=0, n=0, timeout=10.0):
        p = {"P_OP": op, "P_AHI": adr >> 16, "P_ALO": adr & 0xFFFF, "P_LEN": n, "P_BUF": BUF}
        self.d.wmem_block([(self.sym[k], v) for k, v in p.items()])
        self.d.wreg(6, self.sym["STACK"])
        self.d.wreg(8, PSW_HIGH)
        self.d.wreg(7, self.entry)
        self.d.run()
        t = time.time()
        while not self.d.status().halted:
            if time.time() - t > timeout:
                self.d.halt()
                raise FlashError("the writer does not finish (is the flash not answering?)")
            time.sleep(0.02)
        r0, r1, r2 = self.d.rreg(0), self.d.rreg(1), self.d.rreg(2)
        if r0 == 1:
            raise FlashError("unknown operation")
        if r0 == 3:
            raise FlashError(f"verification fails at 0x{adr + r1 - BUF:06X}")
        if r0 != 0:
            raise FlashError(f"the writer ends with R0 = {r0:o}")
        return r1, r2

    def ident(self):
        return self._op(1)

    def read(self, adr, n):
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

    def write(self, adr, data):
        """Erase what is needed from adr (4 KB aligned), program and verify."""
        if adr % SECTOR:
            raise FlashError(f"0x{adr:06X} is not 4 KB aligned")
        if adr < self.fw:
            raise FlashError(f"0x{adr:06X}: the bitstream is below 0x{self.fw:06X}")
        data = bytes(data) + (b"\xff" if len(data) % 2 else b"")
        step = BUF_MAX - BUF_MAX % SECTOR
        for off in range(0, len(data), step):
            part = data[off:off + step]
            self.d.wmem_block([(BUF + i, part[i] | (part[i + 1] << 8))
                               for i in range(0, len(part), 2)])
            sectors = (len(part) + SECTOR - 1) // SECTOR
            self._op(2, adr + off, len(part), timeout=5.0 + 0.5 * sectors)

    def command(self, data):
        data = bytes(data) + (b"\x00" if len(data) % 2 else b"")
        self.d.wmem_block([(BUF + i, data[i] | (data[i + 1] << 8)) for i in range(0, len(data), 2)])
        self._op(4, 0, len(data))
        out = bytearray()
        for i in range(0, len(data), 2):
            w = self.d.rmem(BUF + i)
            out += bytes((w & 0xFF, w >> 8))
        return bytes(out)

    def erase_fw(self):
        """Set the firmware header to FF (erases its first sector)."""
        self.write(self.fw, b"\xff" * 16)

    def boot(self):
        self.d.wreg(8, PSW_HIGH)
        self.d.wreg(7, 0o174000)
        self.d.run()


class SlotTarget:
    """The flash through the debugger, for the slots of tools/sdcard.py"""

    def __init__(self, flash):
        self.f = flash
        self.device = False

    def read(self, off, n):
        return self.f.read(off, n)

    def write_slot(self, off, data):
        self.f.write(off, data)            # erases the sectors it needs


def basic(f, args):
    """flash.py basic dir | get NAME [FILE] | put FILE [NAME] | del NAME"""
    import sdcard
    if not args:
        raise FlashError("basic dir | get NAME [FILE] | put FILE [NAME] | del NAME")
    s = sdcard.Store(SlotTarget(f), sdcard.flash_layout(BOARD), quick=True)
    c = args[0]
    try:
        if c == "dir":
            used, _ = s.scan()
            for u in used:
                print(sdcard.dir_line(u))
            print(f"{s.slots - len(used)} SLOTS FREE")
        elif c == "get" and len(args) >= 2:
            name = sdcard.check_name(args[1])
            u = s.find(name)
            if not u:
                raise FlashError(f'"{name}": FILE NOT FOUND')
            raw = s.read_text(u[0], u[2], u[3])
            if u[4]:                            # data, an executable: as it is
                dest = args[2] if len(args) > 2 else name.lower() + (
                    ".px" if u[4] == 2 else ".bin")
                with open(dest, "wb") as fo:
                    fo.write(raw)
                print(f'"{name}" -> {dest} ({u[2]} bytes, '
                      f'{"executable" if u[4] == 2 else "data"})')
                return
            text = sdcard.to_pc(raw)
            dest = args[2] if len(args) > 2 else name.lower() + ".bas"
            if dest == "-":
                sys.stdout.reconfigure(encoding="utf-8")
                sys.stdout.write(text)
            else:
                with open(dest, "w", encoding="utf-8", newline="\n") as fo:
                    fo.write(text)
                print(f'"{name}" -> {dest} ({u[2]} bytes)')
        elif c == "put" and len(args) >= 2:
            name = sdcard.check_name(args[2] if len(args) > 2 else
                                     os.path.splitext(os.path.basename(args[1]))[0])
            raw = open(args[1], "rb").read()
            if raw[:4] == sdcard.MAGIC_X:       # an executable (.px): as it is
                k = s.save(name, raw, sdcard.MAGIC_X)
                print(f'{args[1]} -> "{name}" ({len(raw)} bytes, executable, slot {k}); verified')
                return
            data = sdcard.to_console(raw.decode("utf-8"))
            k = s.save(name, data)
            print(f'{args[1]} -> "{name}" ({len(data)} bytes, slot {k}); verified')
        elif c == "del" and len(args) >= 2:
            name = sdcard.check_name(args[1])
            u = s.find(name)
            if not u:
                raise FlashError(f'"{name}": FILE NOT FOUND')
            s.kill(u[0])
            print(f'"{name}" deleted')
        else:
            raise FlashError("basic dir | get NAME [FILE] | put FILE [NAME] | del NAME")
    except sdcard.CardError as e:
        raise FlashError(str(e))


def hexnum(s):
    s = s.strip().lower()
    return int(s[2:] if s.startswith("0x") else s, 16)


def dump(adr, data):
    for i in range(0, len(data), 16):
        row = data[i:i + 16]
        txt = "".join(chr(b) if 32 <= b < 127 else "." for b in row)
        print(f"{adr + i:06X}  {' '.join(f'{b:02X}' for b in row):<47}  {txt}")


def main():
    global INC, BOARD
    ap = argparse.ArgumentParser(description="The flash of a board")
    ap.add_argument("-p", "--port", help="serial port (otherwise the board is looked for)")
    ap.add_argument("--board", default="tang9k", choices=firmware.BOARDS,
                    help="the board: its SoC description gives the flash addresses")
    ap.add_argument("command", choices=["id", "program", "erase", "read", "write", "cmd", "basic"])
    ap.add_argument("args", nargs="*")
    ap.add_argument("--boot", action="store_true",
                    help="boot when done (the default: kept for older command lines)")
    ap.add_argument("--noboot", action="store_true",
                    help="leave the CPU halted when done (the writer is in the RAM)")
    o = ap.parse_intermixed_args()      # (Python < 3.13: options between positionals)
    BOARD = o.board
    INC = os.path.join(ROOT, "sw", "socs", o.board)
    Flash.fw = firmware.layout(o.board).fw
    import load
    try:
        port = o.port or load.find_port()
        with Debugger(port) as d:
            f = Flash(d)
            if o.command == "id":
                m, tc = f.ident()
                cap = tc & 0xFF
                txt = f" ({(1 << cap) * 8 // 1024 // 1024} Mbit)" if 16 <= cap <= 28 else ""
                print(f"JEDEC ID: {m:02X} {tc >> 8:02X} {cap:02X}{txt}")
            elif o.command == "program":
                if len(o.args) > 1:
                    ap.error("program [FILE.s]")
                if o.args:
                    words, _, entry = assemble_file(o.args[0], listing=True)
                    if entry is None:
                        raise FlashError(f"{o.args[0]}: no entry address (.end start)")
                else:                           # the boot image: the BASIC with libsys
                    try:
                        b = firmware.build(o.board)
                    except firmware.BuildError as e:
                        raise FlashError(str(e))
                    words, entry = b.words, b.entry
                img = firmware.image(words, entry)
                f.write(f.fw, img)
                print(f"firmware: {len(img) - 10} bytes from {min(words):06o} to {max(words) + 2:06o},"
                      f" entry {entry:06o}, at 0x{f.fw:06X}; verified")
            elif o.command == "erase":
                f.erase_fw()
                print("firmware erased: the ROM will enter the monitor")
            elif o.command == "read":
                adr = hexnum(o.args[0])
                n = int(o.args[1], 0) if len(o.args) > 1 else 256
                dump(adr, f.read(adr, n))
            elif o.command == "cmd":
                data = bytes(hexnum(x) for x in o.args)
                print(" ".join(f"{b:02X}" for b in f.command(data)[:len(data)]))
            elif o.command == "basic":
                basic(f, o.args)
            elif o.command == "write":
                if len(o.args) != 2:
                    ap.error("write ADDR FILE")
                data = open(o.args[1], "rb").read()
                f.write(hexnum(o.args[0]), data)
                print(f"{len(data)} bytes at 0x{hexnum(o.args[0]):06X}; verified")
            # (the writer is in the RAM, over the BASIC's tables: boot again)
            if not o.noboot:
                f.boot()
                print("booting")
    except (FlashError, DebugError, load.LoadError) as e:
        print(f"error: {e}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
