"""Boot from the flash (sim/tb/tb_soc_flash.v), on the test SoC sim/socs/flashboot.toml.

gen(dir): generates the SoC, assembles the boards' ROM (sw/monitor/boot.s), the test firmware
(sim/tests_soc/firmware.s) and the flash writer (sw/flash/writer.s) with its
parameters set (JEDEC ID; program 600 bytes at 0x280000); their images
(tools/firmware.py) go to fw.hex, fw_id.hex and fw_gr.hex. Writes the screen
font.
check(dir): the console of each boot says what it should.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import firmware  # noqa: E402
import font  # noqa: E402
import mkrom  # noqa: E402
import socgen  # noqa: E402
from asm11 import Assembler  # noqa: E402

SOC = os.path.join(ROOT, "sim", "socs", "flashboot.toml")
ROM = os.path.join(ROOT, "sw", "monitor", "boot.s")
FW = os.path.join(ROOT, "sim", "tests_soc", "firmware.s")
WRITER = os.path.join(ROOT, "sw", "flash", "writer.s")
INC = os.path.join(ROOT, "sim", "build", "socgen", "flashboot")    # (its asm11 output)


def sources():
    return socgen.Soc(SOC).rtl_files() + ["sim/tb/sram_23aa02m.v", "sim/tb/spi_flash_model.v",
                                          "sim/tb/tb_soc_flash.v"]


def put(d, name, img):
    with open(os.path.join(d, name), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in img))


def gen(d):
    os.makedirs(d, exist_ok=True)
    if socgen.main([SOC]) != 0:
        print("FAIL: sim/socs/flashboot.toml is not generated")
        return None
    used, _ = mkrom.build(ROM, 0o174000, 512, os.path.join(d, "rom"), [INC])
    print(f"boot.s: {used} of 512 words in the ROM")
    words, _ = Assembler([INC]).run(open(FW, encoding="utf-8").read(), FW)
    put(d, "fw.hex", firmware.image(words, 0o1000))

    # The writer as firmware, with its parameters set
    words, sym = Assembler([INC]).run(open(WRITER, encoding="utf-8").read(), WRITER)
    w = dict(words)
    w[sym["P_OP"]] = 1
    put(d, "fw_id.hex", firmware.image(w, sym["START"]))
    w = dict(words)
    buf = 0o4000
    data = [(i * 7 + 3) & 0xFF for i in range(600)]
    for i in range(0, len(data), 2):
        w[buf + i] = data[i] | (data[i + 1] << 8)
    w.update({sym["P_OP"]: 2, sym["P_AHI"]: 0x28, sym["P_ALO"]: 0, sym["P_LEN"]: len(data),
              sym["P_BUF"]: buf})
    put(d, "fw_gr.hex", firmware.image(w, sym["START"]))

    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    return []


WANT = {
    1: ["firmware"],
    2: ["No firmware in flash", "uPDP-11 monitor"],
    3: ["Firmware: bad checksum", "uPDP-11 monitor"],
    4: ["BTN2: no firmware", "uPDP-11 monitor"],
}


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    parts = {}
    for chunk in out.split("\n#")[1:]:
        n, _, rest = chunk.partition("\n")
        parts[int(n)] = rest
    ok = True
    for n, wants in WANT.items():
        got = parts.get(n, "")
        if not all(w in got for w in wants) or (n == 1 and "monitor" in got):
            print(f"FAIL: boot {n}: {got.strip()!r}")
            ok = False
    if ok:
        print("PASS: boot from the flash")
    return ok
