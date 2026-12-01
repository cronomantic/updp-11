"""The Xyloni firmware BASIC, on the model (sim/xyloni_model.py).

Each test boots the firmware on the model, types a few lines (with the Spanish
layout, as a person would type them) and compares the screen, row by row, with
the expected one. No Verilog: seconds per test.

  python sim/basic_check.py            all of them
  python sim/basic_check.py -v NAME    one, showing the screen
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
import firmware_check as fc  # noqa: E402
import xyloni_model  # noqa: E402
from asm11 import Assembler  # noqa: E402

_FW = None


def firmware():
    global _FW
    if _FW is None:
        a = Assembler([fc.inc("xyloni")])
        words, sym = a.run(open(fc.FW, encoding="utf-8").read(), fc.FW)
        _FW = (words, sym, a.entry)
    return _FW


class Session:
    def __init__(self, media=None):
        """media: (flash, sd, extra RAM) of another session, to "reboot" keeping them."""
        words, self.sym, entry = firmware()
        self.m = xyloni_model.Xyloni()
        if media:
            self.m.flash, self.m.sd, self.m.xmem = media
        self.m.load(words, entry)
        self.wait()

    def media(self):
        return self.m.flash, self.m.sd, self.m.xmem

    def wait(self):
        n = self.m.run_until_wait(self.sym["K_GETC"])
        if self.m.halted:
            raise RuntimeError(f"the CPU halted at {self.m.r[7]:06o}")
        return n

    def line(self, text):
        self.m.type_keys(fc.text(text) + fc.key(fc.ENTER))
        self.wait()

    def lines(self, *ts):
        for t in ts:
            if t.endswith("<ESC>"):         # Enter, a while, and Esc
                self.m.type_keys(fc.text(t[:-5]) + fc.key(fc.ENTER))
                self.m.run_for(300000)
                self.m.type_keys(fc.key(0x76))
                self.wait()
            else:
                self.line(t)

    def rows(self):
        return [fc.row_text([c & 0xFF for c in row]) for row in self.m.screen()]

    def after(self, mark):
        """Rows from the last one starting with mark (included), without trailing blank ones."""
        f = self.rows()
        i = max(k for k, r in enumerate(f) if r.startswith(mark))
        out = f[i:]
        while out and not out[-1]:
            out.pop()
        return out


# Each test: (lines typed, screen rows from row 3 (after the banner) to the last
# non-blank one, extra check on the model state or None)
TESTS = {
    "arithmetic": (
        ["A=5", "B=A*3-2", "PRINT A;B;A/2;A MOD 3;-A", "CONTADOR=10", "CONTADOR=CONTADOR+1",
         "PRINT CONTADOR", "PRINT 3>2;2>3;5 AND 3;5 OR 2;NOT 0;&H1F;&O17",
         "PRINT 7/-2;-7 MOD 3;32767+1"],
        ["A=5", "READY.", "B=A*3-2", "READY.", "PRINT A;B;A/2;A MOD 3;-A",
         " 5  13  2  2 -5", "READY.", "CONTADOR=10", "READY.", "CONTADOR=CONTADOR+1",
         "READY.", "PRINT CONTADOR", " 11", "READY.",
         "PRINT 3>2;2>3;5 AND 3;5 OR 2;NOT 0;&H1F;", "&O17",
         "-1  0  1  7 -1  31  15", "READY.", "PRINT 7/-2;-7 MOD 3;32767+1", "-3 -1",
         "?OVERFLOW", "READY."], None),
    "print": (
        ["PRINT 1+2*3, -7", "? \"HOLA\";\"QUE TAL\"", "PRINT 1;:PRINT 2,\"X\";TAB(25);\"T\";SPC(3);\"S\""],
        ["PRINT 1+2*3, -7", " 7        -7", "READY.", "? \"HOLA\";\"QUE TAL\"", "HOLAQUE TAL",
         "READY.", "PRINT 1;:PRINT 2,\"X\";TAB(25);\"T\";SPC(3);", "\"S\"",
         " 1  2     X              T   S", "READY."], None),
    "control": (
        ["10 GOSUB 100", "20 IF X=1 THEN PRINT \"SI\" ELSE PRINT \"NO\"",
         "30 X=X+1: IF X<3 GOTO 20", "40 ON 2 GOSUB 100,110:END", "100 PRINT \"SUB\";:RETURN",
         "110 FOR I=3 TO 1 STEP -1:FOR J=1 TO 2:PRINT I*10+J;:NEXT:NEXT:RETURN", "RUN"],
        ["10 GOSUB 100", "20 IF X=1 THEN PRINT \"SI\" ELSE PRINT \"NO", "\"",
         "30 X=X+1: IF X<3 GOTO 20", "40 ON 2 GOSUB 100,110:END", "100 PRINT \"SUB\";:RETURN",
         "110 FOR I=3 TO 1 STEP -1:FOR J=1 TO 2:PR", "INT I*10+J;:NEXT:NEXT:RETURN", "RUN",
         "SUBNO", "SI", "NO", " 31  32  21  22  11  12", "READY."], None),
    "strings": (
        ["A$=\"HOLA\"", "B$=A$+\" MUNDO\"", "PRINT B$;LEN(B$)",
         "PRINT LEFT$(B$,3);\"|\";RIGHT$(B$,5);\"|\";MID$(B$,6,3);\"|\";MID$(B$,9)",
         "PRINT CHR$(65);ASC(\"Z\");STR$(-12);\"|\";VAL(\"123\")+1;HEX$(255);\" \";OCT$(8)",
         "PRINT \"AB\"<\"AC\";\"B\"=\"B\";\"X\">\"XA\";\"ñ\""],
        ["A$=\"HOLA\"", "READY.", "B$=A$+\" MUNDO\"", "READY.", "PRINT B$;LEN(B$)",
         "HOLA MUNDO 10", "READY.", "PRINT LEFT$(B$,3);\"|\";RIGHT$(B$,5);\"|\";M",
         "ID$(B$,6,3);\"|\";MID$(B$,9)", "HOL|MUNDO|MUN|DO", "READY.",
         "PRINT CHR$(65);ASC(\"Z\");STR$(-12);\"|\";VA", "L(\"123\")+1;HEX$(255);\" \";OCT$(8)",
         "A 90 -12| 124 FF 10", "READY.", "PRINT \"AB\"<\"AC\";\"B\"=\"B\";\"X\">\"XA\";\"ñ\"",
         "-1 -1  0 ñ", "READY."], None),
    "arrays": (
        ["DIM A(5)", "FOR I=0 TO 5:A(I)=I*I:NEXT", "PRINT A(3);A(5)", "DIM M(2,3)", "M(1,2)=7",
         "PRINT M(1,2);M(0,0)", "N$(3)=\"TRES\"", "PRINT N$(3);N$(2);\".\"", "PRINT A(6)",
         "DIM A(2)"],
        ["DIM A(5)", "READY.", "FOR I=0 TO 5:A(I)=I*I:NEXT", "READY.", "PRINT A(3);A(5)",
         " 9  25", "READY.", "DIM M(2,3)", "READY.", "M(1,2)=7", "READY.", "PRINT M(1,2);M(0,0)",
         " 7  0", "READY.", "N$(3)=\"TRES\"", "READY.", "PRINT N$(3);N$(2);\".\"", "TRES.",
         "READY.", "PRINT A(6)", "?BAD SUBSCRIPT", "READY.", "DIM A(2)",
         "?REDIM'D ARRAY", "READY."], None),
    "data": (
        ["10 DATA 1,2,\"TRES\",CUATRO", "20 READ A,B,C$,D$", "30 PRINT A+B;C$;D$", "40 RESTORE",
         "50 READ X", "60 PRINT X", "70 READ Y,Z,W", "RUN"],
        ["10 DATA 1,2,\"TRES\",CUATRO", "20 READ A,B,C$,D$", "30 PRINT A+B;C$;D$", "40 RESTORE",
         "50 READ X", "60 PRINT X", "70 READ Y,Z,W", "RUN", " 3 TRESCUATRO", " 1",
         "?SYNTAX ERROR IN 10", "READY."], None),
    "input": (
        ["10 INPUT \"NOMBRE\";N$", "20 INPUT A,B", "30 PRINT N$;A+B", "RUN", "PEPE", "1,X", "3,4"],
        ["10 INPUT \"NOMBRE\";N$", "20 INPUT A,B", "30 PRINT N$;A+B", "RUN", "NOMBRE? PEPE",
         "? 1,X", "?REDO FROM START", "? 3,4", "PEPE 7", "READY."], None),
    "lines": (
        ["10 REM PRUEBA", "20 PRINT \"A\"", "30 PRINT \"B\"", "20 PRINT \"AA\"", "40 PRINT 4",
         "40", "LIST 20-30", "LIST -10", "NEW", "LIST"],
        ["10 REM PRUEBA", "20 PRINT \"A\"", "30 PRINT \"B\"", "20 PRINT \"AA\"", "40 PRINT 4", "40",
         "LIST 20-30", "20 PRINT \"AA\"", "30 PRINT \"B\"", "READY.", "LIST -10", "10 REM PRUEBA",
         "READY.", "NEW", "READY.", "LIST", "READY."], None),
    "errors": (
        ["10 X=5", "20 Y=X/0", "RUN", "10 PRINT \"HOLA", "20 PRINT 1+", "RUN", "GOTO 99"],
        ["10 X=5", "20 Y=X/0", "RUN", "?DIVISION BY ZERO IN 20", "READY.", "10 PRINT \"HOLA",
         "20 PRINT 1+", "RUN", "HOLA", "?SYNTAX ERROR IN 20", "READY.", "GOTO 99",
         "?UNDEFINED LINE", "READY."], None),
    "errors2": (
        ["RETURN", "NEXT", "PRINT \"A\"+1", "X$=5", "PRINT HOLAQUELARGONOMBRE", "CONT",
         "PRINT 1:X"],
        ["RETURN", "?RETURN WITHOUT GOSUB", "READY.", "NEXT", "?NEXT WITHOUT FOR", "READY.",
         "PRINT \"A\"+1", "?TYPE MISMATCH", "READY.", "X$=5", "?TYPE MISMATCH", "READY.",
         "PRINT HOLAQUELARGONOMBRE", "?NAME TOO LONG", "READY.", "CONT",
         "?CAN'T CONTINUE", "READY.", "PRINT 1:X", " 1", "?SYNTAX ERROR", "READY."],
        None),
    "garbage": (
        ["5 C$=\"FIJA\"+STR$(7):D$(2)=C$+C$", "10 DIM B$(9):FOR I=1 TO 600",
         "20 A$=STR$(I)+\"ABCDEFGHIJKLMNOPQRSTUVWXYZ\"",
         "30 B$(I MOD 10)=A$+A$+A$:NEXT", "40 PRINT LEN(B$(0));LEFT$(B$(0),8);B$(9)=B$(9)",
         "50 PRINT MID$(B$(9),32,9);C$;D$(2)", "RUN"],
        ["5 C$=\"FIJA\"+STR$(7):D$(2)=C$+C$", "10 DIM B$(9):FOR I=1 TO 600",
         "20 A$=STR$(I)+\"ABCDEFGHIJKLMNOPQRSTUVWXY",
         "Z\"", "30 B$(I MOD 10)=A$+A$+A$:NEXT", "40 PRINT LEN(B$(0));LEFT$(B$(0),8);B$(9)",
         "=B$(9)", "50 PRINT MID$(B$(9),32,9);C$;D$(2)", "RUN", " 90  600ABCD-1",
         "599ABCDEFFIJA 7FIJA 7FIJA 7", "READY."],
        None),
    "break": (
        ["10 I=I+1:GOTO 10", "RUN<ESC>", "PRINT I>100:J=I", "CONT<ESC>", "PRINT I>J"],
        ["10 I=I+1:GOTO 10", "RUN", "BREAK IN 10", "READY.", "PRINT I>100:J=I", "-1", "READY.",
         "CONT", "BREAK IN 10", "READY.", "PRINT I>J", "-1", "READY."], None),
    "screen": (
        ["COLOR 14,4", "PRINT \"X\"", "LOCATE 20,10:PRINT \"Y\";:POKE 49152,65:DOKE 49154,-2",
         "PRINT PEEK(49152);DEEK(49154);PEEK(49155)", "SOUND 440,10,2",
         "CHAR 192,1,2,3,4,5,6,7,8", "PRINT HEX$(TIME>0)", "KEYB \"US\""],
        None, lambda s: check_screen(s)),
    "plot": (
        # The points are below the rows the typed lines and their answers use.
        ["COLOR 7,1", "CLS", "PLOT 0,60:PLOT 1,62", "PLOT 79,89,14",
         "PLOT 2,63:UNPLOT 2,63", "A=POINT(0,60)+2*POINT(1,62)",
         "B=POINT(1,60)+2*POINT(2,63)", "PRINT A;B;POINT(79,89)", "PLOT 80,0"],
        None, lambda s: check_plot(s)),
    # T150 L8: 12 frames a note. MF waits for the end of the music.
    "play": (
        ["PLAY \"T150L8V12O3AMSB-MLN1RC\":PRINT PLAY(0)", "PLAY \"MF\"",
         "PRINT PLAY(0)", "PLAY \"MBO7\""],
        None, lambda s: check_play(s)),
    # RAM: disk (two files, KILL moves B down) and BANK.
    "ramdisk": (
        ["10 PRINT 1", "SAVE \"RAM:A\"", "20 PRINT 2", "SAVE \"ram:B\"", "DIR \"RAM:\""],
        None, lambda s: check_ramdisk(s)),
    # DIM BANK: 301 x 301 integers (177 KB) in the extra memory; DIM with a
    # variable size and a string array (DIM used to lose the name and the type).
    "bigarray": (
        ["10 DIM BANK A(300,300)", "20 A(299,300)=-7:A(0,1)=5", "30 INPUT A(5,5)",
         "40 READ A(6,6)", "50 PRINT A(299,300);A(0,1);A(1,0);A(5,5)+A(6,6)",
         "60 PRINT FRE(-1)", "70 DATA 99", "RUN", "42"],
        None, lambda s: check_bigarray(s)),
    "files": (
        ["10 PRINT \"HELLO\"", "20 FOR I=1 TO 3:PRINT I;:NEXT", "SAVE \"TEST\"", "NEW", "LIST",
         "LOAD \"test\"", "LIST", "RUN"],
        ["10 PRINT \"HELLO\"", "20 FOR I=1 TO 3:PRINT I;:NEXT", "SAVE \"TEST\"", "READY.", "NEW",
         "READY.", "LIST", "READY.", "LOAD \"test\"", "READY.", "LIST", "10 PRINT \"HELLO\"",
         "20 FOR I=1 TO 3:PRINT I;:NEXT", "READY.", "RUN", "HELLO", " 1  2  3", "READY."],
        None),
    "files2": (
        ["10 PRINT \"HELLO\"", "20 FOR I=1 TO 3:PRINT I;:NEXT", "SAVE \"TEST\"", "SAVE \"TEST\"",
         "SAVE \"OTHER\"", "DIR", "KILL \"OTHER\"", "LOAD \"OTHER\"", "SAVE \"\""],
        ["10 PRINT \"HELLO\"", "20 FOR I=1 TO 3:PRINT I;:NEXT", "SAVE \"TEST\"", "READY.",
         "SAVE \"TEST\"", "READY.", "SAVE \"OTHER\"", "READY.", "DIR", "\"TEST\"              47",
         "\"OTHER\"             47", "206 SLOTS FREE", "READY.", "KILL \"OTHER\"", "READY.",
         "LOAD \"OTHER\"", "?FILE NOT FOUND", "READY.", "SAVE \"\"", "?ILLEGAL QUANTITY", "READY."],
        None),
    "sdfiles": (
        ["10 PRINT \"HELLO\"", "SAVE \"SD:CARD\"", "SAVE \"sd:card2\"", "NEW", "LOAD \"SD:CARD\"",
         "LIST", "DIR \"SD:\"", "KILL \"SD:CARD\"", "DIR \"SD:\"", "LOAD \"CARD2\""],
        ["10 PRINT \"HELLO\"", "SAVE \"SD:CARD\"", "READY.", "SAVE \"sd:card2\"", "READY.", "NEW",
         "READY.", "LOAD \"SD:CARD\"", "READY.", "LIST", "10 PRINT \"HELLO\"", "READY.",
         "DIR \"SD:\"", "\"CARD\"              17", "\"CARD2\"             17", "126 SLOTS FREE",
         "READY.", "KILL \"SD:CARD\"", "READY.", "DIR \"SD:\"", "\"CARD2\"             17",
         "127 SLOTS FREE", "READY.", "LOAD \"CARD2\"", "?FILE NOT FOUND", "READY."],
        None),
    "bigfile": ([], None, lambda s: check_bigfile(s)),
    "datafile": ([], None, lambda s: check_datafile(s)),
}


def run_test(name, verbose=False):
    lines, expected, extra = TESTS[name]
    s = Session()
    s.lines(*lines)
    f = s.rows()
    if verbose:
        for i, r in enumerate(f):
            if r:
                print(f"{i:2} {r}")
    if expected is None:
        return extra(s)
    got = f[3:]
    while got and not got[-1]:
        got.pop()
    ok = got == expected and f[2] == "READY."
    if not ok:
        print(f"FAIL: basic {name}:")
        for k in range(max(len(got), len(expected))):
            a = got[k] if k < len(got) else None
            b = expected[k] if k < len(expected) else None
            if a != b:
                print(f"   row {k + 3}: {a!r}, expected {b!r}")
    if ok and extra:
        ok = extra(s)
    return ok


def check_screen(s):
    """COLOR, LOCATE, POKE/PEEK/DEEK, SOUND, CHAR and KEYB, on the model state."""
    p = s.m.screen()
    f = s.rows()
    errors = []
    x = [(r, c) for r in range(30) for c in range(40) if p[r][c] & 0xFF == ord("X")]
    if not x or p[x[0][0]][x[0][1]] >> 8 != 0x4E:
        errors.append(f"color of the X: {x}")
    y = [(r, c) for r in range(30) for c in range(40) if p[r][c] == 0x4E00 | ord("Y")]
    if not any(c == 10 for _, c in y):  # the screen has scrolled: the column is kept
        errors.append(f"LOCATE 20,10: {y}")
    if " 65 -2  255" not in f:
        errors.append("PEEK/DEEK: " + repr([r for r in f if "65" in r]))
    snd = [(frq, vol) for _, frq, vol in s.m.sounds]
    if (3550, 10) not in snd or snd[-1][1] != 0:
        errors.append(f"SOUND: {snd}")
    if list(s.m.uram[:8]) != [1, 2, 3, 4, 5, 6, 7, 8] or not s.m.uch:
        errors.append(f"CHAR: {list(s.m.uram[:8])}, UCH={s.m.uch}")
    if s.m.mem[s.sym["KB_LAYOUT"]] != 1:
        errors.append("KEYB \"US\"")
    if "FFFF" not in f:
        errors.append("TIME")
    for e in errors:
        print(f"FAIL: basic screen: {e}")
    return not errors


def check_plot(s):
    """PLOT, UNPLOT and POINT on the 80 x 90 sextant points."""
    p = s.m.screen()
    f = s.rows()
    errors = []
    if p[20][0] != 0x17E1:              # bits 0 (0,60) and 5 (1,62); COLOR 7,1
        errors.append(f"cell 20,0: {p[20][0]:04X}, expected 17E1")
    if p[29][39] != 0x1EE0:             # bit 5 (79,89), ink 14 on background 1
        errors.append(f"cell 29,39: {p[29][39]:04X}, expected 1EE0")
    if p[21][1] & 0xFF != 0xC0:         # (2,63): plotted and unplotted
        errors.append(f"cell 21,1: {p[21][1]:04X}, expected C0")
    if " 3  0  1" not in f:
        errors.append("POINT: " + repr([r for r in f if r.strip()]))
    if "?ILLEGAL QUANTITY" not in f:
        errors.append("PLOT 80,0 must be out of range")
    for e in errors:
        print(f"FAIL: basic plot: {e}")
    return not errors


def check_ramdisk(s):
    """RAM: SAVE, DIR, KILL (compacting), LOAD, the disk after a reboot and a full disk;
    BANK on the physical memory."""
    errors = []
    first = s.after("DIR")[1:4]
    if first != ['"A"                 11', '"B"                 22', "190 KB FREE"]:
        errors.append(f"DIR before KILL: {first}")
    s.lines('KILL "RAM:A"', 'DIR "RAM:"')
    if s.after("DIR")[1:3] != ['"B"                 22', "191 KB FREE"]:
        errors.append(f"DIR after KILL: {s.after('DIR')}")
    if s.m.xmem[0o160000 + 4] != ord("B"):
        errors.append("B is not at block 0 after KILL")
    s.lines('LOAD "RAM:A"', 'LOAD "RAM:B"', "LIST")
    if s.after("LOAD")[-4:] != ["LIST", "10 PRINT 1", "20 PRINT 2", "READY."] or             "?FILE NOT FOUND" not in s.rows():
        errors.append(f"LOAD: {s.after('LOAD')}")
    s.lines("CLS", "BANK 3", "POKE 5,123", "PRINT PEEK(5);DEEK(4)", "PRINT DEEK(5)", "BANK",
            "PRINT PEEK(5)")
    f = s.rows()
    if " 123  31488" not in f or s.m.xmem[3 * 65536 + 5] != 123:
        errors.append("BANK 3: POKE, PEEK, DEEK")
    if "?BUS ERROR" not in f:
        errors.append("DEEK of an odd address in a BANK")
    if s.after("PRINT PEEK(5)")[1:2] != [f" {s.m.mem[5]}"]:
        errors.append(f"BANK alone: {s.after('PRINT PEEK(5)')}")
    s2 = Session(media=s.media())               # reboot: the disk is kept
    s2.lines('DIR "RAM:"')
    if s2.after("DIR")[1:3] != ['"B"                 22', "191 KB FREE"]:
        errors.append(f"after a reboot: {s2.after('DIR')}")
    s2.lines('10 PRINT 3')                      # (a program line frees the big arrays)
    top = s2.sym["RD_TOP"]                      # only 3 blocks: B and a header
    s2.m.mem[top], s2.m.mem[top + 1] = 3, 0
    s2.lines('SAVE "RAM:C"', 'DIR "RAM:"')
    if s2.after("SAVE")[1:2] != ["?DISK FULL"] or s2.after("DIR")[1:3] != [
            '"B"                 22', "0 KB FREE"]:
        errors.append(f"disk full: {s2.after('SAVE')}")
    s.m.xmem[0o160000 + 20] = 0xFF              # a length that cannot be: not ours
    s.m.xmem[0o160000 + 21] = 0xFF
    s3 = Session(media=s.media())
    s3.lines('DIR "RAM:"')
    if s3.after("DIR")[1:2] != ["192 KB FREE"]:
        errors.append(f"a broken chain: {s3.after('DIR')}")
    for e in errors:
        print(f"FAIL: basic ramdisk: {e}")
    return not errors


def check_bigarray(s):
    """DIM BANK: elements in the extra memory, INPUT and READ into them, errors."""
    f = s.rows()
    errors = []
    if "-7  5  0  141" not in f:
        errors.append("the elements: " + repr([r for r in f if r.strip()]))
    if " 15" not in f:                          # 384 - 354 blocks
        errors.append("FRE(-1)")
    a = 0o160000 + 30 * 512 + (299 * 301 + 300) * 2
    if s.m.xmem[a] | s.m.xmem[a + 1] << 8 != 0xFFF9:
        errors.append("A(299,300) is not in the extra memory")
    s.lines("CLS", "FOR A(1,1)=1 TO 2", "DIM BANK B$(2)", "DIM BANK C(300,300)", "A(301,0)=1",
            'N=20:DIM D(N),E$(N):D(20)=3:E$(20)="S":PRINT D(20);E$(20)')
    f = s.rows()
    after = s.after("FOR")
    want = ["FOR A(1,1)=1 TO 2", "?TYPE MISMATCH", "READY.", "DIM BANK B$(2)",
            "?TYPE MISMATCH", "READY.", "DIM BANK C(300,300)", "?OUT OF MEMORY", "READY.",
            "A(301,0)=1", "?BAD SUBSCRIPT", "READY."]
    if after[:len(want)] != want:
        errors.append(f"errors: {after}")
    if " 3 S" not in f:
        errors.append("DIM D(N), E$(N)")
    for e in errors:
        print(f"FAIL: basic bigarray: {e}")
    return not errors


def check_play(s):
    """PLAY: notes, lengths and articulation, from the sound register log."""
    f = s.rows()
    errors = []
    frame = s.m.FRAME
    notes = []                          # (frame, FRQ, VOL) at each volume change
    frq = 0
    for st, fr, vol in s.m.sounds:
        if fr != frq:
            frq = fr
            continue
        notes.append((round(st / frame), frq, vol))
    got = [(fr if vol else 0, vol, b[0] - a[0])
           for a, b in zip(notes, notes[1:]) for _, fr, vol in [a]]
    want = [(3550, 12, 11), (0, 0, 1),          # A (MN: 7/8), the silence
            (3351, 12, 9), (0, 0, 3),           # B flat (MS: 3/4)
            (47777, 12, 12), (0, 0, 12),        # N1 (ML), the rest
            (5971, 12, 12)]                     # C (ML)
    at = [i for i in range(len(got)) if got[i:i + len(want)] == want]
    if not at or any(vol for _, vol, _ in got[at[0] + len(want):]):
        errors.append(f"notes: {got}")
    if " 7" not in f or " 0" not in f:
        errors.append("PLAY(0): " + repr([r for r in f if r.strip()]))
    if "?ILLEGAL QUANTITY" not in f:
        errors.append("PLAY \"O7\" must be out of range")
    for e in errors:
        print(f"FAIL: basic play: {e}")
    return not errors


def program_image(s):
    """The tokenized program, from txtbeg to its end marker."""
    a, b = s.sym["TXTBEG"], s.m.mem[s.sym["TXTEND"]] | (s.m.mem[s.sym["TXTEND"] + 1] << 8)
    return bytes(s.m.mem[a:b + 2])


def check_bigfile(s):
    """A program of several KB (it crosses flash pages and SD blocks) on both
    devices: after LOAD (and after a reboot keeping the media) the tokenized
    program is identical; a corrupted byte gives BAD FILE; no card, DEVICE ERROR."""
    errors = []
    prog = [f"{n} REM LINE {n} " + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"[:(n * 7) % 37]
            for n in range(10, 1600, 10)]
    s.lines(*prog)
    want = program_image(s)
    s.lines("SAVE \"BIG\"", "SAVE \"SD:BIG\"", "NEW", "LOAD \"BIG\"")
    if program_image(s) != want:
        errors.append("flash: the loaded program differs")
    s.lines("NEW", "LOAD \"SD:BIG\"")
    if program_image(s) != want:
        errors.append("SD: the loaded program differs")
    s2 = Session(media=s.media())               # reboot, keeping flash and card
    s2.lines("LOAD \"BIG\"")
    if program_image(s2) != want:
        errors.append("flash, after a reboot: the loaded program differs")
    flash = s2.m.flash.mem                       # slot 0 of the flash: corrupt a text byte
    flash[0x300000 + 512 + 100] ^= 0x01
    s2.lines("LOAD \"BIG\"")
    if "?BAD FILE" not in s2.rows():
        errors.append("corrupted file: no ?BAD FILE")
    s2.m.sd.present = False
    s2.lines("DIR \"SD:\"")
    if "?DEVICE ERROR" not in s2.rows():
        errors.append("no card: no ?DEVICE ERROR")
    if s.m.flash.errors or s.m.sd.errors:
        errors.append(f"device errors: {s.m.flash.errors} {s.m.sd.errors}")
    for e in errors:
        print(f"FAIL: basic bigfile: {e}")
    return not errors


def check_datafile(s):
    """A data file ("uPD1", as a converted program or sdcard.py --data leave it) on
    the card: DIR marks it, LOAD refuses it (BAD FILE), SAVE with its name replaces
    it with a program, KILL deletes it."""
    errors = []
    data = bytes([1, 2, 255, 0, 65, 66, 67])
    hdr = bytearray(512)
    hdr[0:4] = b"uPD1"
    hdr[4:9] = b"LEVEL"
    hdr[20:22] = len(data).to_bytes(2, "little")
    hdr[22:24] = (sum(data) & 0xFFFF).to_bytes(2, "little")
    hdr[24:28] = bytes([0x00, 0x19, 0x04, 0x19])
    s.m.sd.data[5 * 128] = bytes(hdr)
    s.m.sd.data[5 * 128 + 1] = data.ljust(512, b"\0")
    s.lines("DIR \"SD:\"", "LOAD \"SD:LEVEL\"")
    rows = s.rows()
    if "\"LEVEL\"".ljust(20) + "7 DATA" not in rows:
        errors.append(f"DIR does not mark the data file: {rows}")
    if "?BAD FILE" not in rows:
        errors.append("LOAD of a data file: no ?BAD FILE")
    s.lines("10 PRINT 1", "SAVE \"SD:LEVEL\"", "DIR \"SD:\"")
    if "\"LEVEL\"".ljust(20) + "11" not in s.rows() or s.m.sd.data[5 * 128][:4] != b"uPB1":
        errors.append("SAVE over the data file: not a program in its slot")
    s.m.sd.data[5 * 128] = bytes(hdr)
    s.lines("CLS", "KILL \"SD:LEVEL\"", "DIR \"SD:\"")
    if "128 SLOTS FREE" not in s.rows():
        errors.append(f"KILL of the data file: {s.rows()}")
    for e in errors:
        print(f"FAIL: basic datafile: {e}")
    return not errors


def check():
    ok = True
    for n in TESTS:
        ok &= run_test(n)
    if ok:
        print(f"PASS: BASIC ({len(TESTS)} tests)")
    return ok


if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[1] == "-v":
        sys.exit(0 if run_test(sys.argv[2], True) else 1)
    sys.exit(0 if check() else 1)
