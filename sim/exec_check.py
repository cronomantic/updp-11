"""The loader in the emulator (test "exec"): executables run from the BASIC and
from the emulator's --exec (docs/loader.md).

A small program in assembler (PROG below), linked with the board's libsys into
a .px (as11 -o, ld11), on the emulated card (tools/sdcard.py put):
  - a BASIC program with variables does RUN "SD:PROG"; the program prints,
    writes the file OUT (2 bytes) on the RAM disk and exits with code 3; the
    BASIC goes on after its RUN with its variables, EXITCODE is 3, OUT is on
    the RAM disk and the program's lines are there (LIST);
  - NEST, a program that runs PROG and exits with 10 + its code: EXITCODE 13
    (the BASIC, NEST and PROG in their own frames; the stub of the first);
  - BANKS, a program with two banks (ld11 --bank): a function of bank 1 calls
    one of bank 2, then it runs PROG, then calls bank 2 again (its bank table,
    at 000600, untouched by the loader): EXITCODE 28;
  - the errors: an executable whose sum does not match (BAD FILE), one that
    needs what the machine lacks (NOT AVAILABLE), a data file (BAD FILE), no
    file (FILE NOT FOUND), no room for its frames (OUT OF MEMORY, the big
    arrays taking the memory);
  - --exec: the emulator runs it straight away; its exit boots the BASIC,
    whose RAM disk has OUT; --exec of one the machine cannot run: status 2.
On the Tang Nano 9K and the Tang Nano 20K (23 bits: MAPX, the frames below
4 MB).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

PROG = """; The loader's test program (sim/exec_check.py)
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  exit, kb_isr, k_init, p_init, p_putc, st_create, st_putc, st_ready
        .globl  st_sname, st_wclose, st_wopen, st_wtype, st_aux1, st_aux2, sys_err
        .globl  xm_init
        .text
start:  mov #fail, sys_err
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        jsr pc, xm_init
        jsr pc, k_init
        jsr pc, p_init
        mtps #0
        mov #msg, r1
1$:     movb (r1)+, r0
        beq 2$
        jsr pc, p_putc
        br  1$
2$:     mov #7, r1              ; RAM:OUT, two bytes
        mov #fname, r2
        jsr pc, st_sname
        jsr pc, st_ready
        jsr pc, st_create
        mov #1, st_wtype
        clr st_aux1
        clr st_aux2
        jsr pc, st_wopen
        mov #'H, r0
        jsr pc, st_putc
        mov #'I, r0
        jsr pc, st_putc
        jsr pc, st_wclose
        mov #3, r0
        jmp exit
fail:   add #100., r0           ; a libsys error: exit with 100 + its code
        jmp exit
msg:    .asciz /HELLO FROM PX/
fname:  .ascii /RAM:OUT/
        .end start
"""

NEST = """; The loader's test: a program that runs another (sim/exec_check.py)
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  exec, exit, kb_isr, k_init, st_sname, sys_err, xm_init
        .text
start:  mov #fail, sys_err
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        jsr pc, xm_init
        jsr pc, k_init
        mtps #0
        mov #7, r1              ; SD:PROG, and back here: 10 + its code
        mov #pname, r2
        jsr pc, st_sname
        jsr pc, exec
        bcs 1$
        add #10., r0
        jmp exit
1$:     mov #99., r0
        jmp exit
fail:   add #100., r0
        jmp exit
pname:  .ascii /SD:PROG/
        .end start
"""

BMAIN = """; The loader's test: a program with banks (sim/exec_check.py)
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  exec, exit, kb_isr, k_init, st_sname, sys_err, xm_init, b1, b2
        .text
start:  mov #fail, sys_err
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        jsr pc, xm_init
        jsr pc, k_init
        mtps #0
        jsr pc, b1              ; bank 1: b2() + 1 = 3
        mov r0, r4
        mov #7, r1              ; SD:PROG: its code, 3
        mov #pname, r2
        jsr pc, st_sname
        jsr pc, exec
        bcs 1$
        add r0, r4
        jsr pc, b2              ; bank 2 again: 2
        add r0, r4
        mov r4, r0
        add #20., r0            ; 20 + 3 + 3 + 2
        jmp exit
1$:     mov #99., r0
        jmp exit
fail:   add #100., r0
        jmp exit
pname:  .ascii /SD:PROG/
        .end start
"""

BANK1 = """        .globl  b1, b2
        .text
b1:     jsr pc, b2
        inc r0
        rts pc
"""

BANK2 = """        .globl  b2
        .text
b2:     mov #2, r0
        rts pc
        .blkw 2000.             ; (a bank of 4 KB)
"""

BOARDS = {
    # board: (what it lacks, for NOT AVAILABLE; a DIM BANK that leaves no 7 frames)
    "tang9k": ("gpu", 'DIM BANK C(2040,2030):PRINT "DIMOK"\n'),
    "tang20k": (None, None),
}


def link(board, d, needs=None, name="prog", text=PROG):
    """PROG as an executable for the board -> its path."""
    import asm11
    import firmware
    fw = firmware.build(board, d=os.path.join(d, "fw"))
    src, obj, px = (os.path.join(d, name + e) for e in (".s", ".o", ".px"))
    open(src, "w", encoding="utf-8", newline="\n").write(text)
    inc = [os.path.join(ROOT, "sw", "socs", board), firmware.LIBSYS_DIR, asm11.INCLUDE_DIR]
    cmd = [asm11.tool("as11"), "-o", obj]
    for i in inc:
        cmd += ["-I", i]
    r = subprocess.run(cmd + [src], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr)
    cmd = [asm11.tool("ld11"), "-o", px] + (["--needs", needs] if needs else [])
    r = subprocess.run(cmd + [obj, os.path.join(fw.dir, "libsys.a")], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr)
    return px


def link_banks(board, d):
    """BMAIN with BANK1 in bank 1 and BANK2 in bank 2 -> its path."""
    import asm11
    import firmware
    fw = firmware.build(board, d=os.path.join(d, "fw"))
    inc = [os.path.join(ROOT, "sw", "socs", board), firmware.LIBSYS_DIR, asm11.INCLUDE_DIR]
    objs = []
    for name, text in (("bmain", BMAIN), ("bank1", BANK1), ("bank2", BANK2)):
        src, obj = os.path.join(d, name + ".s"), os.path.join(d, name + ".o")
        open(src, "w", encoding="utf-8", newline="\n").write(text)
        cmd = [asm11.tool("as11"), "-o", obj]
        for i in inc:
            cmd += ["-I", i]
        r = subprocess.run(cmd + [src], capture_output=True, text=True)
        if r.returncode:
            raise RuntimeError(r.stderr)
        objs.append(obj)
    px = os.path.join(d, "banks.px")
    r = subprocess.run([asm11.tool("ld11"), "-o", px, objs[0], os.path.join(fw.dir, "libsys.a"),
                        "--bank", "1", objs[1], "--bank", "2", objs[2]],
                       capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stderr)
    return px


def run(board, d, img, keys, seconds=10, extra=()):
    import emu
    exe = emu.build(quiet=True)
    path = emu.machine_path(board)
    args = emu.prepare(path, os.path.join(d, "machine"), sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(seconds), "--screen",
                                       "--sd", img, "--ps2", emu.keys_to_ps2(keys)] + list(extra)
                       + [path], capture_output=True, text=True, stdin=subprocess.DEVNULL,
                       timeout=600)
    return r, [x.rstrip() for x in r.stdout.splitlines()]


def expect(tag, lines, want, r):
    pos = 0
    for e in want:
        k = next((i for i in range(pos, len(lines))
                  if (lines[i].startswith(e[1:]) if e[0] == "^" else lines[i] == e)), None)
        if k is None:
            print(f"FAIL: exec {tag}: missing {e!r} on the screen\n" + "\n".join(lines)
                  + r.stderr[-300:])
            return False
        pos = k + 1
    return True


def check_board(board, d):
    import sdcard
    lack, dim = BOARDS[board]
    os.makedirs(d, exist_ok=True)
    px = link(board, d)
    bad = os.path.join(d, "bad.px")             # a data byte changed: the .px sum fails
    b = bytearray(open(px, "rb").read())
    b[40] ^= 1
    open(bad, "wb").write(bytes(b))
    dat = os.path.join(d, "dat.bin")
    open(dat, "wb").write(b"DATA")
    img = os.path.join(d, "card.img")
    if os.path.exists(img):
        os.remove(img)
    steps = [["create", img, "8"], [img, "put", px, "PROG"], [img, "put", bad, "BAD"],
             [img, "put", "--data", dat, "DAT"],
             [img, "put", link(board, d, None, "nest", NEST), "NEST"],
             [img, "put", link_banks(board, d), "BANKS"]]
    if lack:
        steps.append([img, "put", link(board, d, lack, "need"), "NEED"])
    for s in steps:
        if sdcard.main(s):
            print(f"FAIL: exec {board}: sdcard {' '.join(s[1:])}")
            return False

    # RUN "SD:PROG" from a program, and back
    keys = ('10 A=42:B$="KEEP"\n'
            '20 RUN "SD:PROG"\n'
            '30 PRINT "BACK";A;B$;EXITCODE\n'
            'RUN\n'
            'DIR "RAM:"\n'
            'LIST 30\n')
    r, lines = run(board, d, img, keys)
    if not expect(f"{board} RUN", lines, ["BACK 42 KEEP 3", '^"OUT"', '30 PRINT "BACK";A;B$;EXITCODE'],
                  r):
        return False
    if not any(x.startswith('"OUT"') and x.endswith("2 DATA") for x in lines):
        print(f"FAIL: exec {board}: OUT is not a 2-byte data file\n" + "\n".join(lines))
        return False

    # the errors
    keys = 'RUN "SD:BAD"\nRUN "SD:DAT"\nRUN "SD:NOPE"\n'
    want = ["?BAD FILE", "?BAD FILE", "?FILE NOT FOUND"]
    if lack:
        keys += 'RUN "SD:NEED"\n'
        want.append("?NOT AVAILABLE")
    if dim:
        keys += dim + 'RUN "SD:PROG"\n'
        want += ["DIMOK", "?OUT OF MEMORY"]
    r, lines = run(board, d, img, keys)
    if not expect(f"{board} errors", lines, want, r):
        return False

    # NEST and BANKS, each alone (what is typed while a program runs is lost)
    for name, want in (("NEST", "NEST 13"), ("BANKS", "BANKS 28")):
        r, lines = run(board, d, img, f'RUN "SD:{name}":PRINT "{name}";EXITCODE\n')
        if not expect(f"{board} {name}", lines, [want], r):
            return False

    # --exec: straight away; its exit boots the BASIC, whose RAM disk has OUT
    r, lines = run(board, d, img, '\n\nDIR "RAM:"\n', extra=["--exec", px])
    if not expect(f"{board} --exec", lines, ["^READY", '^"OUT"'], r):
        return False
    if lack:
        r, _ = run(board, d, img, "", seconds=1, extra=["--exec", os.path.join(d, "need.px")])
        if r.returncode != 2 or "NOT AVAILABLE" not in r.stderr:
            print(f"FAIL: exec {board}: --exec of NEED gave {r.returncode}: {r.stderr.strip()}")
            return False
    return True


def check(d):
    for board in BOARDS:
        if not check_board(board, os.path.join(d, board)):
            return False
    print(f"PASS: the loader in the emulator ({', '.join(BOARDS)}: RUN \"NAME\" and back, "
          "banks, its errors, --exec)")
    return True


if __name__ == "__main__":
    sys.exit(0 if check(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "exec"))
             else 1)
