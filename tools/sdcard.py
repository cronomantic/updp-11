"""BASIC programs and data files on a microSD card (or a flash image) of a board.

  python tools/sdcard.py devices                    removable disks (to find the card)
  python tools/sdcard.py TARGET dir                 the programs and the free slots
  python tools/sdcard.py TARGET get NAME [FILE]     a program to a text file (- = screen),
                                                    or a data file as it is
  python tools/sdcard.py TARGET put FILE [NAME]     a text file as a program, or an
                                                    executable (.px) as it is
  python tools/sdcard.py TARGET put --data FILE [NAME] [--load A] [--exec A]
                                                    any file as data (the BBC addresses)
  python tools/sdcard.py TARGET del NAME            delete a program
  python tools/sdcard.py TARGET format [--yes]      every slot free (the card becomes ours)
  python tools/sdcard.py serial:PORT quit           the board leaves SERVE
  python tools/sdcard.py create IMAGE [MB]          a new card image (32 MB)

TARGET is a card image (as the emulator's emu/build/tang9k/sd.img), the card
itself (Windows: \\\\.\\PhysicalDriveN from an administrator console; Linux:
/dev/sdX), the card in the board while its BASIC runs SERVE (serial:PORT, as
serial:COM5 or serial:/dev/ttyUSB1: the console's UART, block by block; needs
pyserial; serial:socket://localhost:N for the emulator started with --tcp N;
the line goes up to 921600 bits/s where the board takes it, SERVE version 2,
and --baud B limits it), or with --flash an image of the configuration flash (the
emulator's emu/build/tang9k/flash.img).

The format is the firmware's (sw/libsys/stcore.s, docs/basic.md §7): 64 KB
slots, each with a 512-byte header ("uPB1" for a program, "uPD1" for data,
"uPX1" for an executable; the name, the length (32 bits), the sum and, for
data, two words: the BBC load and execution addresses) and the file, on into
the next slots if it is longer than 65024 bytes (they have no header): a program's text as
LIST prints it, one line per LF, the bytes of a data file (the files of
converted programs) or of an executable (the .px of ld11, docs/loader.md). The
card is used whole: 128 slots from block 0. The flash: as the SoC description
has it (--board: on the Tang Nano 9K,
60 slots from 0x040000, the default; on the Tang Nano 20K, 80 from 0x300000). The Spanish letters of the console (codes 10-1F) are UTF-8 in the
files on the PC.

Safety: a device is only opened if the system says it is removable (and it
is not the boot or the system disk); nothing is written to a target that does
not look like ours (some header "uPB1"/"uPD1"/"uPX1", or every one empty) unless --force;
format on a device asks for --yes.
"""
import argparse
import binascii
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

SLOT = 64 * 1024
HDR = 512
HDR_LEN = 30                        # the bytes of a header that are used
TXT_MAX = SLOT - HDR                # (what one slot holds)
MAGIC = b"uPB1"                     # a BASIC program
MAGIC_D = b"uPD1"                   # data
MAGIC_X = b"uPX1"                   # an executable (the .px as it is)
KINDS = (MAGIC, MAGIC_D, MAGIC_X)   # (the kind: its index)
CARD = (0, 128, 0x00)               # first slot, slots, byte of an empty header
FLASH = (0x040000, 60, 0xFF)        # the Tang Nano 9K's (flash_layout gives a board's)


def flash_layout(board="tang9k"):
    """(first slot, slots, byte of an empty header) of a board's flash."""
    import firmware
    fl = firmware.layout(board)
    return (fl.slots, fl.nslots, 0xFF)


class CardError(Exception):
    pass


# ---------------------------------------------------------------- characters
def charset():
    """Console code <-> character (the Spanish letters at 10-1F)."""
    import keyboard
    to_pc = {code: ch for ch, code in keyboard.ES.items()}
    return to_pc, {ch: code for code, ch in to_pc.items()}


def to_console(text, blank=False):
    """A text in the console's codes, each line ended by a 10; its blank lines
    are left out (a program has none) but with blank (tools/typein.py: an Enter)."""
    _, to_code = charset()
    out = bytearray()
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    if not lines[-1]:
        lines.pop()                         # (after the last line's end)
    for n, line in enumerate(lines, 1):
        if not blank and not line.strip():
            continue
        for ch in line:
            if ch in to_code:
                out.append(to_code[ch])
            elif " " <= ch <= "~":
                out.append(ord(ch))
            elif ch == "\t":
                out.append(32)
            else:
                raise CardError(f"line {n}: the console has no {ch!r}")
        out.append(10)
    return bytes(out)


def to_pc(data):
    to_ch, _ = charset()
    return "".join(to_ch.get(b, chr(b)) for b in data)


def span(length):
    """The slots of a file of length bytes."""
    return (length + HDR - 1) // SLOT + 1


def check_name(name):
    n = name.upper()
    if not 1 <= len(n) <= 16 or any(not 0x21 <= ord(c) <= 0x7E for c in n):
        raise CardError(f"{name!r}: a name has 1 to 16 characters, no spaces")
    return n


# ------------------------------------------------------------------ targets
class Target:
    """Reads and writes bytes of an image or a device (in 512-byte blocks:
    devices only take whole aligned blocks)."""

    def __init__(self, path, writable):
        self.path = path
        self.device = is_device(path)
        if self.device:
            check_device(path)
        mode = os.O_RDWR if writable else os.O_RDONLY
        try:
            self.fd = os.open(path, mode | getattr(os, "O_BINARY", 0))
        except PermissionError:
            raise CardError(f"{path}: no permission (a device needs an administrator console)")
        except FileNotFoundError:
            raise CardError(f"{path}: does not exist (create IMAGE makes a new image)")

    def close(self):
        os.close(self.fd)

    def read(self, off, n):
        a, b = off // 512 * 512, (off + n + 511) // 512 * 512
        os.lseek(self.fd, a, os.SEEK_SET)
        data = bytearray()
        while len(data) < b - a:
            chunk = os.read(self.fd, b - a - len(data))
            if not chunk:
                data += bytes(b - a - len(data))         # beyond the end of an image
                break
            data += chunk
        return bytes(data[off - a:off - a + n])

    def write(self, off, data):
        a, b = off // 512 * 512, (off + len(data) + 511) // 512 * 512
        buf = bytearray(self.read(a, b - a))
        buf[off - a:off - a + len(data)] = data
        os.lseek(self.fd, a, os.SEEK_SET)
        try:
            os.write(self.fd, bytes(buf))
        except OSError as e:
            if self.device:
                raise CardError(f"{self.path}: the system does not let us write ({e.strerror}). "
                                "If the card has a volume (FAT...), remove it first: on Windows, "
                                "diskpart: select disk N, clean")
            raise


# ------------------------------------------------ the card in the board: SERVE
SERVE_BAUD = 115200
SERVE_SPEEDS = (115200, 460800, 921600)     # SERVE's SPEED codes 0-2 (version 2)
SERVE_TRY = 2.2                     # seconds: a board at a faster speed with no good packet
                                    # goes back to 115200 by itself after 2
SERVE_ERR = {1: "the board got a damaged packet", 2: "the card in the board does not answer",
             3: "the board does not know the command"}


def serve_crc(data):
    """CRC-16/XMODEM (polynomial 1021, initial 0), as the firmware's crc16."""
    return binascii.crc_hqx(bytes(data), 0)


def serve_packet(cmd, blk=0, data=b""):
    """A packet for SERVE: the command letter, the block (16 bits), the data, the CRC
    (docs/basic.md §7.5)."""
    p = cmd.encode() + blk.to_bytes(2, "little") + bytes(data)
    return p + serve_crc(p).to_bytes(2, "little")


class SerialTarget:
    """The card in the board, while its BASIC runs SERVE: blocks of 512 bytes read and
    written over the console's UART (serial:PORT; any pyserial URL). The blocks read
    are kept: the board's card does not change behind our back while it serves."""
    device = True                       # a real card: format asks for --yes

    def __init__(self, port, ser=None, speed=None):
        self.path = "serial:" + port
        if ser is None:
            try:
                import serial
            except ImportError:
                raise CardError("serial: needs pyserial (pip install pyserial)")
            try:
                ser = serial.serial_for_url(port, SERVE_BAUD, timeout=1.0)
            except (serial.SerialException, ValueError) as e:
                raise CardError(f"{port}: {e}")
        self.ser = ser                  # (or a stand-in with the same methods: the tests)
        self.cache = {}
        self.code = 0                   # the line's speed (SERVE_SPEEDS)
        info = self.cmd("I", n=3)
        if info[:2] != b"uP":
            raise CardError(f"{self.path}: this is not SERVE answering")
        top = max(k for k, b in enumerate(SERVE_SPEEDS) if b <= (speed or SERVE_SPEEDS[-1]))
        if info[2] >= 2 and top > 0:
            self.speed_up(top)

    def _baud(self, code):
        if hasattr(self.ser, "baudrate"):
            self.ser.baudrate = SERVE_SPEEDS[code]
        self.code = code

    def speed_up(self, top):
        """The fastest speed up to SPEED code top both ends take (version 2): SPEED, then
        INFO at the new speed; if that fails, back to 115200 (the board goes back by
        itself) and the next one down."""
        for code in range(top, 0, -1):
            try:
                self.cmd("B", code)
            except CardError:
                continue                # (a speed the board does not have)
            self._baud(code)
            try:
                if self.cmd("I", n=3, tries=2)[:2] == b"uP":
                    return
            except CardError:
                pass
            self._baud(0)
            time.sleep(SERVE_TRY)
            self.cmd("I", n=3)

    def close(self):
        if self.code:                   # back to 115200 for the next one
            try:
                self.cmd("B", 0)
            except CardError:
                pass
            self._baud(0)
        self.ser.close()

    def cmd(self, c, blk=0, data=b"", n=0, tries=4):
        """Send a command, get its answer (n bytes); a damaged one is tried again."""
        pkt = serve_packet(c, blk, data)
        for _ in range(tries):
            self.ser.reset_input_buffer()
            self.ser.write(pkt)
            st = self.ser.read(1)
            if not st:
                raise CardError(f"{self.path}: no answer (is the board's BASIC running SERVE?)")
            body = self.ser.read(n) if st[0] == 0 else b""
            crc = self.ser.read(2)
            if len(body) == (n if st[0] == 0 else 0) and len(crc) == 2 \
                    and int.from_bytes(crc, "little") == serve_crc(st + body):
                if st[0] == 0:
                    if c == "Q" or (c == "B" and blk == 0):
                        self._baud(0)   # (the board is back at 115200)
                    return body
                if st[0] != 1:
                    raise CardError(f"{self.path}: {SERVE_ERR.get(st[0], f'status {st[0]}')}")
            time.sleep(0.3)             # the board drops what it had of a packet
        raise CardError(f"{self.path}: the line keeps failing")

    def block(self, b):
        if b > 0xFFFF:
            raise CardError("SERVE reaches the first 32 MB of the card")
        if b not in self.cache:
            self.cache[b] = self.cmd("R", b, n=512)
        return self.cache[b]

    def read(self, off, n):
        a, e = off // 512, (off + n + 511) // 512
        data = b"".join(self.block(b) for b in range(a, e))
        return data[off - a * 512:off - a * 512 + n]

    def write(self, off, data):
        pos = 0
        while pos < len(data):
            b, k = divmod(off + pos, 512)
            m = min(512 - k, len(data) - pos)
            buf = bytearray(self.block(b) if m < 512 else bytes(512))
            buf[k:k + m] = data[pos:pos + m]
            if b > 0xFFFF:
                raise CardError("SERVE reaches the first 32 MB of the card")
            self.cmd("W", b, buf)
            self.cache[b] = bytes(buf)
            pos += m


def is_device(path):
    return path.startswith("\\\\.\\") or path.startswith("/dev/")


def windows_disks():
    out = subprocess.run(["powershell", "-NoProfile", "-Command",
                          "Get-Disk | Select-Object Number,FriendlyName,BusType,Size,IsBoot,IsSystem,"
                          "PartitionStyle | ConvertTo-Json"], capture_output=True, text=True).stdout
    disks = json.loads(out or "[]")
    return disks if isinstance(disks, list) else [disks]


def removable(d):
    return not d.get("IsBoot") and not d.get("IsSystem") and \
        str(d.get("BusType")) in ("USB", "SD", "MMC", "7", "12", "13")


def check_device(path):
    if os.name == "nt":
        n = path.upper().replace("\\\\.\\PHYSICALDRIVE", "")
        if not n.isdigit():
            raise CardError(f"{path}: use \\\\.\\PhysicalDriveN (see: sdcard.py devices)")
        d = next((x for x in windows_disks() if x.get("Number") == int(n)), None)
        if d is None or not removable(d):
            raise CardError(f"{path}: not a removable disk; refused (see: sdcard.py devices)")
    else:
        name = os.path.basename(path).rstrip("0123456789") if path[-1].isdigit() and "sd" in path \
            else os.path.basename(path)
        try:
            rem = open(f"/sys/block/{name}/removable").read().strip()
        except OSError:
            rem = "0"
        if rem != "1":
            raise CardError(f"{path}: not a removable disk; refused")


# ------------------------------------------------------------------- slots
class Store:
    """The slots of a target. The target reads and writes bytes; if it has
    write_slot(offset, data) (the flash through the debugger: whole erased
    sectors), a program is written with it in one go. quick: read only the 24
    bytes of each header (a slow target), without checking the free ones."""

    def __init__(self, target, layout, quick=False):
        self.t = target
        self.base, self.slots, self.empty = layout
        self.quick = quick

    def at(self, k):
        return self.base + k * SLOT

    def header(self, k):
        return self.t.read(self.at(k), HDR_LEN)

    def scan(self):
        """[(slot, name, length, sum, kind, aux1, aux2)] of the files (kind: 0 a
        program, 1 data, 2 an executable: KINDS; a file longer than a slot takes the
        next ones too: span); ours: does it look like our format?
        (a program in some slot, or every header empty: the firmware takes any slot without
        "uPB1" as free, so on a card it used unformatted the rest keeps what it had)"""
        used, foreign = [], False
        k = 0
        while k < self.slots:
            h = self.t.read(self.at(k), HDR_LEN if self.quick else HDR)
            if h[:4] in KINDS:
                name = h[4:20].rstrip(b"\0").decode("latin-1")
                w = [int.from_bytes(h[i:i + 2], "little") for i in (20, 22, 24, 26, 28)]
                length = w[0] | (0 if w[4] == 0xFFFF else w[4]) << 16   # (an old file on the flash)
                used.append((k, name, length, w[1], KINDS.index(h[:4]), w[2], w[3]))
                k += span(length)
                continue
            if any(b != self.empty for b in h):
                foreign = True
            k += 1
        return used, bool(used) or not foreign

    def free(self, used):
        """The free slots, with the files of scan()."""
        return self.slots - sum(min(span(u[2]), self.slots - u[0]) for u in used)

    def find(self, name):
        return next((u for u in self.scan()[0] if u[1] == name), None)

    def read_text(self, slot, length, total):
        data = self.t.read(self.at(slot) + HDR, length)
        if sum(data) & 0xFFFF != total:
            raise CardError("the sum does not match (BAD FILE)")
        return data

    def save(self, name, data, kind=MAGIC, aux=(0, 0)):
        """The file into free slots that hold it, one after the other: the same
        name's place if it fits there, else the first place where it does."""
        n = span(len(data))
        if n > self.slots:
            raise CardError(f"{len(data)} bytes: the device holds {self.slots * SLOT - HDR}")
        used, _ = self.scan()
        old = next((u for u in used if u[1] == name), None)
        taken = set()
        for u in used:
            if u is not old:
                taken.update(range(u[0], u[0] + span(u[2])))

        def fits(i):
            return i + n <= self.slots and not taken.intersection(range(i, i + n))
        k = old[0] if old and fits(old[0]) else next((i for i in range(self.slots) if fits(i)), None)
        if k is None:
            raise CardError(f"no {n} free slots one after the other (DISK FULL)")
        if old:
            self.kill_file(old)
        h = bytearray([self.empty]) * HDR if self.empty == 0xFF else bytearray(HDR)
        h[0:4] = kind
        h[4:20] = name.encode("latin-1").ljust(16, b"\0")
        h[20:22] = (len(data) & 0xFFFF).to_bytes(2, "little")
        h[22:24] = (sum(data) & 0xFFFF).to_bytes(2, "little")
        if kind == MAGIC_D:
            h[24:26] = (aux[0] & 0xFFFF).to_bytes(2, "little")
            h[26:28] = (aux[1] & 0xFFFF).to_bytes(2, "little")
        h[28:30] = (len(data) >> 16).to_bytes(2, "little")
        if hasattr(self.t, "write_slot"):
            self.t.write_slot(self.at(k), bytes(h) + data)
            return k
        if self.empty == 0xFF:              # flash: the slots are erased first
            self.t.write(self.at(k), b"\xff" * (SLOT * n))
        self.t.write(self.at(k) + HDR, data)
        self.t.write(self.at(k), bytes(h))
        return k

    def kill(self, k):
        """Slot k free (its header cleared)."""
        if hasattr(self.t, "write_slot"):
            self.t.write_slot(self.at(k), bytes([self.empty]) * 16)
        else:
            self.t.write(self.at(k), bytes([self.empty]) * HDR)

    def kill_file(self, u):
        """The file u of scan() deleted: every slot it takes free."""
        for k in range(u[0], min(u[0] + span(u[2]), self.slots)):
            self.kill(k)


# ---------------------------------------------------------------- commands
def dir_line(u):
    """A line of dir, as the BASIC's DIR (an entry of scan())."""
    k, name, length, _, kind, a1, a2 = u
    tail = f" DATA  {a1:04X} {a2:04X}" if kind == 1 else " PROG" if kind == 2 else ""
    return (f'"{name}"'.ljust(20) + f"{length:7}  slot {k:<4}" + tail).rstrip()


def cmd_devices():
    if os.name == "nt":
        disks = windows_disks()
        print(f"{'device':22} {'size':>9}  {'bus':6} name")
        for d in disks:
            if removable(d):
                print(f"\\\\.\\PhysicalDrive{d['Number']:<5} {d['Size'] / 1e9:8.1f}G  "
                      f"{str(d.get('BusType')):6} {d.get('FriendlyName')}")
        if not any(removable(d) for d in disks):
            print("no removable disks")
    else:
        os.system("lsblk -d -o NAME,SIZE,RM,TRAN,MODEL | awk 'NR==1 || $3==1'")


def main(argv=None):
    ap = argparse.ArgumentParser(description="BASIC programs and data files on a card or flash "
                                 "image of a board")
    ap.add_argument("target", help="image, device, 'devices' or 'create'")
    ap.add_argument("command", nargs="?", default="dir")
    ap.add_argument("args", nargs="*")
    ap.add_argument("--flash", action="store_true", help="the target is a flash image")
    ap.add_argument("--board", default="tang9k", choices=("tang9k", "tang20k", "primer20k"),
                    help="--flash: the board whose flash it is (its slots)")
    ap.add_argument("--force", action="store_true", help="write even if it does not look like ours")
    ap.add_argument("--baud", type=int, choices=SERVE_SPEEDS, default=None,
                    help="serial: the fastest line speed to try (SERVE version 2; 921600)")
    ap.add_argument("--yes", action="store_true", help="format a device")
    ap.add_argument("--data", action="store_true", help="put: the file as data, byte for byte")
    ap.add_argument("--load", type=lambda v: int(v.replace("$", "0x").replace("&", "0x"), 0),
                    default=0, help="put --data: the BBC load address (aux1)")
    ap.add_argument("--exec", type=lambda v: int(v.replace("$", "0x").replace("&", "0x"), 0),
                    default=0, help="put --data: the BBC execution address (aux2)")
    o = ap.parse_intermixed_args(argv)    # (Python < 3.13: options between positionals)
    try:
        if o.target == "devices":
            cmd_devices()
            return 0
        if o.target == "create":
            path = o.command
            mb = int(o.args[0]) if o.args else 32
            if os.path.exists(path):
                raise CardError(f"{path}: already exists")
            with open(path, "wb") as f:
                f.truncate(mb * 1024 * 1024)
            print(f"{path}: {mb} MB, every slot free")
            return 0
        write = o.command in ("put", "del", "format")
        layout = flash_layout(o.board) if o.flash else CARD
        serial = o.target.startswith("serial:")
        if serial and o.flash:
            raise CardError("serial: is the card in the board, not the flash")
        t = SerialTarget(o.target[7:], speed=o.baud) if serial else Target(o.target, write)
        try:
            if o.command == "quit":
                if not serial:
                    raise CardError("quit: only for serial:PORT")
                t.cmd("Q")
                print("the board has left SERVE")
                return 0
            s = Store(t, layout, quick=serial)
            used, ours = s.scan()
            if write and not ours and not o.force and o.command != "format":
                raise CardError("this does not look like a card of ours (no program, and some "
                                "slot header is not empty): format it, or --force")
            if o.command == "dir":
                for u in used:
                    print(dir_line(u))
                print(f"{s.free(used)} SLOTS FREE" + ("" if ours else
                      "   (the rest of the headers are not ours)"))
            elif o.command == "get":
                if not o.args:
                    raise CardError("get NAME [FILE]")
                name = check_name(o.args[0])
                u = s.find(name)
                if not u:
                    raise CardError(f'"{name}": FILE NOT FOUND')
                raw = s.read_text(u[0], u[2], u[3])
                if u[4]:                        # data, an executable: as it is
                    dest = o.args[1] if len(o.args) > 1 else name.lower() + (
                        ".px" if u[4] == 2 else ".bin")
                    if dest == "-":
                        sys.stdout.buffer.write(raw)
                    else:
                        with open(dest, "wb") as f:
                            f.write(raw)
                        print(f'"{name}" -> {dest} ({u[2]} bytes, '
                              f'{"executable" if u[4] == 2 else "data"})')
                    return 0
                text = to_pc(raw)
                dest = o.args[1] if len(o.args) > 1 else name.lower() + ".bas"
                if dest == "-":
                    sys.stdout.reconfigure(encoding="utf-8")
                    sys.stdout.write(text)
                else:
                    with open(dest, "w", encoding="utf-8", newline="\n") as f:
                        f.write(text)
                    print(f'"{name}" -> {dest} ({u[2]} bytes)')
            elif o.command == "put":
                if not o.args:
                    raise CardError("put FILE [NAME]")
                src = o.args[0]
                name = check_name(o.args[1] if len(o.args) > 1 else
                                  os.path.splitext(os.path.basename(src))[0])
                if o.data:
                    data = open(src, "rb").read()
                    k = s.save(name, data, MAGIC_D, (o.load, o.exec))
                    print(f'{src} -> "{name}" ({len(data)} bytes, data, slot {k})')
                    return 0
                raw = open(src, "rb").read()
                if raw[:4] == MAGIC_X:          # an executable (.px): as it is
                    k = s.save(name, raw, MAGIC_X)
                    print(f'{src} -> "{name}" ({len(raw)} bytes, executable, slot {k})')
                    return 0
                data = to_console(open(src, encoding="utf-8").read())
                for n, line in enumerate(data.split(b"\n")[:-1], 1):
                    if not line[:1].isdigit():
                        raise CardError(f"{src}: line {n} has no line number")
                k = s.save(name, data)
                print(f'{src} -> "{name}" ({len(data)} bytes, slot {k})')
            elif o.command == "del":
                if not o.args:
                    raise CardError("del NAME")
                name = check_name(o.args[0])
                u = s.find(name)
                if not u:
                    raise CardError(f'"{name}": FILE NOT FOUND')
                s.kill_file(u)
                print(f'"{name}" deleted')
            elif o.command == "format":
                if t.device and not o.yes:
                    raise CardError(f"{o.target}: format a device with --yes (everything on it is lost)")
                for k in range(s.slots):
                    s.kill(k)
                print(f"{s.slots} slots free")
            else:
                raise CardError(f"unknown command: {o.command}")
        finally:
            t.close()
    except CardError as e:
        print(f"sdcard: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
