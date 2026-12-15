"""The native utilities (test "utils"; docs/utils.md): Files, Memory, System
and Edit, built for each board (sw/utils/build.py) and run from the BASIC on
the emulator, from its card, with the keys typed on its PS/2 keyboard.

  - the disassembler of Memory (sw/utils/memory/disasm.c) against the
    emulator's (emu/src/dis.c), on the PC: the 65536 first words alike (but
    the flags set or cleared together, which the emulator's leaves as .WORD);
  - Files, on the Tang Nano 9K and 20K (their flashes have their slots in
    different places): the card's files listed with their kinds and lengths,
    a text file shown, a program in hexadecimal (its first bytes the .px's),
    a copy to the RAM disk renamed there, a copy of a BASIC program to the
    flash, a file deleted from the card; back in the BASIC, DIR and LOAD see
    them as they should be (LOAD checks the sum);
  - Memory, on the Tang Nano 9K: the BASIC's first instructions in bank 0, a
    word written in bank 4 that the BASIC's BANK 4 and DEEK read, an
    instruction written there shown as such, and the console's registers in
    the CPU's view (dashes where there is nothing);
  - System, on the Tang Nano 9K and 20K: the board, the memory, the GPU (on
    the 20K) and the card's files; the memory test (16 frames) good, and with
    a word changed on purpose, that error reported with its address;
  - Edit: its text and its undo against plain arrays on the PC
    (sim/edit_model.c); on the Tang Nano 9K and 20K, texts of the card opened,
    edited in every way and saved, the files compared byte by byte (one of 57
    KB, edited at both ends); a BASIC program written and saved on the flash,
    which the BASIC loads and runs; and what it must not lose: a full card, a
    program with lines that LOAD would forget.

  python sim/utils_check.py
"""
import contextlib
import io
import os
import shutil
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "sw", "utils"))

QUIET = threading.Lock()

# keys that are not characters: their PS/2 bytes (set 2), then a pause
SPECIAL = {"UP": "E0 75 E0 F0 75", "DOWN": "E0 72 E0 F0 72", "LEFT": "E0 6B E0 F0 6B",
           "RIGHT": "E0 74 E0 F0 74", "TAB": "0D F0 0D", "ESC": "76 F0 76",
           "HOME": "E0 6C E0 F0 6C", "END": "E0 69 E0 F0 69", "PGUP": "E0 7D E0 F0 7D",
           "PGDN": "E0 7A E0 F0 7A", "DEL": "E0 71 E0 F0 71"}
SPECIAL.update({"^" + k: f"14 {c} F0 {c} F0 14" for k, c in      # (with Ctrl)
                {"F": "2B", "L": "4B", "M": "3A", "O": "44", "Q": "15", "R": "2D", "S": "1B",
                 "U": "3C", "V": "2A", "X": "22"}.items()})

DISASM_CMP = r"""
#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include "dis.h"
#include "disasm.h"
static uint16_t mem[4];
static unsigned get(unsigned a) { return mem[a / 2 & 3]; }
static int rd(void *c, uint16_t a, uint16_t *v) { (void)c; *v = mem[a / 2 & 3]; return 0; }
int main(void)
{
    int bad = 0;
    for (unsigned w = 0; w < 65536; w++) {
        char a[64], b[128];
        uint16_t ws[3];
        if (w >= 0241 && w <= 0277)             /* (the flags: the emulator's .WORD) */
            continue;
        mem[1] = (uint16_t)w;
        mem[2] = 01234;
        mem[3] = 0177670;
        int n = disasm(2, get, a), m = dis(2, rd, 0, 0, b, sizeof b, ws);
        char *q = b;                            /* (upper case, no space after a comma) */
        for (char *p = b; *p; p++)
            if (!(*p == ' ' && p > b && p[-1] == ','))
                *q++ = (char)toupper((unsigned char)*p);
        *q = 0;
        if (n != m || strcmp(a, b)) {
            if (bad++ < 10)
                printf("%06o: %s (%d), the emulator's %s (%d)\n", w, a, n, b, m);
        }
    }
    printf("%d\n", bad);
    return bad != 0;
}
"""


def keys(seq):
    """A list of texts and SPECIAL names (and "P", a 300 ms pause) -> --ps2"""
    import emu
    out = ["P"] * 3
    for t in seq:
        if t == "P":
            out.append("P")
        elif t in SPECIAL:
            out += SPECIAL[t].split() + ["P"]
        else:
            out += emu.keys_to_ps2(t).split()[3:]
    return " ".join(out)


def emulate(d, board, card, seq, seconds):
    """The board's emulator (a fresh flash), the BASIC typing seq -> the
    screen's lines"""
    import emu
    exe = emu.build(quiet=True)
    path = emu.machine_path(board)
    m = os.path.join(d, "machine_" + board)
    shutil.rmtree(m, ignore_errors=True)
    args = emu.prepare(path, m, sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(seconds), "--screen",
                                       "--sd", card, "--ps2", keys(seq), path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=900)
    if r.returncode:
        raise RuntimeError(f"the emulator: {r.stderr.strip()}")
    return [x.rstrip() for x in r.stdout.splitlines()]


def card(d, board, files):
    """A card image with files [(path, name, data?)] -> its path"""
    import sdcard
    img = os.path.join(d, f"card_{board}.img")
    if os.path.exists(img):
        os.remove(img)
    steps = [["create", img, "8"]]
    for path, name, data in files:
        steps.append([img, "put"] + (["--data"] if data else []) + [path, name])
    for s in steps:
        with QUIET, contextlib.redirect_stdout(io.StringIO()):   # (one thread at a time)
            failed = sdcard.main(s)
        if failed:
            raise RuntimeError(f"sdcard {' '.join(s)}")
    return img


def want(tag, lines, expected, bad):
    """Each expected line (a prefix with ^) on the screen, in that order"""
    pos = 0
    norm = [" ".join(x.split()) for x in lines]     # (spaces: any number)
    for e in expected:
        x = " ".join(e.lstrip("^").split())
        k = next((i for i in range(pos, len(norm))
                  if (norm[i].startswith(x) if e[0] == "^" else norm[i] == x)), None)
        if k is None:
            bad.append(f"{tag}: no {e!r} on the screen:\n    " + "\n    ".join(lines))
            return
        pos = k + 1


def check_disasm(d, bad):
    import emu
    cc = emu.compiler()
    if not cc:
        bad.append("disasm: no host C compiler")
        return
    src = os.path.join(d, "disasm_cmp.c")
    exe = os.path.join(d, "disasm_cmp" + (".exe" if os.name == "nt" else ""))
    with open(src, "w") as f:
        f.write(DISASM_CMP)
    r = subprocess.run([cc, "-O1", "-std=c11", "-D_DEFAULT_SOURCE", "-I", os.path.join(ROOT, "emu", "src"),
                        "-I", os.path.join(ROOT, "sw", "utils", "memory"), "-o", exe, src,
                        os.path.join(ROOT, "sw", "utils", "memory", "disasm.c"),
                        os.path.join(ROOT, "emu", "src", "dis.c")], capture_output=True, text=True)
    if r.returncode:
        bad.append(f"disasm: {r.stderr.strip()}")
        return
    r = subprocess.run([exe], capture_output=True, text=True)
    if r.returncode:
        bad.append(f"disasm: unlike the emulator's:\n{r.stdout}")


def check_files(d, board, px, bad):
    notes = os.path.join(d, "notes.txt")
    with open(notes, "w", newline="\n") as f:
        f.write("".join(f"line {i} of the notes\n" for i in range(1, 41)))
    prog = os.path.join(d, "hello.bas")
    with open(prog, "w", newline="\n") as f:
        f.write('10 PRINT "HELLO"\n20 GOTO 10\n')
    junk = os.path.join(d, "junk.bin")
    with open(junk, "wb") as f:
        f.write(bytes(range(256)))
    img = card(d, board, [(px["files"], "FILES", False), (notes, "NOTES", True),
                          (prog, "HELLO", False), (junk, "JUNK", True)])
    head = open(px["files"], "rb").read()[:8]
    run = ['RUN "SD:FILES"\n', "P", "TAB", "P", "P"]

    # the card's list, a text shown, a program in hexadecimal
    lines = emulate(d, board, img, run, 6)
    want(f"files {board} list", lines,
         ["^ FILES         FLASH   SD      RAM", "^ NAME              KIND    BYTES",
          f"^ FILES             PROG   {os.path.getsize(px['files']):6d}",
          f"^ NOTES DATA {os.path.getsize(notes)}", "^ HELLO             BASIC      28",
          "^ JUNK              DATA      256", "^ 4 FILES, 124 OF 128 SLOTS FREE"], bad)
    lines = emulate(d, board, img, run + ["DOWN", "\n", "P", "DOWN", "DOWN"], 7)
    want(f"files {board} text", lines, ["^ NOTES  TEXT", "line 3 of the notes", "line 4 of the notes",
                                        "^line 29 of the notes"], bad)
    lines = emulate(d, board, img, run + ["\n", "P"], 7)
    hexrow = "0000  " + " ".join(f"{b:02X}" for b in head)
    want(f"files {board} hex", lines, ["^ FILES  HEX", "^" + hexrow], bad)

    # copies, a rename, a deletion; then the BASIC
    seq = run + ["DOWN", "c", "r", "P", "2\n", "P", "P",            # NOTES -> RAM:NOTES2
                 "DOWN", "c", "f", "\n", "P", "P", "P",              # HELLO -> the flash
                 "DOWN", "d", "y", "P", "P",                         # JUNK deleted
                 "TAB", "P", "P", "r", "P", "\b" * 6 + "MEMO\n", "P", "P",  # RAM:NOTES2 -> MEMO
                 "ESC", "P", "P", "P",
                 'DIR\n', 'DIR "RAM:"\n', 'DIR "SD:"\n', 'LOAD "HELLO"\n', 'LIST\n']
    lines = emulate(d, board, img, seq, 24)
    want(f"files {board} BASIC", lines,
         ['DIR', '"HELLO"          28', '^59 SLOTS FREE' if board == "tang9k" else '^79 SLOTS FREE',
          'DIR "RAM:"', '^"MEMO"',
          'DIR "SD:"', '^"FILES"',  f'"NOTES" {os.path.getsize(notes)} DATA', '"HELLO"          28', '^125 SLOTS FREE',
          'LOAD "HELLO"', 'READY.', 'LIST', '10 PRINT "HELLO"', '20 GOTO 10'], bad)


def check_memory(d, px, bad):
    img = card(d, "tang9k", [(px["memory"], "MEMORY", False)])
    run = ['RUN "SD:MEMORY"\n', "P", "P"]
    lines = emulate(d, "tang9k", img, run + ["m", "m", "P"], 6)
    want("memory code", lines, ["^ MEMORY  BANK 0", "001000 106427 MTPS #340"], bad)
    seq = run + ["g", "1000000\n", "P", "\n", "123456\n", "P", "\n", "12700\n", "\n", "1234\n",
                 "m", "m", "P", "g", "1000002\n", "P", "P"]
    lines = emulate(d, "tang9k", img, seq, 8)
    want("memory edit", lines, ["^ MEMORY  BANK 4", "000002 012700 MOV #1234,R0", "000006 000000 HALT",
                                "^01000002  012700 15C0  5568"], bad)
    lines = emulate(d, "tang9k", img, seq + ["ESC", "P", "P", "BANK 4:PRINT DEEK(0):BANK\n"], 10)
    want("memory BANK 4", lines, ["-22738"], bad)             # (0123456)
    lines = emulate(d, "tang9k", img, run + ["c", "P", "g", "177560\n", "P", "P"], 7)
    want("memory CPU", lines, ["^ MEMORY  CPU VIEW", "177560 000000 000000 000200 000000",
                               "177570 000000 000001 ------ ------"], bad)


def check_system(d, board, px, test_px, fault_px, bad):
    img = card(d, board, [(px["system"], "SYSTEM", False), (test_px, "TEST", False),
                          (fault_px, "FAULT", False)])
    lines = emulate(d, board, img, ['RUN "SD:SYSTEM"\n', "P", "P"], 6)
    kb, gfx = {"tang9k": ("8184 KB, 1023", "NONE (TEXT ONLY)"),
               "tang20k": ("6144 KB, 768", "2D GPU, 256 COLOURS")}[board]
    name = {"tang9k": "TANG NANO 9K", "tang20k": "TANG NANO 20K"}[board]
    want(f"system {board}", lines, [f"^ BOARD      {name}", f"^ MEMORY     {kb} FRAMES",
                                    "^  BASIC     FRAMES 0-6", "^  RAM DISK  0 FILES, 0 KB",
                                    f"^ GRAPHICS   {gfx}", "^ SD CARD    3 FILES, 125 SLOTS FREE",
                                    "^ FLASH      0 FILES"], bad)
    lines = emulate(d, board, img, ['RUN "SD:TEST"\n', "P", "P", "t"], 14)
    want(f"system {board} test", lines, ["^ FRAMES 7-22 (128 KB)", "^ ADDRESS                        GOOD",
                                         "^ BYTES                          GOOD",
                                         "^ THE MEMORY IS GOOD: NO ERRORS"], bad)
    lines = emulate(d, board, img, ['RUN "SD:FAULT"\n', "P", "P", "t"], 14)
    want(f"system {board} fault", lines, ["^ ADDRESS                        ERRORS",
                                          "^ INVERTED                       GOOD",
                                          "^ ERRORS: 1", "^ 00220366 WROTE 011006 READ 011406"], bad)


def check_edit_model(d, bad):
    import emu
    cc = emu.compiler()
    if not cc:
        bad.append("edit: no host C compiler")
        return
    exe = os.path.join(d, "edit_model" + (".exe" if os.name == "nt" else ""))
    utils = os.path.join(ROOT, "sw", "utils")
    r = subprocess.run([cc, "-O1", "-std=c11", "-Wall", "-Wextra", "-I", os.path.join(utils, "common"),
                        "-I", os.path.join(utils, "edit"), "-o", exe, os.path.join(HERE, "edit_model.c"),
                        os.path.join(utils, "edit", "text.c"), os.path.join(utils, "edit", "undo.c")],
                       capture_output=True, text=True)
    if r.returncode:
        bad.append(f"edit: {r.stderr.strip()}")
        return
    r = subprocess.run([exe], capture_output=True, text=True, timeout=300)
    if r.returncode:
        bad.append(f"edit: the text, unlike the model's: {r.stdout.strip()} (exit {r.returncode})")


def check_edit(d, board, px, bad):
    import sdcard

    def put(name, data):
        path = os.path.join(d, name.lower())
        with open(path, "wb") as f:
            f.write(data)
        return path

    notes = "".join(f"line {i} of the notes\n" for i in range(1, 41)).encode()
    wide = b"short\n" + b"".join(b"%d," % i for i in range(60)) + b"\n\ta tab\nlast, no end"
    big = b"".join(b"%04d some words to fill this line\n" % i for i in range(1, 1700))
    files = [(px["edit"], "EDIT", False), (put("NOTES", notes), "NOTES", True), (put("WIDE", wide), "WIDE", True),
             (put("HELLO", b'10 PRINT "HELLO"\n20 GOTO 10\n'), "HELLO", False), (put("BIG", big), "BIG", True)]
    run = ['RUN "SD:EDIT"\n', "P", "P"]
    nth = lambda k: ["DOWN"] * k + ["\n", "P"]         # (the k-th file of the list opened)
    save = ["^S", "P", "P", "P"]

    def edit(tag, seq, seconds, expected, want_files):
        img = card(d, board, files)
        lines = emulate(d, board, img, run + seq, seconds)
        want(f"edit {board} {tag}", lines, expected, bad)
        for name, data in want_files.items():
            out = os.path.join(d, "got")
            if os.path.exists(out):
                os.remove(out)
            with QUIET, contextlib.redirect_stdout(io.StringIO()):
                sdcard.main([img, "get", name, out])
            got = open(out, "rb").read() if os.path.exists(out) else None
            if got != data:
                bad.append(f"edit {board} {tag}: {name} on the card is {got and got[:80]!r}, "
                           f"{got and len(got)} bytes, not {data[:80]!r}, {len(data)}")

    edit("list", [], 6, ["^ EDIT: OPEN FLASH SD RAM", "^ EDIT PROG", "^ NOTES DATA", "^ HELLO BASIC 28"], {})
    n = notes.split(b"\n")
    edit("keys", nth(1) + ["END", "!", "\n", "PGDN", "PGUP", "2\tb", "LEFT", "\b", "DOWN", "DOWN", "END",
                           "DEL", "P"] + save, 13, ["^ EDIT SD:NOTES", "SAVED"],
         {"NOTES": b"\n".join([n[0] + b"!", b"2b", n[1], n[2] + n[3]] + n[4:])})
    edit("a long line", nth(2) + ["DOWN", "END", "END!", "P"] + save, 11, ["^ EDIT SD:WIDE L2 C175", "SAVED"],
         {"WIDE": wide.replace(b"59,\n", b"59,END!\n")})
    edit("find, replace, undo, blocks",
         nth(1) + ["^F", "LINE 9 \n", "P", "^X", "P", "^L", "2\n", "P", "^V", "P",       # (line 9 to line 2)
                   "^R", "notes\n", "P", "text\n", "P", "y", "P", "a", "P", "P", "^U", "HOME", "P",  # (undone)
                   "^M", "DOWN", "DOWN", "ESC", "c", "P", "^O", "P", "P", "P", "DOWN", "\n", "P", "y", "P", "P",
                   "END", "^V", "P"] + save, 22, ["^ EDIT SD:WIDE", "SAVED"],
         {"WIDE": b"short" + b"\n".join([n[1], n[2], b""]) + wide[5:], "NOTES": notes})
    edit("a BASIC program", ["n", "P", '10 PRINT "EDIT"\n20 PRINT 6*7', "ESC", "s", "f", "P", "prog\n", "P", "P",
                             "y", "P", "P", "P", "^Q", "P", "P", 'LOAD "PROG"\n', "LIST\n", "RUN\n"], 17,
         ['LOAD "PROG"', "LIST", '10 PRINT "EDIT"', "20 PRINT 6*7", "RUN", "EDIT", "42"], {})
    edit("a line without its number", nth(3) + ["DOWN", "PRINT 1\n", "^S", "P", "P"], 10,
         ["^ EDIT SD:HELLO * L2 C1", "LOAD FORGETS THIS LINE. SAVE? (Y/N)"],
         {"HELLO": b'10 PRINT "HELLO"\n20 GOTO 10\n'})
    edit("a big file", nth(4) + ["P", "P", "P", "A", "END", "END", "Z"] + save + ["P", "P", "P"], 20,
         ["^ EDIT SD:BIG L1700 C2", "SAVED"], {"BIG": b"A" + big + b"Z"})
    if board == "tang9k":                       # (the same code: one board is enough)
        one = put("ONE", b"one\n")
        files += [(one, f"F{k}", True) for k in range(128 - len(files))]
        edit("a full card", ["n", "P", "abc", "^S", "s", "P", "x\n", "P", "P", "P", "P"], 13,
             ["^ EDIT (NEW) * L1 C4", "abc", "NOT SAVED: DISK FULL"], {"F0": b"one\n"})


def check(d):
    import asm11
    import build
    os.makedirs(d, exist_ok=True)
    bad = []
    asm11.tool("cc11")
    px = {}
    for board in build.BOARDS:                  # (every one builds)
        out = os.path.join(d, board)
        px[board] = {u: build.build(u, board, out=out, quiet=True) for u in build.UTILS}
    test_px, fault_px = {}, {}
    for board in ("tang9k", "tang20k"):
        test_px[board] = build.build("system", board, out=os.path.join(d, board, "test"),
                                     defines=["FRAMES=16"], quiet=True)
        fault_px[board] = build.build("system", board, out=os.path.join(d, board, "fault"),
                                      defines=["FRAMES=16", "FAULT=3"], quiet=True)
    check_disasm(d, bad)
    check_edit_model(d, bad)
    jobs = [(check_files, os.path.join(d, "files9"), "tang9k", px["tang9k"]),
            (check_files, os.path.join(d, "files20"), "tang20k", px["tang20k"]),
            (check_memory, os.path.join(d, "memory"), px["tang9k"]),
            (check_edit, os.path.join(d, "edit9"), "tang9k", px["tang9k"]),
            (check_edit, os.path.join(d, "edit20"), "tang20k", px["tang20k"]),
            (check_system, os.path.join(d, "system9"), "tang9k", px["tang9k"], test_px["tang9k"],
             fault_px["tang9k"]),
            (check_system, os.path.join(d, "system20"), "tang20k", px["tang20k"], test_px["tang20k"],
             fault_px["tang20k"])]
    results = []

    def run(job):
        f, jd, *args = job
        os.makedirs(jd, exist_ok=True)
        mine = []
        f(jd, *args, mine)
        return mine

    with ThreadPoolExecutor(max_workers=len(jobs)) as ex:
        for mine in ex.map(run, jobs):
            results += mine
    bad += results
    for b in bad:
        print("  " + b)
    sizes = ", ".join(f"{os.path.basename(p)} {os.path.getsize(p)}" for p in px["tang9k"].values())
    print("FAIL" if bad else f"PASS: the native utilities (Files, Memory, System, Edit; the disassembler "
                             f"as the emulator's; {sizes} bytes)")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "utils")) else 1)
