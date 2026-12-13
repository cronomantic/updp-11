"""Files longer than a slot (test "bigfile"): a file over 65024 bytes goes on
into the next 64 KB slots of the flash and the card (docs/basic.md section 7),
and is as long as the RAM disk lets it be. In the emulator, on the Tang Nano 9K
and the Tang Nano 20K:

  - tools/sdcard.py puts on a card image a big data file (150000 bytes, three
    slots), a banked executable over 64 KB (BIGPX, two slots: ld11 --bank) and
    small files around them; its dir counts the free slots past them;
  - BIGF, a C program (--exec): deletes HOLE, the free slot between two files,
    and a file it writes there that reaches the next file's slot fails with
    ENOSPC (the slots of a file go one after the other); it reads the big file
    the PC put; it writes 140000 bytes to the card, the flash and the RAM disk
    and reads them back; it prints "BIGF PASS 0";
  - tools/sdcard.py gets what BIGF wrote, from the card and the flash images:
    the same bytes;
  - the BASIC runs BIGPX from the card and from the flash (RUN "SD:BIGPX", RUN
    "BIGPX": exit codes 30), and its DIR shows the big files with their length
    and the free slots that tools/sdcard.py counts.

  python sim/bigfile_check.py [BOARD...]
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

N_PC = 150000                   # the big file the PC puts
N_DEV = 140000                  # what BIGF writes on each device

BIGF = r"""/* bigf.c: files longer than a slot (sim/bigfile_check.py) */
#include <errno.h>
#include <stdio.h>

static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %%d\n", __LINE__); fails++; } } while (0)

static int pat(long i) { return (int)((i * 7 + (i >> 8)) & 0xff); }

static int wr(const char *name, long n)
{
    FILE *f = fopen(name, "w");
    if (!f)
        return -1;
    for (long i = 0; i < n; i++)
        if (putc(pat(i), f) == EOF) {
            int e = errno;                      /* (fclose's EBADF after it) */
            fclose(f);
            errno = e;
            return -1;
        }
    return fclose(f) ? -1 : 0;
}

static int rd(const char *name, long n)
{
    FILE *f = fopen(name, "r");
    if (!f)
        return -1;
    long i = 0;
    int c;
    while ((c = getc(f)) != EOF) {
        if (c != pat(i)) {
            fclose(f);
            return -2;
        }
        i++;
    }
    if (fclose(f))
        return -3;
    return i == n ? 0 : -4;
}

int main(void)
{
    CHECK(remove("SD:HOLE") == 0);              /* slot 1 free, C in slot 2 */
    errno = 0;
    CHECK(wr("SD:Y", 70000L) == -1 && errno == ENOSPC);
    CHECK(wr("SD:Z", 1000L) == 0);              /* (fits in slot 1) */
    CHECK(rd("SD:B", %(N_PC)dL) == 0);          /* the PC's, three slots */
    CHECK(wr("SD:BIGW", %(N_DEV)dL) == 0);
    CHECK(rd("SD:BIGW", %(N_DEV)dL) == 0);
    CHECK(wr("BIGW", %(N_DEV)dL) == 0);         /* the flash */
    CHECK(rd("BIGW", %(N_DEV)dL) == 0);
    CHECK(wr("RAM:BIGW", %(N_DEV)dL) == 0);
    CHECK(rd("RAM:BIGW", %(N_DEV)dL) == 0);
    CHECK(remove("RAM:BIGW") == 0);
    printf("BIGF %%s %%d\n", fails ? "FAIL" : "PASS", fails);
    getchar();
    return 0;
}
""" % {"N_PC": N_PC, "N_DEV": N_DEV}

BIGMAIN = """/* bigmain.c: a banked program over 64 KB (sim/bigfile_check.py) */
int b1(void), b2(void), b3(void), b4(void);
static const char pad[30000] = { 1 };           /* (resident data, in the file) */

int main(void)
{
    return pad[0] + b1() + b2() + b3() + b4() + 19;     /* 30 */
}
"""

BANK = """; bank%(n)d.s: a bank of 7 KB (sim/bigfile_check.py)
        .case
        .text
        .globl  _b%(n)d
_b%(n)d:    mov     #%(n)d., r0
        rts     pc
        .blkw   3500.
"""


def pat(n):
    return bytes((i * 7 + (i >> 8)) & 0xFF for i in range(n))


def cc11(board, out, srcs):
    import asm11
    r = subprocess.run([asm11.tool("cc11"), "--board", board, "-o", out] + srcs,
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        raise RuntimeError(f"cc11: {r.stderr.strip()}")
    return out


def emulate(exe, args, path, extra, keys=(), seconds=10):
    import emu
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(seconds), "--screen"]
                       + (["--ps2", " P P P P P P P P P P ".join(emu.keys_to_ps2(k) for k in keys)]
                          if keys else []) + extra + [path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=900)
    return r, [x.rstrip() for x in r.stdout.splitlines()]


def card_files(img, flash_board=None):
    """{name: (slot, length)} and the free slots of an image, as sdcard.py sees them."""
    import sdcard
    layout = sdcard.flash_layout(flash_board) if flash_board else sdcard.CARD
    t = sdcard.Target(img, False)
    try:
        s = sdcard.Store(t, layout)
        used, _ = s.scan()
        return {u[1]: (u[0], u[2]) for u in used}, s.free(used)
    finally:
        t.close()


def get(img, name, dest, flash_board=None):
    import sdcard
    opts = ["--flash", "--board", flash_board] if flash_board else []
    if sdcard.main([img, "get", name, dest] + opts):
        return None
    return open(dest, "rb").read()


def check_board(board, d):
    import emu
    import images
    import sdcard
    os.makedirs(d, exist_ok=True)
    images.build(board)                         # (with cc11's run-time)
    bad = []

    def src(name, text):
        p = os.path.join(d, name)
        open(p, "w", encoding="utf-8", newline="\n").write(text)
        return p

    try:
        bigf = cc11(board, os.path.join(d, "bigf.px"), [src("bigf.c", BIGF)])
        bigpx = cc11(board, os.path.join(d, "bigpx.px"),
                     [src("bigmain.c", BIGMAIN)] +
                     sum((["--bank", str(n), src(f"bank{n}.s", BANK % {"n": n})] for n in (1, 2, 3, 4)),
                         []))
    except RuntimeError as e:
        print(f"FAIL  bigfile {board}: {e}")
        return False
    if os.path.getsize(bigpx) <= 65024:
        print(f"FAIL  bigfile {board}: BIGPX is only {os.path.getsize(bigpx)} bytes")
        return False

    # the card, from the PC
    img = os.path.join(d, "card.img")
    if os.path.exists(img):
        os.remove(img)
    small = src("small.bin", "SMALL")
    big = os.path.join(d, "b.bin")
    open(big, "wb").write(pat(N_PC))
    for s in (["create", img, "8"], [img, "put", "--data", small, "A"],
              [img, "put", "--data", small, "HOLE"], [img, "put", "--data", small, "C"],
              [img, "put", "--data", big, "B"], [img, "put", bigpx, "BIGPX"]):
        if sdcard.main(s):
            print(f"FAIL  bigfile {board}: sdcard {' '.join(s[1:])}")
            return False
    files, free = card_files(img)
    want = {"A": (0, 5), "HOLE": (1, 5), "C": (2, 5), "B": (3, N_PC),
            "BIGPX": (6, os.path.getsize(bigpx))}
    if files != want or free != 128 - 8:
        bad.append(f"sdcard.py put: {files}, {free} free; expected {want}, 120 free")

    # the machine, with BIGPX on its flash too
    exe = emu.build(quiet=True)
    path = emu.machine_path(board)
    mdir = os.path.join(d, "machine")
    args = emu.prepare(path, mdir, sd=False)
    flash = os.path.join(mdir, "flash.img")
    if sdcard.main([flash, "--flash", "--board", board, "put", bigpx, "BIGPX"]):
        bad.append("sdcard.py put BIGPX on the flash image")

    r, lines = emulate(exe, args, path, ["--sd", img, "--exec", bigf], seconds=240)
    if "BIGF PASS 0" not in lines:
        bad.append("BIGF:\n    " + "\n    ".join(x for x in lines if x.strip()) + r.stderr[-300:])
    else:
        files, free = card_files(img)
        if "HOLE" in files or "Y" in files or files.get("Z", (0,))[0] != 1 or \
                files.get("BIGW", (0, 0))[1] != N_DEV:
            bad.append(f"the card after BIGF: {files}")
        if get(img, "BIGW", os.path.join(d, "bigw_sd.bin")) != pat(N_DEV):
            bad.append("BIGW on the card: not the bytes BIGF wrote")
        if get(flash, "BIGW", os.path.join(d, "bigw_fl.bin"), board) != pat(N_DEV):
            bad.append("BIGW on the flash: not the bytes BIGF wrote")

        keys = ('RUN "SD:BIGPX":A=EXITCODE:RUN "BIGPX":PRINT "BIG";A;EXITCODE\n',
                'DIR "SD:"\n')
        r, lines = emulate(exe, args, path, ["--sd", img], keys, seconds=20)
        want = ["BIG 30  30", f'"BIGW"              {N_DEV}', f'"B"                 {N_PC}',
                f"{free} SLOTS FREE"]
        miss = [w for w in want if not any(x.startswith(w) for x in lines)]
        if miss:
            bad.append(f"the BASIC: missing {miss}:\n    " + "\n    ".join(x for x in lines if x.strip())
                       + r.stderr[-300:])

    for b in bad:
        print(f"FAIL  bigfile {board}: {b}")
    if not bad:
        print(f"ok    bigfile {board}: sdcard.py, BIGF on the card, the flash and the RAM disk, "
              f"BIGPX ({os.path.getsize(bigpx)} bytes) from the card and the flash, DIR")
    return not bad


def check(d, boards=("tang9k", "tang20k")):
    ok = all([check_board(b, os.path.join(d, b)) for b in boards])
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "bigfile"), sys.argv[1:] or ("tang9k", "tang20k"))
             else 1)
