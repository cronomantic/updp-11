"""PDP-11 assembler: a MACRO-11 subset (docs/programming.md §4).

It assembles the tests, the monitor ROM and the Xyloni firmware.

Syntax
  ; comment
  label:      instr  operands
  name = expression           symbol
  .= expression               origin (also ". = expression")
  .word e1, e2, ...           words
  .byte e1, e2, ...           bytes
  .ascii /text/<n>/more/      text (any delimiter, as in MACRO-11), <n> a byte
  .asciz /text/               zero-terminated text
  .blkw n, .blkb n            n zero words or bytes
  .even                       align to a word
  .include "file"             include another source (looked up next to the
                              including file, in the given directories and in
                              sw/include, where updp11_soc.mac, the SoC map, lives)
  .end [expression]           end of program; the expression is the entry
                              address (as in MACRO-11). Anything after it is ignored.
  .macro name a, b=default ... .endm      macros (parameters by name; an
                              apostrophe next to one joins it: x'a)
  .mexit                      leave the macro being expanded
  .rept n ... .endr           repeat
  .irp x, <a, b, c> ... .endr     once for each item; .irpc x, <abc>: each character
  .if cond args ... [.iff | .ift | .iftf] ... .endc     conditional assembly:
                              eq ne gt lt ge le (an expression against 0),
                              df ndf (a symbol), b nb (blank or not), idn dif (two
                              arguments the same or not)
  .iif cond args, statement   immediate conditional
  .error text                 an error (under .if or .iif: a check of the program)

Numbers: octal by default (as at DEC), decimal with a trailing point (10.),
hexadecimal with a 0x prefix (0xFF00), character with an apostrophe ('A), two
characters with a quote ("AB: A in the low byte, as in MACRO-11).
Expressions with + - * / & (and) ! (or) between terms (numbers, characters,
symbols and "." = current address), left to right with no precedence, as in
MACRO-11: 2+3*4 = 20; <> group: 2+<3*4> = 14.

Local labels, as in MACRO-11: n$ (1$, 2$...) is valid only between two normal
labels; they can be reused in each stretch. Each expansion of a macro, .rept or
.irp has its own.

Long jumps: jbr, jeq, jne... (a J in place of the B of every branch) are a
branch when the target is within reach, and otherwise the opposite branch over
a JMP (6 bytes; jbr, a 4-byte JMP). The assembler repeats its passes until the
sizes settle.

Operands: R0..R7, SP, PC, (R), (R)+, @(R)+, -(R), @-(R), X(R), @X(R),
#e, @#e, e (PC-relative), @e (PC-relative deferred).

As a module:  words, symbols = assemble(text)   # words: {address: word}
              a = Assembler(); words, symbols = a.run(text); a.entry  # entry or None
              a.run(text, path)   # source path, for relative .include
              a.listing()         # the listing, after run
Errors: AsmError, with every error of the program (one per line).
Command line: python tools/asm11.py source.s [-l source.lst] [-I dir]
              (without -l, lists address: word)
"""
import argparse
import os
import re
import sys

INCLUDE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sw", "include")

REGS = {f"R{i}": i for i in range(8)}
REGS.update({"SP": 6, "PC": 7})

DOUBLE = {"MOV": 0o01, "CMP": 0o02, "BIT": 0o03, "BIC": 0o04, "BIS": 0o05, "ADD": 0o06,
          "SUB": 0o16, "MOVB": 0o11, "CMPB": 0o12, "BITB": 0o13, "BICB": 0o14, "BISB": 0o15}
SINGLE = {"CLR": 0o0050, "COM": 0o0051, "INC": 0o0052, "DEC": 0o0053, "NEG": 0o0054,
          "ADC": 0o0055, "SBC": 0o0056, "TST": 0o0057, "ROR": 0o0060, "ROL": 0o0061,
          "ASR": 0o0062, "ASL": 0o0063, "SWAB": 0o0003, "SXT": 0o0067,
          "MTPS": 0o1064, "MFPS": 0o1067, "JMP": 0o0001}
for _n in ("CLR", "COM", "INC", "DEC", "NEG", "ADC", "SBC", "TST", "ROR", "ROL", "ASR", "ASL"):
    SINGLE[_n + "B"] = SINGLE[_n] | 0o1000
EIS = {"MUL": 0, "DIV": 1, "ASH": 2, "ASHC": 3}

BRANCH = {"BR": 0o000400, "BNE": 0o001000, "BEQ": 0o001400, "BGE": 0o002000, "BLT": 0o002400,
          "BGT": 0o003000, "BLE": 0o003400, "BPL": 0o100000, "BMI": 0o100400, "BHI": 0o101000,
          "BLOS": 0o101400, "BVC": 0o102000, "BVS": 0o102400, "BCC": 0o103000, "BHIS": 0o103000,
          "BCS": 0o103400, "BLO": 0o103400}
OPPOSITE = {"BNE": "BEQ", "BGE": "BLT", "BGT": "BLE", "BPL": "BMI", "BHI": "BLOS",
            "BVC": "BVS", "BCC": "BCS", "BHIS": "BLO"}
OPPOSITE.update({v: k for k, v in list(OPPOSITE.items())})
JUMPS = {"JBR": "BR"}
JUMPS.update({"J" + b[1:]: b for b in OPPOSITE})
NOOP = {"HALT": 0, "WAIT": 1, "RTI": 2, "BPT": 3, "IOT": 4, "RESET": 5, "RTT": 6,
        "NOP": 0o240, "CLC": 0o241, "CLV": 0o242, "CLZ": 0o244, "CLN": 0o250, "CCC": 0o257,
        "SEC": 0o261, "SEV": 0o262, "SEZ": 0o264, "SEN": 0o270, "SCC": 0o277}
JMP_REL = 0o000167                  # JMP with a PC-relative operand
INSTRUCTIONS = (set(DOUBLE) | set(SINGLE) | set(EIS) | set(BRANCH) | set(JUMPS) | set(NOOP)
                | {"SOB", "JSR", "XOR", "RTS", "MARK", "SPL", "EMT", "TRAP"})

NAME = r"[A-Za-z_$][A-Za-z0-9_$.]*"
LABEL = rf"(?:{NAME}|[0-9]+\$)\s*:\s*"
MAX_ERRORS = 50
MAX_PASSES = 30
MAX_DEPTH = 50                      # nested expansions
MAX_EXPANSIONS = 100000             # expansions in a pass (a macro that calls itself
                                    # twice would otherwise go on 2^50 times)


class AsmError(Exception):
    pass


class _MacroExit(Exception):
    pass


def _literals(text):
    """'c and "cc -> their codes in decimal (up to the comment, which is dropped)."""
    out = []
    i = 0
    while i < len(text):
        ch = text[i]
        if ch == "'" and i + 1 < len(text):
            out.append(f"{ord(text[i + 1])}.")
            i += 2
            continue
        if ch == '"' and i + 2 < len(text):
            out.append(f"{ord(text[i + 1]) | ord(text[i + 2]) << 8}.")
            i += 3
            continue
        if ch == ";":
            break
        out.append(ch)
        i += 1
    return "".join(out)


def strip_comment(raw):
    """Strip the comment (;...) keeping the text of .ascii/.asciz; replace 'c and
    "cc with their codes."""
    if re.match(r"\s*\.include\b", raw, re.I):
        return raw.split(";", 1)[0]
    m = re.match(rf"(\s*(?:{LABEL})*)(\.ASCI[IZ])\b", raw, re.I)
    if not m:
        return _literals(raw)
    out = [m.group(0)]
    t = raw[m.end():]
    i = 0
    while i < len(t):                       # <n> and delimited texts, up to a ;
        ch = t[i]
        if ch.isspace():
            out.append(ch)
            i += 1
        elif ch == ";":
            break
        elif ch == "<":
            j = t.find(">", i)
            if j < 0:
                out.append(t[i:])
                break
            out.append("<" + _literals(t[i + 1:j]) + ">")
            i = j + 1
        else:
            j = t.find(ch, i + 1)
            if j < 0:
                out.append(t[i:])
                break
            out.append(t[i:j + 1])
            i = j + 1
    return "".join(out)


def parse_number(tok):
    if re.fullmatch(r"0[xX][0-9a-fA-F]+", tok):
        return int(tok, 16)
    if re.fullmatch(r"[0-9]+\.", tok):
        return int(tok[:-1], 10)
    if re.fullmatch(r"[0-7]+", tok):
        return int(tok, 8)
    raise AsmError(f"invalid number: {tok}")


def split_args(s):
    """Arguments separated by commas, outside <>; <...> around one is removed."""
    args, depth, cur = [], 0, []
    for ch in s:
        if ch == "<":
            depth += 1
        elif ch == ">":
            depth -= 1
        if ch == "," and depth == 0:
            args.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    args.append("".join(cur))
    out = []
    for a in args:
        a = a.strip()
        if a.startswith("<") and a.endswith(">") and _matched(a):
            a = a[1:-1]
        out.append(a)
    return out


def _matched(a):
    """True if the < at the start closes at the very end."""
    depth = 0
    for i, ch in enumerate(a):
        depth += ch == "<"
        depth -= ch == ">"
        if depth == 0:
            return i == len(a) - 1
    return False


class Assembler:
    def __init__(self, include_dirs=()):
        self.include_dirs = list(include_dirs) + [INCLUDE_DIR]
        self.sym = {}
        self.locals = {}                # local labels: "n$@scope" -> value
        self.all_labels = set()         # normal labels (of every pass)
        self.macros = {}
        self.jlong = {}                 # Jxx number -> needs the long form
        self.bytes = {}
        self.entry = None           # .end address, if any
        self.pc = 0
        self.final = False
        self.lst = []
        self.cur = None                 # code of the listing line being assembled
        self.undef = False              # an expression used a symbol not yet defined
        self.scope, self.block = "", 0

    # -------------------------------------------------------------- expressions
    def expr(self, s):
        s = s.strip()
        if not s:
            raise AsmError("empty expression")
        toks = re.findall(r"'.|0[xX][0-9a-fA-F]+|[0-9]+\$|[0-9]+\.?|[A-Za-z_$.][A-Za-z0-9_$.]*"
                          r"|[-+*/&!<>]|\s+", s)
        if "".join(toks) != s:
            raise AsmError(f"invalid expression: {s}")
        toks = [t for t in toks if not t.isspace() or t.startswith("'")]
        if not toks:
            raise AsmError(f"invalid expression: {s}")
        v, i = self._expr(toks, 0, s)
        if i != len(toks):
            raise AsmError(f"invalid expression: {s}")
        return v & 0xFFFF

    def _expr(self, toks, i, s):
        """Left to right with no precedence, as in MACRO-11, up to a > or the end."""
        total, op, neg, expect_term = 0, "+", False, True
        while i < len(toks):
            t = toks[i]
            if t == ">":
                break
            i += 1
            if t in ("+", "-", "*", "/", "&", "!"):
                if expect_term:
                    if t == "-":
                        neg = not neg
                    elif t != "+":
                        raise AsmError(f"invalid expression: {s}")
                else:
                    op, expect_term = t, True
                continue
            if not expect_term:
                raise AsmError(f"invalid expression: {s}")
            if t == "<":
                v, i = self._expr(toks, i, s)
                if i >= len(toks) or toks[i] != ">":
                    raise AsmError(f"unbalanced <>: {s}")
                i += 1
            else:
                v = self.term(t)
            if neg:
                v = -v
            if op == "+":
                total += v
            elif op == "-":
                total -= v
            elif op == "*":
                total *= v
            elif op == "/":
                if v & 0xFFFF == 0:
                    if self.final:
                        raise AsmError("division by zero")
                    total = 0
                else:
                    total = int((total & 0xFFFF) / (v & 0xFFFF))
            elif op == "&":
                total &= v
            else:
                total |= v
            total &= 0xFFFF
            neg, expect_term = False, False
        if expect_term:
            raise AsmError(f"invalid expression: {s}")
        return total, i

    def term(self, t):
        if t.startswith("'"):
            return ord(t[1])
        if t == ".":
            return self.pc
        if t.endswith("$") and t[0].isdigit():
            return self.local_value(t)
        if re.match(r"[0-9]", t):
            return parse_number(t)
        if t.upper() in self.sym:
            return self.sym[t.upper()]
        if self.final:
            raise AsmError(f"undefined symbol: {t}")
        self.undef = True
        return 0

    def local_value(self, t):
        key = f"{t}@{self.scope}{self.block}"
        if key in self.locals:
            return self.locals[key]
        if self.final:
            raise AsmError(f"local label not defined in this block: {t}")
        self.undef = True
        return 0

    # -------------------------------------------------------------- operands
    def operand(self, s, ext_addr):
        """Return (6-bit field, [extension words])."""
        s = s.strip()
        u = s.upper()
        if u in REGS:
            return REGS[u], []
        m = re.fullmatch(r"(@?)\((\w+)\)(\+?)", u)
        if m and m.group(2) in REGS:
            r = REGS[m.group(2)]
            if m.group(3):
                return ((3 if m.group(1) else 2) << 3) | r, []
            if m.group(1):
                return (7 << 3) | r, [0]                    # @(R) = @0(R)
            return (1 << 3) | r, []
        m = re.fullmatch(r"(@?)-\((\w+)\)", u)
        if m and m.group(2) in REGS:
            return ((5 if m.group(1) else 4) << 3) | REGS[m.group(2)], []
        if u.startswith("@#"):
            return 0o37, [self.expr(s[2:])]
        if u.startswith("#"):
            return 0o27, [self.expr(s[1:])]
        m = re.fullmatch(r"(@?)(.+)\((\w+)\)", s)
        if m and m.group(3).upper() in REGS:
            return ((7 if m.group(1) else 6) << 3) | REGS[m.group(3).upper()], [self.expr(m.group(2))]
        deferred = s.startswith("@")
        target = self.expr(s[1:] if deferred else s)
        return (0o77 if deferred else 0o67), [(target - (ext_addr + 2)) & 0xFFFF]

    # -------------------------------------------------------------- output
    def emit(self, w):
        if self.pc & 1:
            raise AsmError(f"word at odd address {self.pc:06o}")
        self.bytes[self.pc] = w & 0xFF
        self.bytes[self.pc + 1] = (w >> 8) & 0xFF
        if self.cur is not None:
            self.cur.append(("w", self.pc, w & 0xFFFF))
        self.pc = (self.pc + 2) & 0xFFFF

    def emitb(self, b):
        self.bytes[self.pc] = b & 0xFF
        if self.cur is not None:
            self.cur.append(("b", self.pc, b & 0xFF))
        self.pc = (self.pc + 1) & 0xFFFF

    @property
    def words(self):
        w = {}
        for a in sorted(self.bytes):
            e = a & 0xFFFE
            w[e] = self.bytes.get(e, 0) | (self.bytes.get(e + 1, 0) << 8)
        return w

    def branch(self, op, target, pc0):
        off = (target - (pc0 + 2)) & 0xFFFF
        off = off - 0x10000 if off & 0x8000 else off
        if self.final and (off & 1 or not -256 <= off <= 254):
            raise AsmError(f"branch out of range ({off}): use {'J' + op[1:] if op != 'BR' else 'JBR'}")
        self.emit(BRANCH[op] | ((off >> 1) & 0xFF))

    def jump(self, op, target, pc0):
        """Jxx: a branch, or the opposite branch over a JMP (BR: only the JMP)."""
        self.jcount += 1
        k = self.jcount
        b = JUMPS[op]
        if not self.final and not self.jlong.get(k) and not self.undef:
            off = (target - (pc0 + 2)) & 0xFFFF
            off = off - 0x10000 if off & 0x8000 else off
            if off & 1 or not -256 <= off <= 254:
                self.jlong[k] = True
                self.changed = True
        if not self.jlong.get(k):
            self.branch(b, target, pc0)
        elif b == "BR":
            self.emit(JMP_REL)
            self.emit(target - (pc0 + 4))
        else:
            self.emit(BRANCH[OPPOSITE[b]] | 2)       # over the JMP
            self.emit(JMP_REL)
            self.emit(target - (pc0 + 6))

    def instr(self, op, args):
        pc0 = self.pc
        if op in NOOP:
            self.emit(NOOP[op]); return
        if op in DOUBLE:
            if len(args) != 2:
                raise AsmError(f"{op} needs 2 operands")
            s, se = self.operand(args[0], pc0 + 2)
            d, de = self.operand(args[1], pc0 + 2 + 2 * len(se))
            self.emit((DOUBLE[op] << 12) | (s << 6) | d)
            for w in se + de:
                self.emit(w)
            return
        if op in SINGLE:
            d, de = self.operand(args[0], pc0 + 2)
            self.emit((SINGLE[op] << 6) | d)
            for w in de:
                self.emit(w)
            return
        if op in BRANCH:
            self.branch(op, self.expr(args[0]), pc0); return
        if op in JUMPS:
            self.undef = False
            self.jump(op, self.expr(args[0]), pc0); return
        if op == "SOB":
            r = REGS[args[0].strip().upper()]
            off = ((pc0 + 2) - self.expr(args[1])) & 0xFFFF
            if self.final and (off & 1 or off > 126):
                raise AsmError("SOB out of range")
            self.emit(0o077000 | (r << 6) | ((off >> 1) & 0o77)); return
        if op in ("JSR", "XOR"):
            r = REGS[args[0].strip().upper()]
            d, de = self.operand(args[1], pc0 + 2)
            self.emit((0o004000 if op == "JSR" else 0o074000) | (r << 6) | d)
            for w in de:
                self.emit(w)
            return
        if op in EIS:                   # MUL src,R  (register second)
            if len(args) != 2:
                raise AsmError(f"{op} needs 2 operands")
            s, se = self.operand(args[0], pc0 + 2)
            r = REGS[args[1].strip().upper()]
            self.emit(0o070000 | (EIS[op] << 9) | (r << 6) | s)
            for w in se:
                self.emit(w)
            return
        if op == "RTS":
            self.emit(0o000200 | REGS[args[0].strip().upper()]); return
        if op == "MARK":
            self.emit(0o006400 | (self.expr(args[0]) & 0o77)); return
        if op == "SPL":
            self.emit(0o000230 | (self.expr(args[0]) & 7)); return
        if op in ("EMT", "TRAP"):
            n = self.expr(args[0]) if args and args[0].strip() else 0
            self.emit((0o104000 if op == "EMT" else 0o104400) | (n & 0o377)); return
        raise AsmError(f"unknown instruction: {op}")

    # -------------------------------------------------------------- passes
    def expand(self, text, path, depth=0):
        """Lines with their origin, replacing each .include with its file."""
        here = os.path.dirname(os.path.abspath(path)) if path else os.getcwd()
        name = os.path.basename(path) if path else None
        out = []
        for n, raw in enumerate(text.splitlines(), 1):
            where = f"{name}:{n}" if name else f"line {n}"
            m = re.fullmatch(r"\.include\s+(\S)(.+)\1", strip_comment(raw).strip(), re.I)
            if not m:
                out.append((where, raw))
                continue
            if depth > 8:
                raise AsmError(f"{where}: .include nested too deeply")
            for d in [here] + self.include_dirs:
                f = os.path.join(d, m.group(2))
                if os.path.isfile(f):
                    break
            else:
                raise AsmError(f"{where}: cannot find {m.group(2)}")
            out.append((where, raw))
            out += self.expand(open(f, encoding="utf-8").read(), f, depth + 1)
        return out

    def run(self, text, path=None):
        lines = self.expand(text, path)
        prev = None
        for _ in range(MAX_PASSES):     # until the sizes settle
            self.one_pass(lines, final=False)
            now = (dict(self.sym), dict(self.locals))
            if not self.changed and now == prev:
                break
            prev = now
        else:
            raise AsmError("the sizes do not settle (a symbol that depends on itself?)")
        self.one_pass(lines, final=True)
        if self.errors:
            more = len(self.errors) - MAX_ERRORS
            msg = "\n".join(self.errors[:MAX_ERRORS])
            raise AsmError(msg + (f"\n... and {more} more" if more > 0 else ""))
        return self.words, self.sym

    def one_pass(self, lines, final):
        self.final = final
        self.pc = 0
        self.bytes = {}
        self.entry = None
        self.ended = False
        self.scope = ""                 # expansion of the local labels (n$)
        self.block = 0                  # block of the local labels
        self.nexp = 0                   # expansions in this pass
        self.seen = set()               # local labels defined in this pass
        self.labels = set()             # normal labels defined in this pass
        self.macros = {}
        self.cond = []                  # conditional assembly: [parent, value, mode]
        self.jcount = 0
        self.changed = False
        self.depth = 0
        self.errors = []
        self.lst = []
        self.cur = None
        self.process(lines)
        if self.cond and final:
            self.errors.append(f".if without .endc ({len(self.cond)})")

    def active(self):
        if not self.cond:
            return True
        parent, value, mode = self.cond[-1]
        return parent and (mode == "TF" or (mode == "T") == value)

    def record(self, where, raw, skipped=False):
        """A line of the listing (final pass); emit() fills its code."""
        if not self.final:
            self.cur = None
            return
        e = {"where": where, "raw": raw, "pc": self.pc, "code": [], "skipped": skipped,
             "depth": self.depth}
        self.lst.append(e)
        self.cur = e["code"]

    def error(self, where, raw, e):
        if self.final:
            self.errors.append(f"{where}: {e}: {raw.strip()}")

    def process(self, lines):
        i = 0
        while i < len(lines) and not self.ended:
            where, raw = lines[i]
            i += 1
            text = strip_comment(raw).strip()
            word = text.split(None, 1)[0].lower() if text else ""
            rest = text.split(None, 1)[1] if len(text.split(None, 1)) > 1 else ""
            try:
                if word in (".if", ".iff", ".ift", ".iftf", ".endc"):
                    self.record(where, raw)
                    self.conditional(word, rest)
                    continue
                if not self.active():
                    self.record(where, raw, skipped=True)
                    continue
                if word in (".macro", ".rept", ".irp", ".irpc"):
                    self.record(where, raw)
                    opens = (".macro",) if word == ".macro" else (".rept", ".irp", ".irpc")
                    close = ".endm" if word == ".macro" else ".endr"
                    body, i = self.collect(lines, i, opens, close, where)
                    if word == ".macro":
                        self.define(rest, body)
                    else:
                        self.repeat(word, rest, body, where)
                    continue
                if word == ".mexit":
                    self.record(where, raw)
                    if not self.depth:
                        raise AsmError(".mexit outside a macro")
                    raise _MacroExit()
                if word in (".endm", ".endr"):
                    raise AsmError(f"{word} without its opening")
                self.record(where, raw)
                self.line(text, where)
            except _MacroExit:
                raise
            except (AsmError, KeyError, IndexError, ValueError) as e:
                self.error(where, raw, e)

    def collect(self, lines, i, opens, close, where):
        """The body up to the matching close -> (lines, index after it)."""
        depth, body = 1, []
        while i < len(lines):
            w, raw = lines[i]
            i += 1
            t = strip_comment(raw).strip().split(None, 1)
            k = t[0].lower() if t else ""
            if k in opens:
                depth += 1
            elif k == close:
                depth -= 1
                if depth == 0:
                    if self.final:
                        self.lst.append({"where": w, "raw": raw, "pc": self.pc, "code": [],
                                         "skipped": False, "depth": self.depth})
                    return body, i
            body.append((w, raw))
            if self.final:
                self.lst.append({"where": w, "raw": raw, "pc": self.pc, "code": [],
                                 "skipped": False, "depth": self.depth})
        raise AsmError(f"{opens[0]} without {close}")

    # -------------------------------------------------------- conditionals
    def conditional(self, word, rest):
        if word == ".if":
            m = re.match(r"(\w+)\s*,?\s*(.*)", rest)
            if not m:
                raise AsmError(".if needs a condition")
            parent = self.active()
            value = self.condition(m.group(1), m.group(2)) if parent else False
            self.cond.append([parent, value, "T"])
            return
        if not self.cond:
            raise AsmError(f"{word} without .if")
        if word == ".endc":
            self.cond.pop()
        else:
            self.cond[-1][2] = {".iff": "F", ".ift": "T", ".iftf": "TF"}[word]

    def condition(self, cond, args):
        c = cond.upper()
        if c in ("EQ", "Z", "NE", "NZ", "GT", "G", "LT", "L", "GE", "LE"):
            v = self.expr(args)
            v = v - 0x10000 if v & 0x8000 else v
            return {"EQ": v == 0, "Z": v == 0, "NE": v != 0, "NZ": v != 0, "GT": v > 0,
                    "G": v > 0, "LT": v < 0, "L": v < 0, "GE": v >= 0, "LE": v <= 0}[c]
        if c in ("DF", "NDF"):
            name = args.strip().upper()
            known = name in self.sym
            return known if c == "DF" else not known
        if c in ("B", "NB"):
            a = split_args(args)[0] if args.strip() else ""
            return (a.strip() == "") == (c == "B")
        if c in ("IDN", "DIF"):
            a = split_args(args)
            if len(a) != 2:
                raise AsmError(f".if {cond} needs two arguments")
            same = a[0].strip().upper() == a[1].strip().upper()
            return same if c == "IDN" else not same
        raise AsmError(f"unknown condition: {cond}")

    def immediate_if(self, rest):
        """.iif cond args, statement"""
        m = re.match(r"(\w+)\s*,?\s*(.*)", rest)
        if not m:
            raise AsmError(".iif needs a condition")
        c, tail = m.group(1).upper(), m.group(2)
        n = 2 if c in ("IDN", "DIF") else 1
        if c in ("B", "NB") and not tail.strip().startswith("<"):
            n = 1
        parts, depth, k = [], 0, 0
        for j, ch in enumerate(tail):           # the n arguments, then the statement
            depth += ch == "<"
            depth -= ch == ">"
            if ch == "," and depth == 0:
                parts.append(tail[k:j])
                k = j + 1
                if len(parts) == n:
                    break
        if len(parts) < n:
            raise AsmError(".iif needs a statement")
        if self.condition(c, ",".join(parts)):
            self.line(tail[k:].strip(), None)

    # -------------------------------------------------------------- macros
    def define(self, rest, body):
        a = split_args(rest)
        head = a[0].split(None, 1)
        if not head or not re.fullmatch(NAME, head[0]):
            raise AsmError(".macro needs a name")
        name = head[0].upper()
        params = []
        first = head[1:] if len(head) > 1 else []
        for p in first + a[1:]:
            p = p.strip()
            if not p:
                continue
            k, _, default = p.partition("=")
            if not re.fullmatch(NAME, k.strip()):
                raise AsmError(f"bad macro parameter: {p}")
            params.append((k.strip().upper(), default.strip()))
        if name in INSTRUCTIONS:
            raise AsmError(f"a macro cannot be called like an instruction: {name}")
        self.macros[name] = (params, body)

    def substitute(self, body, values):
        """The body with every parameter replaced (an apostrophe next to it joins)."""
        if not values:
            return list(body)
        names = "|".join(re.escape(k) for k in sorted(values, key=len, reverse=True))
        rx = re.compile(rf"'?(?<![A-Za-z0-9_$.])({names})(?![A-Za-z0-9_$.])'?", re.I)
        return [(w, rx.sub(lambda m: values[m.group(1).upper()], raw)) for w, raw in body]

    def expansion(self, lines, tag):
        """Assemble expanded lines with their own local labels."""
        if self.depth >= MAX_DEPTH:             # a runaway: the pass stops here
            self.ended = True
            raise AsmError("expansions nested too deeply (a macro that calls itself?)")
        if self.nexp >= MAX_EXPANSIONS:
            self.ended = True
            raise AsmError("too many expansions (a macro that calls itself?)")
        saved = (self.scope, self.block, len(self.cond))
        self.nexp += 1
        self.scope, self.block = f"x{self.nexp}.", 0
        self.depth += 1
        try:
            self.process([(f"{w} ({tag})", raw) for w, raw in lines])
        except _MacroExit:
            del self.cond[saved[2]:]
        finally:
            self.depth -= 1
            self.scope, self.block = saved[0], saved[1]
        if len(self.cond) != saved[2]:
            del self.cond[saved[2]:]
            raise AsmError(f".if without .endc in {tag}")

    def call(self, name, rest):
        params, body = self.macros[name]
        args = split_args(rest) if rest.strip() else []
        if len(args) > len(params):
            raise AsmError(f"{name}: too many arguments")
        values = {}
        for k, (p, default) in enumerate(params):
            values[p] = args[k] if k < len(args) and args[k] != "" else default
        self.expansion(self.substitute(body, values), name.lower())

    def repeat(self, word, rest, body, where):
        if word == ".rept":
            n = self.expr(rest)
            for _ in range(n if n < 0x8000 else 0):
                self.expansion(body, ".rept")
            return
        a = split_args(rest)
        if len(a) < 1 or not re.fullmatch(NAME, a[0].strip()):
            raise AsmError(f"{word} needs a symbol")
        p = a[0].strip().upper()
        if word == ".irpc":
            items = list(",".join(a[1:]).strip())
        else:
            items = [x.strip() for x in a[1:]]
            items = split_args(items[0]) if len(items) == 1 else items
        for item in items:
            self.expansion(self.substitute(body, {p: item}), word)

    # -------------------------------------------------------------- lines
    def line(self, line, where):
        while True:
            m = re.match(r"([0-9]+\$|[A-Za-z_$][A-Za-z0-9_$.]*)\s*:\s*(.*)", line)
            if not m:
                break
            name = m.group(1)
            if name[0].isdigit():       # local: valid up to the next normal label
                key = f"{name}@{self.scope}{self.block}"
                if key in self.seen:
                    raise AsmError(f"local label defined twice in this block: {name}")
                self.seen.add(key)
                self.locals[key] = self.pc
            else:
                if name.upper() in self.labels:
                    raise AsmError(f"label defined twice: {name}")
                self.labels.add(name.upper())
                self.all_labels.add(name.upper())
                self.block += 1
                self.sym[name.upper()] = self.pc
            line = m.group(2)
        if not line:
            return
        m = re.fullmatch(r"\.\s*=\s*(.+)", line)
        if m:
            self.pc = self.expr(m.group(1)); return
        m = re.fullmatch(r"([A-Za-z_$][A-Za-z0-9_$.]*)\s*=\s*(.+)", line)
        if m:
            if m.group(1).upper() in self.all_labels:   # (case does not count)
                raise AsmError(f"assignment to a label: {m.group(1)}")
            self.sym[m.group(1).upper()] = self.expr(m.group(2)); return
        parts = line.split(None, 1)
        op = parts[0].upper()
        rest = parts[1] if len(parts) > 1 else ""
        if op in self.macros:
            self.call(op, rest); return
        if op in (".ASCII", ".ASCIZ"):
            self.text(rest)
            if op == ".ASCIZ":
                self.emitb(0)
            return
        if op == ".IIF":
            self.immediate_if(rest); return
        if op == ".INCLUDE":            # (expand() has put its lines after this one)
            return
        if op == ".ERROR":              # (as in MACRO-11; usually under .if or .iif)
            if self.final:
                raise AsmError(f".error {rest}".strip())
            return
        args = [a for a in re.split(r",(?![^(]*\))", rest)] if rest else []
        if op == ".END":
            self.ended = True
            if args and args[0].strip():
                self.entry = self.expr(args[0])
            return
        if op == ".BYTE":
            for a in args:
                self.emitb(self.expr(a))
            return
        if op == ".BLKB":
            for _ in range(self.expr(args[0])):
                self.emitb(0)
            return
        if op == ".WORD":
            for a in args:
                self.emit(self.expr(a))
        elif op == ".BLKW":
            for _ in range(self.expr(args[0])):
                self.emit(0)
        elif op == ".EVEN":
            self.pc = (self.pc + 1) & 0xFFFE
        else:
            self.instr(op, args)

    def text(self, t):
        """.ascii: delimited texts and <n> bytes."""
        i = 0
        t = t.strip()
        if not t:
            raise AsmError("badly delimited text")
        while i < len(t):
            ch = t[i]
            if ch.isspace():
                i += 1
            elif ch == "<":
                j = t.find(">", i)
                if j < 0:
                    raise AsmError("unbalanced <>")
                self.emitb(self.expr(t[i + 1:j]))
                i = j + 1
            else:
                j = t.find(ch, i + 1)
                if j < 0:
                    raise AsmError("badly delimited text")
                for c in t[i + 1:j]:
                    self.emitb(ord(c))
                i = j + 1

    # -------------------------------------------------------------- listing
    def listing(self):
        """Address and code (octal and hex) beside each source line, then the symbols."""
        out = []
        for e in self.lst:
            raw = e["raw"].rstrip().expandtabs(8)
            mark = "-" if e["skipped"] else ("+" if e["depth"] else " ")
            code = e["code"]
            items = [f"{v:06o} ({v:04X})" if k == "w" else f"   {v:03o} ({v:02X})"
                     for k, _, v in code]
            first = items[:3]
            addr = f"{code[0][1]:06o} ({code[0][1]:04X})" if code else " " * 13
            out.append(f"{addr}  {'  '.join(first):<44}{mark} {e['where']:<16} {raw}")
            rest = list(zip(code[3:], items[3:]))
            if len(rest) > 6:                       # .blkb, long texts: the start
                rest = rest[:3]
                tail = f"... {len(code) - 6} more"
            else:
                tail = None
            for j in range(0, len(rest), 3):
                chunk = rest[j:j + 3]
                a = chunk[0][0][1]
                out.append(f"{a:06o} ({a:04X})  {'  '.join(x for _, x in chunk)}")
            if tail:
                out.append(" " * 15 + tail)
        out.append("")
        out.append("Symbols")
        for name in sorted(self.sym):
            v = self.sym[name]
            out.append(f"  {name:<20}{v:06o} ({v:04X})")
        return "\n".join(out) + "\n"

    def write_listing(self, path):
        with open(path, "w", encoding="utf-8") as f:
            f.write(self.listing())
        return path


def assemble(text, path=None):
    return Assembler().run(text, path)


def main():
    ap = argparse.ArgumentParser(description="PDP-11 assembler (a MACRO-11 subset)")
    ap.add_argument("source")
    ap.add_argument("-l", "--listing", help="write the listing to this file")
    ap.add_argument("-I", dest="include", action="append", default=[],
                    help="directory for .include (as many as needed)")
    o = ap.parse_args()
    a = Assembler(o.include)
    try:
        words, _ = a.run(open(o.source, encoding="utf-8").read(), o.source)
    except AsmError as e:
        sys.exit(f"{o.source}:\n{e}")
    if o.listing:
        a.write_listing(o.listing)
        print(f"{o.listing}: {len(words)} words")
    else:
        for adr in sorted(words):
            print(f"{adr:06o} ({adr:04X}): {words[adr]:06o} ({words[adr]:04X})")


if __name__ == "__main__":
    main()
