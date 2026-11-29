"""Test of tools/load.py against the real monitor running on the ISA model.

The sw/monitor/monitor.s binary runs on model/pdp11_isa.py with an emulated
DL11 console; a fake serial port connects that console to load.Monitor.
Checked: loading and verifying sw/examples/hello.s and running it; loading a
program with several runs and hundreds of words; and that verification
detects a transmission error.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import pdp11_isa  # noqa: E402
import load  # noqa: E402
from asm11 import assemble  # noqa: E402

RCSR, RBUF, XCSR, XBUF = 0o177560, 0o177562, 0o177564, 0o177566


class ConsoleCPU(pdp11_isa.CPU):
    """ISA model with a polled DL11: transmitter always ready."""

    def __init__(self):
        super().__init__()
        self.inq = bytearray()
        self.out = bytearray()
        self.rdone = False
        self.rbuf = 0
        self.idle = 0           # RCSR reads with no data

    def rb(self, a):
        a &= 0xFFFF
        if a == RCSR:
            if not self.rdone and self.inq:
                self.rbuf = self.inq.pop(0)
                self.rdone = True
            if not self.rdone:
                self.idle += 1
            return 0o200 if self.rdone else 0
        if a == RBUF:
            self.rdone = False
            return self.rbuf
        if a == XCSR:
            return 0o200
        return super().rb(a)

    def wb(self, a, v):
        if (a & 0xFFFF) == XBUF:
            self.out.append(v & 0x7F)
            return
        super().wb(a, v)

    def rw(self, a):
        if (a & 0xFFFE) in (RCSR, RBUF, XCSR, XBUF):
            return self.rb(a)
        return super().rw(a)


class FakePort:
    """Fake serial port: writing feeds the console; reading runs the model."""

    def __init__(self, cpu, corrupt=None):
        self.cpu = cpu
        self.corrupt = corrupt          # function bytes -> bytes (line errors)

    def write(self, data):
        if self.corrupt:
            data = self.corrupt(data)
        self.cpu.inq.extend(data)

    def read(self, n):
        cpu = self.cpu
        cpu.idle = 0
        steps = 0
        while not cpu.out and not cpu.halted and steps < 200000:
            if cpu.idle > 3 and not cpu.inq:
                break                   # the monitor is waiting for the keyboard
            cpu.step()
            steps += 1
        data = bytes(cpu.out[:n])
        del cpu.out[:n]
        return data


def boot():
    cpu = ConsoleCPU()
    mon_path = os.path.join(ROOT, "sw", "monitor", "monitor.s")
    mon, _ = assemble(open(mon_path, encoding="utf-8").read(), mon_path)
    for a, w in mon.items():
        cpu.mem[a] = w & 0xFF
        cpu.mem[a + 1] = w >> 8
    cpu.r[7] = 0o174000
    cpu.psw = 0o340
    return cpu


def check():
    ok = True

    # 1. hello.s: load, verify, run
    cpu = boot()
    mon = load.Monitor(FakePort(cpu), timeout=5)
    mon.sync()
    words, entry = load.assemble(os.path.join(ROOT, "sw", "examples", "hello.s"))
    load.load(mon, words, verify=True, log=lambda s: None)
    mon.go(entry)
    out = mon._until(load.PROMPT, 5).decode("latin-1")
    if "Hello from the uPDP-11" not in out or entry != 0o1000:
        print(f"FAIL hello.s: entry {entry:o}, output {out!r}")
        ok = False
    else:
        print(f"ok   hello.s: {len(words)} words, entry {entry:06o}, run")

    # 2. Several runs and hundreds of words (multiple D lines, E in blocks)
    src = "        . = 2000\n" + "".join(f"        .word {(k * 0o1234 + 7) & 0o177777:o}\n"
                                        for k in range(300))
    src += "        . = 10000\n        .word 1, 2, 3\n        .end\n"
    words, _ = assemble(src)
    cpu = boot()
    mon = load.Monitor(FakePort(cpu), timeout=5)
    mon.sync()
    load.load(mon, words, verify=True, log=lambda s: None)
    mem_ok = all((cpu.mem[a] | (cpu.mem[a + 1] << 8)) == w for a, w in words.items())
    if not mem_ok:
        print("FAIL several runs: memory does not match")
        ok = False
    else:
        print(f"ok   several runs: {len(words)} words deposited and verified")

    # 3. A transmission error (one changed digit) is detected by verification
    hits = {"n": 0}

    def corrupt(data):
        if data.startswith(b"D ") and hits["n"] == 0:
            hits["n"] += 1
            i = data.rfind(b"7")
            if i > 2:
                data = data[:i] + b"6" + data[i + 1:]
        return data

    words, _ = load.assemble(os.path.join(ROOT, "sw", "examples", "hello.s"))
    cpu = boot()
    mon = load.Monitor(FakePort(cpu, corrupt), timeout=5)
    mon.sync()
    try:
        load.load(mon, words, verify=True, log=lambda s: None)
        print("FAIL transmission error: verification did not see it")
        ok = False
    except load.LoadError as e:
        print(f"ok   transmission error detected: {e}")

    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check() else 1)
