"""conv6502 - 6502 assembler source to PDP-11 assembler source (asm11).

  python tools/conv6502.py game.s -o game11.s [--platform pet|bbc] [options]

It reads 6502 source (ca65, DASM or beebasm: --dialect), assembles it like the
original assembler would (to know every address) and writes asm11 source in
which every 6502 instruction is a comment followed by its PDP-11 code. It only
translates: the calls to the system (KERNAL, MOS) and the accesses to hardware
registers go to routines at the end of the output (sys_..., hwrd6, hwwr6), marked
to be written by hand. docs/conv6502.md.

The 6502 machine on the PDP-11
  R0 = A, R1 = X, R2 = Y (each a byte with the high byte at 0, so they index)
  R3 = N and Z: Z if its low byte is 0, N if its bit 15 is 1
  R4 = C (0 or 1); R5 is a scratch register
  v6 = V (0 or not), s6 = the address of the next free byte of the 6502 stack
  The 6502 memory, from $0000 (zero page, stack at $0100...), is a window at
  B6 (--base) of --size bytes; an address beyond it is hardware (or the system).
  The flags are only computed where something may read them (a liveness
  analysis over the program), so CMP + BNE is a CMPB and a branch.

Not translated: code that modifies itself (marked in the output), timing loops
counted in cycles, and code that reads the return address on the stack as data.
Decimal mode, the zero page wrap and the JMP ($xxFF) bug are as on the 6502. JSR and RTS keep the 6502 stack, so PHA/PLA
around them and TSX/TXS work.
"""
import argparse
import os
import re
import sys

# ------------------------------------------------------------------ the 6502
G1 = {"izx": 0x01, "zp": 0x05, "imm": 0x09, "abs": 0x0D, "izy": 0x11, "zpx": 0x15,
      "absy": 0x19, "absx": 0x1D}
OPC = {}
for _m, _b in (("ORA", 0x00), ("AND", 0x20), ("EOR", 0x40), ("ADC", 0x60), ("STA", 0x80),
               ("LDA", 0xA0), ("CMP", 0xC0), ("SBC", 0xE0)):
    OPC[_m] = {k: _b + v for k, v in G1.items() if not (_m == "STA" and k == "imm")}
for _m, _b in (("ASL", 0x00), ("ROL", 0x20), ("LSR", 0x40), ("ROR", 0x60)):
    OPC[_m] = {"zp": _b + 0x06, "acc": _b + 0x0A, "abs": _b + 0x0E, "zpx": _b + 0x16,
               "absx": _b + 0x1E}
OPC.update({
    "INC": {"zp": 0xE6, "abs": 0xEE, "zpx": 0xF6, "absx": 0xFE},
    "DEC": {"zp": 0xC6, "abs": 0xCE, "zpx": 0xD6, "absx": 0xDE},
    "LDX": {"imm": 0xA2, "zp": 0xA6, "zpy": 0xB6, "abs": 0xAE, "absy": 0xBE},
    "LDY": {"imm": 0xA0, "zp": 0xA4, "zpx": 0xB4, "abs": 0xAC, "absx": 0xBC},
    "STX": {"zp": 0x86, "zpy": 0x96, "abs": 0x8E},
    "STY": {"zp": 0x84, "zpx": 0x94, "abs": 0x8C},
    "CPX": {"imm": 0xE0, "zp": 0xE4, "abs": 0xEC},
    "CPY": {"imm": 0xC0, "zp": 0xC4, "abs": 0xCC},
    "BIT": {"zp": 0x24, "abs": 0x2C},
    "JMP": {"abs": 0x4C, "ind": 0x6C},
    "JSR": {"abs": 0x20},
})
for _m, _c in (("BPL", 0x10), ("BMI", 0x30), ("BVC", 0x50), ("BVS", 0x70), ("BCC", 0x90),
               ("BCS", 0xB0), ("BNE", 0xD0), ("BEQ", 0xF0)):
    OPC[_m] = {"rel": _c}
for _m, _c in (("BRK", 0x00), ("PHP", 0x08), ("CLC", 0x18), ("PLP", 0x28), ("SEC", 0x38),
               ("RTI", 0x40), ("PHA", 0x48), ("CLI", 0x58), ("RTS", 0x60), ("PLA", 0x68),
               ("SEI", 0x78), ("DEY", 0x88), ("TXA", 0x8A), ("TYA", 0x98), ("TXS", 0x9A),
               ("TAY", 0xA8), ("TAX", 0xAA), ("CLV", 0xB8), ("TSX", 0xBA), ("INY", 0xC8),
               ("DEX", 0xCA), ("CLD", 0xD8), ("INX", 0xE8), ("NOP", 0xEA), ("SED", 0xF8)):
    OPC[_m] = {"imp": _c}
SIZE = {"imp": 1, "acc": 1, "imm": 2, "zp": 2, "zpx": 2, "zpy": 2, "izx": 2, "izy": 2,
        "rel": 2, "abs": 3, "absx": 3, "absy": 3, "ind": 3}
BRANCHES = {"BPL", "BMI", "BVC", "BVS", "BCC", "BCS", "BNE", "BEQ"}

PLATFORMS = {
    "none": {"base": 0x6000, "size": 0x8000, "sys": {}, "hw": {}},
    "pet": {"base": 0x5000, "size": 0x9000,
            "sys": {0xFFD2: "CHROUT", 0xFFCF: "CHRIN", 0xFFE4: "GETIN", 0xFFE1: "STOP",
                    0xFFE7: "CLALL", 0xFFCC: "CLRCHN", 0xFFC6: "CHKIN", 0xFFC9: "CHKOUT",
                    0xFFC0: "OPEN", 0xFFC3: "CLOSE", 0xFFD5: "LOAD", 0xFFD8: "SAVE"},
            "hw": {0xE810: "PIA 1", 0xE820: "PIA 2", 0xE840: "VIA", 0xE880: "CRTC"}},
    "bbc": {"base": 0x6000, "size": 0x8000,
            "sys": {0xFFEE: "OSWRCH", 0xFFE3: "OSASCI", 0xFFE7: "OSNEWL", 0xFFE0: "OSRDCH",
                    0xFFF4: "OSBYTE", 0xFFF1: "OSWORD", 0xFFF7: "OSCLI", 0xFFCE: "OSFIND",
                    0xFFD1: "OSGBPB", 0xFFD4: "OSBPUT", 0xFFD7: "OSBGET", 0xFFDA: "OSARGS",
                    0xFFDD: "OSFILE"},
            "hw": {0xFE00: "CRTC", 0xFE08: "ACIA", 0xFE20: "video ULA", 0xFE30: "ROM select",
                   0xFE40: "system VIA", 0xFE60: "user VIA"}},
}


class ConvError(Exception):
    pass


# ----------------------------------------------------------- statements
class Stmt:
    """A 6502 statement after assembling: an instruction or data."""

    def __init__(self, where, text, addr):
        self.where, self.text, self.addr = where, text, addr
        self.kind = None                # "ins" or "data"
        self.op = self.mode = None
        self.value = 0                  # operand value
        self.render = None              # the operand as asm11 text, if simple
        self.data = b""                 # data bytes
        self.code = b""                 # machine code (instructions)
        self.labels = []                # names defined here
        self.notes = []                 # comment lines before it


# ------------------------------------------------------ ld65 configurations
def parse_cfg(path, start):
    """An ld65 configuration -> (memory {name: attrs}, [(segment, attrs)], symbols).
    start is %S (the start address); the expressions take $hex, numbers, %S, the
    SYMBOLS values and + - * / ( )."""
    text = re.sub(r"#[^\n]*", "", open(path, encoding="utf-8", errors="replace").read())
    blocks = {m.group(1).upper(): m.group(2)
              for m in re.finditer(r"(\w+)\s*\{(.*?)\}", text, re.S)}

    def entries(body):
        out = []
        for e in body.split(";"):
            if ":" not in e:
                continue
            name, _, rest = e.partition(":")
            attrs = {}
            for a in rest.split(","):
                if "=" in a:
                    k, _, v = a.partition("=")
                    attrs[k.strip().lower()] = v.strip()
            out.append((name.strip(), attrs))
        return out

    symbols = {}

    def value(v):
        t = v.replace("%S", str(start))
        t = re.sub(r"\$([0-9A-Fa-f]+)", lambda m: str(int(m.group(1), 16)), t)
        t = re.sub(r"[A-Za-z_][A-Za-z0-9_]*",
                   lambda m: str(symbols[m.group(0)]) if m.group(0) in symbols else "X", t)
        if not re.fullmatch(r"[0-9+\-*/() ]+", t):
            raise ConvError(f"configuration: an expression it cannot evaluate: {v}")
        return int(eval(t, {"__builtins__": {}}, {}))      # (only numbers and + - * /)

    for name, attrs in entries(blocks.get("SYMBOLS", "")):
        if "value" in attrs:
            symbols[name] = value(attrs["value"])
    memory = {}
    for name, attrs in entries(blocks.get("MEMORY", "")):
        m = {"start": value(attrs.get("start", "0")),
             "size": value(attrs["size"]) if "size" in attrs else 0x10000,
             "define": attrs.get("define", "no").lower() == "yes",
             "file": attrs.get("file", "")}
        memory[name] = m
    segments = []
    for name, attrs in entries(blocks.get("SEGMENTS", "")):
        sg = {"load": attrs.get("load"), "run": attrs.get("run"),
              "define": attrs.get("define", "no").lower() == "yes",
              "type": attrs.get("type", "rw").lower()}
        if "start" in attrs:
            sg["start"] = value(attrs["start"])
        if "align" in attrs:
            sg["align"] = value(attrs["align"])
        segments.append((name.upper(), sg))
    return memory, segments, symbols


# ------------------------------------------------------------ ca65 front-end
NAMECH = r"[A-Za-z_][A-Za-z0-9_]*"


class Ca65:
    """The subset of ca65 described in docs/conv6502.md. Dasm and Beebasm change
    what is theirs (words, labels, expressions)."""
    NAME = "ca65"
    COND = {".if": "if", ".ifdef": "ifdef", ".ifndef": "ifndef", ".ifblank": "ifblank",
            ".ifnblank": "ifnblank", ".ifconst": "ifconst", ".else": "else",
            ".elseif": "elseif", ".endif": "endif"}
    BLOCKS = {".macro": ((".macro", ".mac"), (".endmacro", ".endmac"), "define_macro"),
              ".mac": ((".macro", ".mac"), (".endmacro", ".endmac"), "define_macro"),
              ".repeat": ((".repeat", ".rep"), (".endrepeat", ".endrep"), "repeat"),
              ".rep": ((".repeat", ".rep"), (".endrepeat", ".endrep"), "repeat")}
    INCLUDE = {".include"}
    FORWARD_ZP = False      # a symbol defined further on can give a zero page address

    def __init__(self, include_dirs=(), segs=None, org=0x0400, zp=0x00, cfg=None):
        self.include_dirs = list(include_dirs)
        self.segs = dict(segs or {})
        self.cfg = parse_cfg(cfg, org) if cfg else None
        self.org = org
        self.zp = zp

    # ---------------------------------------------------------- input
    def read(self, path, depth=0):
        if depth > 16:
            raise ConvError(f"{path}: .include nested too deeply")
        here = os.path.dirname(os.path.abspath(path))
        out = []
        for n, raw in enumerate(open(path, encoding="utf-8", errors="replace").read().splitlines(), 1):
            out.append((f"{os.path.basename(path)}:{n}", raw, here))
        return out

    def find(self, name, here):
        for d in [here] + self.include_dirs:
            f = os.path.join(d, name)
            if os.path.isfile(f):
                return f
        raise ConvError(f"cannot find {name}")

    # ---------------------------------------------------------- passes
    def assemble(self, paths):
        """One source, or (ca65) several, as ld65 links their objects: each with
        its own names but those it exports or imports, and every segment going
        on where the previous file left it."""
        if isinstance(paths, str):
            paths = [paths]
        mods = []
        allglob, self.zpsyms = set(), set()
        for k, path in enumerate(paths):
            text = self.read(path)
            exp, imp, zps = self.prescan(text)
            allglob |= exp | imp
            self.zpsyms |= zps
            mods.append((f"m{k + 1}/" if len(paths) > 1 else "", text, imp - exp))
        self.globals = allglob
        lines = mods
        prev = None
        for _ in range(20):
            self.one_pass(lines, final=False)
            now = (dict(self.sym), {k: (v[0], v[1]) for k, v in self.segstate.items()})
            if now == prev:
                break
            prev = now
        else:
            raise ConvError("the addresses do not settle")
        self.one_pass(lines, final=True)
        if self.errors:
            raise ConvError("\n".join(self.errors[:50]))
        return self.stmts

    def prescan(self, lines):
        """The names a file exports, imports and declares in the zero page (with
        those of its .include files)."""
        exp, imp, zps = set(), set(), set()
        for _, raw, here in lines:
            t = self.strip(raw).strip()
            m = re.match(r'\.include\s+"([^"]+)"', t, re.I)
            if m:
                try:
                    e, i, z = self.prescan(self.read(self.find(m.group(1), here)))
                except ConvError:
                    continue
                exp, imp, zps = exp | e, imp | i, zps | z
                continue
            m = re.match(r"\.(export|exportzp|import|importzp|global|globalzp)\s+(.+)", t, re.I)
            if not m:
                continue
            kind = m.group(1).lower()
            for item in self.split_args(m.group(2)):
                n = re.match(rf"\s*({NAMECH})", item)
                if not n:
                    continue
                if kind.startswith(("export", "global")):
                    exp.add(n.group(1))
                if kind.startswith(("import", "global")):
                    imp.add(n.group(1))
                if kind.endswith("zp") or ":zp" in item.lower().replace(" ", ""):
                    zps.add(n.group(1))
        return exp, imp, zps

    def one_pass(self, lines, final):
        self.final = final
        if not hasattr(self, "globals"):        # (DASM, beebasm: one file)
            self.globals, self.zpsyms = set(), set()
        if lines and isinstance(lines[0][1], list):     # (prefix, lines, imports)
            mods = lines
        else:
            mods = [("", lines, set())]
        if not hasattr(self, "sym"):
            self.sym = {}
            self.kinds = {}             # name -> "code", "data" or "const"
            self.segsize = {}
        self.defined = set()            # names defined so far in this pass
        self.errors = []
        self.stmts = []
        self.macros = {}
        self.defines = {}
        self.cond = []                  # [parent active, taken, in else]
        self.scope = []                 # .proc / .scope names
        self.last = ""                  # the last normal label (for @cheap)
        self.unnamed = []               # addresses of the unnamed labels, in order
        self.nunnamed = 0
        self.pending = []               # labels waiting for the next statement
        self.nexp = 0
        self.ended = False              # (END in DASM)
        self.depth = 0                  # inside macros and repetitions (no notes)
        self.pending_notes = []         # comments waiting for the next statement
        self.sym_notes = {}             # constant -> its comment
        self.line_const = None
        self.src_entry = None           # an entry address given by the source (beebasm SAVE)
        self.place_segments()
        for self.mod, text, self.imports in mods:
            self.seg = "CODE"                   # each file starts as ca65 does
            self.scope, self.last, self.cond = [], "", []
            self.macros, self.defines = {}, {}
            self.process(text)
        self.flush_labels(None)
        sizes = {k: v[0] - v[2] for k, v in self.segstate.items()}
        self.segsize = sizes

    def place_segments(self):
        """Each segment's start: given (--seg), the zero page at --zp, the rest one
        after another from --org (in the order of the ld65 configurations); or as
        an ld65 configuration (--cfg) places them."""
        if self.cfg:
            return self.place_cfg()
        order = ["EXEHDR", "STARTUP", "CODE", "RODATA", "DATA", "BSS"]
        order += [s for s in self.segsize if s not in order and s not in ("ZEROPAGE", "ZP")]
        state = {}
        pc = self.org
        for s in ["ZEROPAGE", "ZP"]:
            a = self.segs.get(s, self.zp)
            state[s] = [a, False, a]
        for s in order:
            a = self.segs.get(s, pc)
            state[s] = [a, False, a]
            if s not in self.segs:
                pc = a + self.segsize.get(s, 0)
        self.segstate = state           # segment -> [pc, absolute .org, start]

    def place_cfg(self):
        """The segments one after another in their memory areas (the run area if
        there is one), as ld65; the __NAME_RUN__/_LOAD__/_SIZE__ symbols of those
        with define = yes, and __AREA_START__/_SIZE__/_LAST__ of the areas."""
        memory, segments, symbols = self.cfg
        pcs = {m: v["start"] for m, v in memory.items()}
        loads = dict(pcs)
        state, defs = {}, dict(symbols)
        for name, sg in segments:
            if name == "LOADADDR":
                continue
            area = sg["run"] or sg["load"]
            if area not in memory:
                raise ConvError(f"configuration: segment {name} in an unknown area {area}")
            size = self.segsize.get(name, 0)
            a = sg.get("start", pcs[area])
            if sg.get("align"):
                a = (a + sg["align"] - 1) // sg["align"] * sg["align"]
            state[name] = [a, False, a]
            pcs[area] = a + size
            la = loads.get(sg["load"], a)
            if sg["load"] in loads and sg["run"]:
                loads[sg["load"]] = la + size
            if sg["define"]:
                defs[f"__{name}_RUN__"] = a
                defs[f"__{name}_LOAD__"] = la if sg["run"] else a
                defs[f"__{name}_SIZE__"] = size
        for m, v in memory.items():
            if v["define"]:
                defs[f"__{m}_START__"] = v["start"]
                defs[f"__{m}_SIZE__"] = v["size"]
                defs[f"__{m}_LAST__"] = pcs[m]
        for k, v in defs.items():
            self.sym[k] = v & 0xFFFF
            self.kinds[k] = "const"
            self.defined.add(k)
        self.segstate = state

    @property
    def pc(self):
        return self.segstate[self.seg][0]

    @pc.setter
    def pc(self, v):
        self.segstate[self.seg][0] = v & 0xFFFF

    def error(self, where, raw, e):
        if self.final:
            self.errors.append(f"{where}: {e}: {raw.strip()}")

    def active(self):
        return all(c[0] and c[1] for c in self.cond)

    # ---------------------------------------------------------- lines
    def process(self, lines):
        i = 0
        while i < len(lines):
            where, raw, here = lines[i]
            i += 1
            try:
                text = self.strip(raw)
                text = self.apply_defines(text)
                word, rest = self.head(text)
                if word in self.COND:
                    self.conditional(self.COND[word], rest)
                    continue
                if not self.active():
                    continue
                if word in self.BLOCKS:
                    opens, closes, method = self.BLOCKS[word]
                    body, i = self.collect(lines, i, opens, closes)
                    getattr(self, method)(rest, body)
                    continue
                if word in self.INCLUDE:
                    f = self.find(self.string(rest), here)
                    self.process(self.read(f))
                    continue
                if self.ended:
                    return
                n = len(self.stmts)
                self.line_const = None
                self.line(text, where, raw, here)
                if self.final and not self.depth and len(self.stmts) == n:
                    self.note(raw)
            except ConvError as e:
                self.error(where, raw, e)
            except (KeyError, IndexError, ValueError, ZeroDivisionError) as e:
                self.error(where, raw, f"{type(e).__name__}: {e}")

    def note(self, raw):
        """A line that made nothing: its comment goes to the output before the next
        statement (or beside its constant); blank lines are kept."""
        r = raw.rstrip().expandtabs(8)
        c = self.comment_of(r)
        if self.line_const:
            if c:
                self.sym_notes[self.line_const] = c
            return
        if not r.strip():
            if self.pending_notes and self.pending_notes[-1] != "":
                self.pending_notes.append("")
            return
        if r.lstrip().startswith(";"):
            self.pending_notes.append(r)
        elif c:
            self.pending_notes.append("; " + r.strip())

    def comment_of(self, r):
        """The comment of a line (from its ;), or ""."""
        q = None
        for i, ch in enumerate(r):
            if q:
                if ch == q:
                    q = None
            elif ch in "\"'":
                q = ch
            elif ch == ";":
                return r[i:].strip()
        return ""

    def head(self, text):
        """The first word (lower case) and the rest of a line."""
        t = text.split(None, 1)
        return (t[0].lower() if t else ""), (t[1].strip() if len(t) > 1 else "")

    @staticmethod
    def strip(raw):
        """Without the comment (a ; outside strings and characters)."""
        out, q = [], None
        for ch in raw:
            if q:
                out.append(ch)
                if ch == q:
                    q = None
                continue
            if ch in "\"'":
                q = ch
            elif ch == ";":
                break
            out.append(ch)
        return "".join(out).rstrip()

    def apply_defines(self, text):
        if not self.defines:
            return text
        rx = re.compile(r"(?<![\w.@])(" + "|".join(map(re.escape, self.defines)) + r")(?!\w)")
        return rx.sub(lambda m: self.defines[m.group(1)], text)

    def collect(self, lines, i, opens, closes):
        depth, body = 1, []
        while i < len(lines):
            w, raw, here = lines[i]
            i += 1
            k, _ = self.head(self.strip(raw))
            if k in opens:
                depth += 1
            elif k in closes:
                depth -= 1
                if depth == 0:
                    return body, i
            body.append((w, raw, here))
        raise ConvError(f"{opens[0]} without {closes[0]}")

    def conditional(self, word, rest):
        if word in ("if", "ifdef", "ifndef", "ifblank", "ifnblank", "ifconst"):
            parent = self.active()
            v = False
            if parent:
                if word == "if":
                    v = self.expr(rest) != 0
                elif word in ("ifdef", "ifndef"):
                    d = self.lookup_name(rest.strip()) is not None
                    v = d if word == "ifdef" else not d
                elif word in ("ifblank", "ifnblank"):
                    v = (rest.strip() == "") == (word == "ifblank")
                else:
                    v = True
            self.cond.append([parent, v, v])
            return
        if not self.cond:
            raise ConvError(f"{word} without if")
        c = self.cond[-1]
        if word == "endif":
            self.cond.pop()
        elif word == "else":
            c[1] = not c[2]
            c[2] = True
        else:                                   # .elseif
            if c[2]:
                c[1] = False
            else:
                c[1] = c[0] and self.expr(rest) != 0
                c[2] = c[1]

    # ---------------------------------------------------------- macros
    def define_macro(self, rest, body):
        parts = [p.strip() for p in re.split(r"[\s,]+", rest.strip()) if p.strip()]
        if not parts:
            raise ConvError(".macro needs a name")
        self.macros[parts[0].lower()] = (parts[1:], body)

    def call_macro(self, name, rest, where):
        params, body = self.macros[name]
        args = self.split_args(rest) if rest.strip() else []
        values = {p: (args[k] if k < len(args) else "") for k, p in enumerate(params)}
        self.nexp += 1
        local = {}
        out = []
        for w, raw, here in body:
            t = self.strip(raw)
            m = re.match(r"\s*\.local\s+(.*)", t, re.I)
            if m:
                for s in m.group(1).split(","):
                    local[s.strip()] = f"{s.strip()}__{self.nexp}"
                continue
            if re.match(r"\s*\.exitmac(ro)?\b", t, re.I):
                out.append((w, ".exitmacro", here))
                continue
            sub = dict(values, **local)
            if sub:
                rx = re.compile(r"(?<![\w.@])(" + "|".join(map(re.escape, sub)) + r")(?!\w)")
                raw = rx.sub(lambda m: sub[m.group(1)], raw)
            out.append((f"{where} ({name})", raw, here))
        if any(r == ".exitmacro" for _, r, _ in out):
            out = out[:[r for _, r, _ in out].index(".exitmacro")]
        self.depth += 1
        try:
            self.process(out)
        finally:
            self.depth -= 1

    def repeat(self, rest, body):
        a = self.split_args(rest)
        n = self.expr(a[0])
        var = a[1].strip() if len(a) > 1 else None
        for k in range(n):
            lines = body
            if var:
                rx = re.compile(rf"(?<![\w.@]){re.escape(var)}(?!\w)")
                lines = [(w, rx.sub(str(k), raw), h) for w, raw, h in body]
            self.depth += 1
            try:
                self.process(lines)
            finally:
                self.depth -= 1

    @staticmethod
    def split_args(s):
        args, depth, cur, q = [], 0, [], None
        for ch in s:
            if q:
                cur.append(ch)
                if ch == q:
                    q = None
                continue
            if ch in "\"'":
                q = ch
            elif ch in "({[":
                depth += 1
            elif ch in ")}]":
                depth -= 1
            if ch == "," and depth == 0:
                args.append("".join(cur).strip())
                cur = []
            else:
                cur.append(ch)
        args.append("".join(cur).strip())
        return args

    # ---------------------------------------------------------- one line
    def line(self, text, where, raw, here):
        t = text.strip()
        while True:                             # labels
            m = re.match(rf"(@?{NAMECH}):(?![=:])\s*(.*)", t)
            if m and not m.group(1).lower() in ("a", "z", "f"):
                self.label(m.group(1), where)
                t = m.group(2)
                continue
            m = re.match(r":(?![+\-=])\s*(.*)", t)
            if m:
                self.label(None, where)
                t = m.group(1)
                continue
            break
        if not t:
            return
        m = re.match(rf"({NAMECH}(?:::{NAMECH})*)\s*(:?=)\s*(.+)", t)
        if m and not t.lower().startswith("."):
            name = self.full(m.group(1))
            self.set_symbol(name, self.expr(m.group(3)), "const", where)
            return
        m = re.match(rf"({NAMECH})\s+\.set\s+(.+)", t, re.I)
        if m:
            self.set_symbol(self.full(m.group(1)), self.expr(m.group(2)), "const", where,
                            redefine=True)
            return
        parts = t.split(None, 1)
        word = parts[0]
        rest = parts[1].strip() if len(parts) > 1 else ""
        lw = word.lower()
        if lw.startswith("."):
            self.directive(lw, rest, where, raw, here)
        elif lw in self.macros:
            self.call_macro(lw, rest, where)
        elif word.upper() in OPC:
            self.instruction(word.upper(), rest, where, raw)
        else:
            raise ConvError(f"unknown instruction or macro: {word}")

    def full(self, name):
        if name.startswith("@"):
            return f"{self.last}@{name[1:]}"
        if "::" in name:
            n = name.lstrip(":")
            return n if n in self.globals else self.mod + n
        if not self.scope and name in self.globals:
            return name                         # exported or imported: shared
        return self.mod + "::".join(self.scope + [name])

    def label(self, name, where):
        if name is None:
            self.nunnamed += 1
            full = f"__u{self.nunnamed}"
            self.unnamed.append((self.pc, full))
        else:
            full = self.full(name)
            if not name.startswith("@"):
                self.last = full
        self.set_symbol(full, self.pc, None, where)
        self.pending.append(full)

    def set_symbol(self, name, value, kind, where, redefine=False):
        if name in self.defined and not redefine and self.sym.get(name) != value:
            raise ConvError(f"symbol defined twice: {name}")
        self.defined.add(name)
        self.sym[name] = value
        if kind:
            self.kinds[name] = kind
        if kind == "const":
            self.line_const = name

    def flush_labels(self, kind):
        for n in self.pending:
            if n not in self.kinds or self.kinds[n] != "const":
                self.kinds[n] = kind or self.kinds.get(n, "data")
        self.pending = []

    # ---------------------------------------------------------- directives
    def string(self, s):
        s = s.strip()
        if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
            return s[1:-1]
        raise ConvError(f"a string is needed: {s}")

    def directive(self, d, rest, where, raw, here):
        if d in (".byte", ".byt", ".asciiz"):
            out = bytearray()
            for a in self.split_args(rest) if rest else []:
                if a.startswith('"'):
                    out += self.string(a).encode("latin-1")
                else:
                    out.append(self.expr(a) & 0xFF)
            if d == ".asciiz":
                out.append(0)
            self.data(bytes(out), where, raw)
        elif d in (".word", ".addr"):
            out = bytearray()
            for a in self.split_args(rest):
                v = self.expr(a)
                out += bytes((v & 0xFF, (v >> 8) & 0xFF))
            self.data(bytes(out), where, raw)
        elif d == ".dbyt":
            out = bytearray()
            for a in self.split_args(rest):
                v = self.expr(a)
                out += bytes(((v >> 8) & 0xFF, v & 0xFF))
            self.data(bytes(out), where, raw)
        elif d == ".res":
            a = self.split_args(rest)
            n = self.expr(a[0])
            fill = self.expr(a[1]) & 0xFF if len(a) > 1 else 0
            self.data(bytes([fill]) * n, where, raw)
        elif d == ".incbin":
            a = self.split_args(rest)
            data = open(self.find(self.string(a[0]), here), "rb").read()
            start = self.expr(a[1]) if len(a) > 1 else 0
            size = self.expr(a[2]) if len(a) > 2 else len(data) - start
            self.data(data[start:start + size], where, raw)
        elif d == ".org":
            self.flush_labels("data")
            self.pc = self.expr(rest)
            self.segstate[self.seg][1] = True
        elif d == ".reloc":
            pass
        elif d == ".segment":
            self.flush_labels("data")
            name = self.string(self.split_args(rest)[0]).upper()
            self.switch(name)
        elif d in (".code", ".data", ".rodata", ".bss", ".zeropage"):
            self.flush_labels("data")
            self.switch(d[1:].upper())
        elif d in (".proc", ".scope"):
            name = rest.split()[0] if rest.strip() else f"__s{self.nexp}"
            if d == ".proc":
                self.label(name, where)
            self.scope.append(name)
        elif d in (".endproc", ".endscope"):
            if not self.scope:
                raise ConvError(f"{d} without its opening")
            self.scope.pop()
        elif d == ".define":
            m = re.match(rf"({NAMECH})\s*(.*)", rest)
            self.defines[m.group(1)] = m.group(2).strip()
        elif d in (".error", ".fatal"):
            raise ConvError(f"{d} {rest}")
        elif d in (".assert",):
            a = self.split_args(rest)
            if self.final and self.expr(a[0]) == 0:
                raise ConvError(f".assert failed: {rest}")
        elif d in (".export", ".exportzp", ".global", ".globalzp") and "=" in rest:
            for item in self.split_args(rest):  # .export name = value
                m = re.match(rf"\s*({NAMECH})\s*(?::zp|:abs)?\s*:?=\s*(.+)", item)
                if m:
                    self.set_symbol(m.group(1), self.expr(m.group(2)), "const", where)
        elif d in (".export", ".exportzp", ".import", ".importzp", ".global", ".globalzp",
                   ".autoimport", ".debuginfo", ".feature", ".setcpu", ".p02", ".pc02",
                   ".smart", ".list", ".listbytes", ".out", ".warning", ".linecont",
                   ".case", ".macpack", ".align", ".fileopt", ".fopt", ".charmap", ".local",
                   ".exitmacro", ".exitmac"):
            pass
        else:
            raise ConvError(f"directive not supported: {d}")

    def switch(self, name):
        if name == "LOADADDR":                  # the PRG load address: not in memory
            name = "__LOADADDR"
        if name not in self.segstate:
            if self.cfg and name != "__LOADADDR":
                raise ConvError(f"segment {name} is not in the configuration")
            self.segstate[name] = [0, False, 0]
            self.segsize.setdefault(name, 0)
        self.seg = name

    def data(self, b, where, raw):
        if self.seg == "__LOADADDR":
            return
        s = Stmt(where, raw.strip(), self.pc)
        s.kind = "data"
        s.data = b
        s.labels = list(self.pending)
        s.notes, self.pending_notes = self.pending_notes, []
        self.flush_labels("data")
        self.stmts.append(s)
        self.pc += len(b)

    # ---------------------------------------------------------- instructions
    def instruction(self, op, rest, where, raw):
        modes = OPC[op]
        o, force = self.force(rest.strip())
        expr_text = None
        if op in BRANCHES:
            mode, expr_text = "rel", o
        elif o == "" or o.upper() == "A":
            mode = "acc" if "acc" in modes else "imp"
        elif o.startswith("#"):
            mode, expr_text = "imm", o[1:]
        elif re.fullmatch(r"\((.*),\s*[xX]\)", o):
            mode, expr_text = "izx", re.fullmatch(r"\((.*),\s*[xX]\)", o).group(1)
        elif re.fullmatch(r"\((.*)\)\s*,\s*[yY]", o):
            mode, expr_text = "izy", re.fullmatch(r"\((.*)\)\s*,\s*[yY]", o).group(1)
        elif op == "JMP" and o.startswith("(") and o.endswith(")"):
            mode, expr_text = "ind", o[1:-1]
        else:
            m = re.fullmatch(r"(.*),\s*([xXyY])", o)
            idx = m.group(2).lower() if m else ""
            expr_text = m.group(1) if m else o
            mode = idx                          # "", "x" or "y": zp or absolute below
        value, known = (self.expr(expr_text, need_known=True) if expr_text is not None
                        else (0, True))
        if self.FORWARD_ZP and self.last_exists:
            known = True
        if mode in ("", "x", "y"):
            zp = {"": "zp", "x": "zpx", "y": "zpy"}[mode]
            ab = {"": "abs", "x": "absx", "y": "absy"}[mode]
            if force == "z" or (force is None and known and value < 0x100 and zp in modes):
                mode = zp
            else:
                mode = ab
        if mode not in modes:
            raise ConvError(f"{op} has no {mode} mode")
        s = Stmt(where, raw.strip(), self.pc)
        s.kind, s.op, s.mode, s.value = "ins", op, mode, value & 0xFFFF
        s.render = self.render(expr_text) if expr_text is not None else None
        code = bytearray([modes[mode]])
        if mode == "rel":
            off = (value - (self.pc + 2)) & 0xFFFF
            off = off - 0x10000 if off & 0x8000 else off
            if self.final and not -128 <= off <= 127:
                raise ConvError(f"branch out of range ({off})")
            code.append(off & 0xFF)
        elif SIZE[mode] == 2:
            if self.final and mode != "imm" and value > 0xFF:
                raise ConvError(f"zero page address out of range: {value:#x}")
            code.append(value & 0xFF)
        elif SIZE[mode] == 3:
            code += bytes((value & 0xFF, (value >> 8) & 0xFF))
        s.code = bytes(code)
        s.labels = list(self.pending)
        s.notes, self.pending_notes = self.pending_notes, []
        self.flush_labels("code")
        self.stmts.append(s)
        self.pc += len(code)

    def force(self, o):
        """ca65: a:expr is absolute, z:expr zero page."""
        m = re.match(r"([azfAZF]):(?!:)(.*)", o)
        if m:
            return m.group(2).strip(), m.group(1).lower()
        return o, None

    def render(self, text):
        """The operand as a symbol, a symbol + number or a number: else None."""
        t = text.strip()
        m = re.fullmatch(rf"(@?{NAMECH}(?:::{NAMECH})*)\s*(?:([+-])\s*(\$[0-9A-Fa-f]+|[0-9]+))?", t)
        if m and m.group(1).lower() not in ("a", "x", "y"):
            name = self.lookup_name(m.group(1))
            if name is None:
                return None
            off = 0
            if m.group(2):
                n = m.group(3)
                off = int(n[1:], 16) if n.startswith("$") else int(n)
                off = -off if m.group(2) == "-" else off
            return (name, off)
        return None

    # ---------------------------------------------------------- expressions
    def lookup_name(self, name):
        """The full name of a symbol seen from here (scopes), or None."""
        if name.startswith("@"):
            full = f"{self.last}@{name[1:]}"
            return full if full in self.sym else None
        if "::" in name:
            n = name.lstrip(":")
            if self.mod + n in self.sym:
                return self.mod + n
            return n if n in self.sym and n in self.globals else None
        for k in range(len(self.scope), -1, -1):
            full = self.mod + "::".join(self.scope[:k] + [name])
            if full in self.sym:
                return full
        if name in self.globals and name in self.sym:
            return name
        return None

    def expr(self, text, need_known=False):
        p = self.EXPR(self, text)
        v = p.parse()
        self.last_exists = p.exists
        if need_known:
            return v & 0xFFFF, p.known
        return v & 0xFFFF if v >= 0 else v & 0xFFFF


class _Expr:
    """ca65 expressions (Pratt parser); the other dialects change the tables."""
    BIN = [("||", 1), (".or", 1), ("&&", 2), (".and", 2), (".xor", 2),
           ("==", 3), ("<>", 3), ("<=", 3), (">=", 3), ("=", 3), ("<", 3), (">", 3),
           ("+", 4), ("-", 4), ("|", 4), (".bitor", 4),
           ("*", 5), ("/", 5), (".mod", 5), ("&", 5), (".bitand", 5), ("^", 5),
           (".bitxor", 5), ("<<", 5), (".shl", 5), (">>", 5), (".shr", 5)]

    TOKEN = (r"\s*(\$[0-9A-Fa-f]+|%[01]+|[0-9]+|'(?:[^']|'')'|\"[^\"]*\"|"
             r":[+]+|:[-]+|\.[A-Za-z_]+|::|@?[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_]"
             r"[A-Za-z0-9_]*)*|\|\||&&|<<|>>|<>|<=|>=|==|[-+*/&|^~!<>=(),])")
    OPEN, CLOSE = "(", ")"

    def __init__(self, asm, text):
        self.asm, self.known, self.exists = asm, True, True
        self.toks = self.tokens(text)
        self.i = 0

    @classmethod
    def tokens(cls, s):
        rx = re.compile(cls.TOKEN)
        out, i = [], 0
        s = s.rstrip()
        while i < len(s):
            m = rx.match(s, i)
            if not m:
                raise ConvError(f"invalid expression: {s}")
            out.append(m.group(1))
            i = m.end()
        return out

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else None

    def take(self):
        t = self.peek()
        self.i += 1
        return t

    def parse(self):
        if not self.toks:
            raise ConvError("empty expression")
        v = self.binary(0)
        if self.i != len(self.toks):
            raise ConvError(f"invalid expression near {self.peek()}")
        return v

    def binary(self, minp):
        v = self.unary()
        while True:
            t = self.peek()
            tl = t.lower() if t else None
            prec = dict(self.BIN).get(tl)
            if prec is None or prec <= minp:
                return v
            self.take()
            r = self.binary(prec)
            v = self.apply(tl, v, r)

    def apply(self, o, a, b):
        if o in ("+",):
            return a + b
        if o == "-":
            return a - b
        if o == "*":
            return a * b
        if o in ("/",):
            return a // b if b else 0
        if o == ".mod":
            return a % b if b else 0
        if o in ("&", ".bitand"):
            return a & b
        if o in ("|", ".bitor"):
            return a | b
        if o in ("^", ".bitxor"):
            return a ^ b
        if o in ("<<", ".shl"):
            return a << b
        if o in (">>", ".shr"):
            return a >> b
        if o in ("=", "=="):
            return int(a == b)
        if o == "<>":
            return int(a != b)
        if o == "<":
            return int(a < b)
        if o == ">":
            return int(a > b)
        if o == "<=":
            return int(a <= b)
        if o == ">=":
            return int(a >= b)
        if o in ("&&", ".and"):
            return int(bool(a) and bool(b))
        if o in ("||", ".or"):
            return int(bool(a) or bool(b))
        if o == ".xor":
            return int(bool(a) != bool(b))
        raise ConvError(f"operator {o}")

    def unary(self):
        t = self.take()
        if t is None:
            raise ConvError("incomplete expression")
        tl = t.lower()
        if t == "-":
            return -self.unary()
        if t == "+":
            return self.unary()
        if t in ("~", ".bitnot"):
            return ~self.unary() & 0xFFFF
        if t in ("!", ".not"):
            return int(not self.unary())
        if t == "<" or tl == ".lobyte":
            return self.unary() & 0xFF
        if t == ">" or tl == ".hibyte":
            return (self.unary() >> 8) & 0xFF
        if t == "^" or tl == ".bankbyte":
            return (self.unary() >> 16) & 0xFF
        if t in self.OPEN:
            v = self.binary(0)
            if self.take() not in self.CLOSE:
                raise ConvError("unbalanced parentheses")
            return v
        v = self.special(t, tl)
        if v is not None:
            return v
        if tl == ".defined":
            self.take()
            name = self.take()
            self.take()
            return int(self.asm.lookup_name(name) is not None)
        if t == "*":
            return self.asm.pc
        if t.startswith("$"):
            return int(t[1:], 16)
        if t.startswith("%"):
            return int(t[1:], 2)
        if t[0].isdigit():
            return int(t)
        if t.startswith("'"):
            return ord(t[1])
        if t.startswith('"'):
            return ord(t[1]) if len(t) > 2 else 0
        if t.startswith(":"):
            return self.unnamed(t)
        return self.symbol(t)

    def special(self, t, tl):
        """A term of the dialect (None if not)."""
        return None

    def symbol(self, t):
        name = self.asm.lookup_name(t)
        if name is not None:
            if name in self.asm.zpsyms:         # declared zero page: known as such
                pass
            elif name not in self.asm.defined or name in self.asm.imports:
                self.known = False              # later, or imported: absolute (ca65)
            return self.asm.sym[name]
        if self.asm.final:
            raise ConvError(f"undefined symbol: {t}")
        self.known = self.exists = False
        return 0

    def unnamed(self, t):
        """:+ :++ ... :- :-- ..., from the unnamed labels."""
        n = len(t) - 1
        a = self.asm
        if t[1] == "+":
            later = [x for x in a.unnamed_all() if x[2] > a.nunnamed]
            if len(later) < n:
                if a.final:
                    raise ConvError(f"no unnamed label for {t}")
                self.known = False
                return 0
            return later[n - 1][0]
        before = [x for x in a.unnamed if True]
        if len(before) < n:
            raise ConvError(f"no unnamed label for {t}")
        return before[-n][0]


def _unnamed_all(self):
    """Every unnamed label of the program: from the previous pass for the
    forward ones ((address, name, number))."""
    prev = getattr(self, "_unnamed_prev", [])
    return [(a, n, k + 1) for k, (a, n) in enumerate(prev)]


Ca65.unnamed_all = _unnamed_all
Ca65.EXPR = _Expr

_orig_one_pass = Ca65.one_pass


def _one_pass(self, lines, final):
    _orig_one_pass(self, lines, final)
    self._unnamed_prev = list(self.unnamed)


Ca65.one_pass = _one_pass


# ------------------------------------------------------------ DASM front-end
class _DasmExpr(_Expr):
    TOKEN = (r"\s*(\$[0-9A-Fa-f]+|%[01]+|0[0-7]+|[0-9]+|'.|\"[^\"]*\"|"
             r"\.[A-Za-z_][A-Za-z0-9_]*|[A-Za-z_][A-Za-z0-9_]*|"
             r"\|\||&&|<<|>>|<=|>=|==|!=|[-+*/%&|^~!<>=()\[\].,])")
    OPEN, CLOSE = "([", ")]"
    BIN = [("||", 1), ("&&", 2), ("|", 3), ("^", 4), ("&", 5), ("==", 6), ("=", 6),
           ("!=", 6), ("<", 7), ("<=", 7), (">", 7), (">=", 7), (">>", 8), ("<<", 8),
           ("+", 9), ("-", 9), ("*", 10), ("/", 10), ("%", 10)]

    def apply(self, o, a, b):
        if o == "%":
            return a % b if b else 0
        if o == "!=":
            return int(a != b)
        if o == "^":
            return a ^ b
        return super().apply(o, a, b)

    def special(self, t, tl):
        if t == ".":
            return self.asm.pc
        if re.fullmatch(r"0[0-7]+", t):
            return int(t, 8)
        if t.startswith(".") and len(t) > 1:
            return self.symbol(t)
        return None


class Dasm(Ca65):
    """The subset of DASM described in docs/conv6502.md: labels in column 1, .name
    local to a SUBROUTINE, directives with or without a dot."""
    NAME = "dasm"
    COND = {"if": "if", "ifconst": "ifdef", "ifnconst": "ifndef", "else": "else",
            "endif": "endif", "eif": "endif"}
    BLOCKS = {"mac": (("mac", "macro"), ("endm",), "define_macro"),
              "macro": (("mac", "macro"), ("endm",), "define_macro"),
              "repeat": (("repeat",), ("repend",), "repeat")}
    INCLUDE = {"include"}
    FORWARD_ZP = True           # DASM repeats its passes until the sizes settle
    EXPR = _DasmExpr

    def one_pass(self, lines, final):
        self.sub = "__s0"
        self.rorg = None
        self._force = None
        super().one_pass(lines, final)

    def head(self, text):
        t = text
        if t and not t[0].isspace():            # a label in column 1
            parts = t.split(None, 1)
            t = parts[1] if len(parts) > 1 else ""
        parts = t.split(None, 1)
        if not parts:
            return "", ""
        return parts[0].lower().lstrip("."), (parts[1].strip() if len(parts) > 1 else "")

    def full(self, name):
        return f"{self.sub}{name}" if name.startswith(".") else name

    def lookup_name(self, name):
        n = self.full(name)
        return n if n in self.sym else None

    def force(self, o):
        return o, self._force

    def line(self, text, where, raw, here):
        label = None
        t = text
        if t and not t[0].isspace():
            m = re.match(r"([^\s:=]+):?\s*(.*)", t)
            label, t = m.group(1), m.group(2)
        t = t.strip()
        m = re.match(r"(?i)(=|equ\b|set\b)\s*(.+)", t)
        if label and m:
            kw = m.group(1).lower()
            self.set_symbol(self.full(label), self.expr(m.group(2)), "const", where,
                            redefine=kw == "set")
            return
        if label:
            self.label(label, where)
        if not t:
            return
        parts = t.split(None, 1)
        w = parts[0]
        rest = parts[1].strip() if len(parts) > 1 else ""
        wl = w.lower().lstrip(".")
        base, _, ext = w.partition(".")
        if base.upper() in OPC and w[0] != ".":
            self._force = {"z": "z", "b": "z", "w": "a", "a": "a"}.get(ext.lower())
            self.instruction(base.upper(), rest, where, raw)
            self._force = None
        elif wl in self.macros:
            self.call_macro(wl, rest, where)
        else:
            self.dasm_directive(wl, rest, where, raw, here)

    def dasm_directive(self, d, rest, where, raw, here):
        a = self.split_args(rest) if rest else []
        if d in ("processor", "list", "trace", "echo", "incdir", "eqm"):
            return
        if d == "org":
            self.flush_labels("data")
            self.pc = self.expr(a[0])
        elif d == "rorg":
            self.rorg = (self.pc, self.expr(a[0]))
            self.pc = self.rorg[1]
        elif d == "rend":
            if self.rorg:
                self.pc = self.rorg[0] + (self.pc - self.rorg[1])
                self.rorg = None
        elif d in ("seg", "seg.u"):
            self.flush_labels("data")
            self.switch((rest.strip() or "CODE").upper())
        elif d in ("dc", "dc.b", "byte", "db", ".byte"):
            out = bytearray()
            for x in a:
                if x.startswith('"'):
                    out += self.string(x).encode("latin-1")
                else:
                    out.append(self.expr(x) & 0xFF)
            self.data(bytes(out), where, raw)
        elif d in ("dc.w", "word", "dw"):
            out = bytearray()
            for x in a:
                v = self.expr(x)
                out += bytes((v & 0xFF, (v >> 8) & 0xFF))
            self.data(bytes(out), where, raw)
        elif d in ("dc.l", "long"):
            out = bytearray()
            for x in a:
                v = self.expr(x)
                out += bytes((v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF))
            self.data(bytes(out), where, raw)
        elif d in ("ds", "ds.b", "ds.w", "ds.l"):
            n = self.expr(a[0]) * {"ds": 1, "ds.b": 1, "ds.w": 2, "ds.l": 4}[d]
            fill = self.expr(a[1]) & 0xFF if len(a) > 1 else 0
            self.data(bytes([fill]) * n, where, raw)
        elif d == "hex":
            digits = re.sub(r"\s+", "", rest)
            if len(digits) % 2 or not re.fullmatch(r"[0-9A-Fa-f]*", digits):
                raise ConvError("HEX needs pairs of hexadecimal digits")
            self.data(bytes.fromhex(digits), where, raw)
        elif d == "incbin":
            data = open(self.find(self.string(a[0]), here), "rb").read()
            self.data(data, where, raw)
        elif d == "subroutine":
            self.nexp += 1
            self.sub = f"__s{self.nexp}"
        elif d == "align":
            n = self.expr(a[0])
            fill = self.expr(a[1]) & 0xFF if len(a) > 1 else 0
            pad = (-self.pc) % n if n else 0
            self.data(bytes([fill]) * pad, where, raw)
        elif d == "err":
            raise ConvError("ERR")
        elif d == "end":
            self.ended = True
        else:
            raise ConvError(f"directive or instruction not supported: {d}")

    def define_macro(self, rest, body):
        name = rest.split()[0].lower() if rest.strip() else ""
        if not name:
            raise ConvError("MAC needs a name")
        self.macros[name] = ([], body)

    def call_macro(self, name, rest, where):
        _, body = self.macros[name]
        args = self.split_args(rest) if rest.strip() else []
        out = []
        for w, raw, here in body:
            raw = re.sub(r"\{(\d)\}", lambda m: (rest if m.group(1) == "0" else
                                                  args[int(m.group(1)) - 1]
                                                  if int(m.group(1)) <= len(args) else ""), raw)
            out.append((f"{where} ({name})", raw, here))
        self.depth += 1
        try:
            self.process(out)
        finally:
            self.depth -= 1


# --------------------------------------------------------- beebasm front-end
class _BeebExpr(_Expr):
    TOKEN = (r"\s*(&[0-9A-Fa-f]+|\$[0-9A-Fa-f]+|%[01]+|[0-9]+(?:\.[0-9]+)?|'.'|\"[^\"]*\"|"
             r"[Pp]%|[A-Za-z_][A-Za-z0-9_]*\$?|<<|>>|<>|<=|>=|[-+*/^<>=(),])")
    BIN = [("or", 1), ("eor", 1), ("and", 2), ("=", 3), ("<>", 3), ("<", 3), (">", 3),
           ("<=", 3), (">=", 3), ("+", 4), ("-", 4), ("*", 5), ("/", 5), ("div", 5),
           ("mod", 5), ("<<", 5), (">>", 5), ("^", 6)]
    FUNCS = {"lo": lambda v: v & 0xFF, "hi": lambda v: (v >> 8) & 0xFF,
             "int": int, "abs": abs, "sgn": lambda v: (v > 0) - (v < 0)}

    def apply(self, o, a, b):
        if o == "div":
            return int(a / b) if b else 0
        if o == "mod":
            return int(a - b * int(a / b)) if b else 0
        if o == "/":
            return int(a / b) if b else 0
        if o == "and":
            return a & b
        if o == "or":
            return a | b
        if o == "eor":
            return a ^ b
        if o == "^":
            return a ** b
        if o in ("=", "<>", "<", ">", "<=", ">="):
            return -super().apply(o, a, b)       # TRUE is -1, as in BBC BASIC
        return super().apply(o, a, b)

    def special(self, t, tl):
        if t.startswith("&"):
            return int(t[1:], 16)
        if tl == "p%":
            return self.asm.pc
        if tl == "true":
            return -1
        if tl == "false":
            return 0
        if tl == "not":
            return ~self.unary()
        if re.fullmatch(r"[0-9]+\.[0-9]+", t):
            return int(float(t))
        if tl in self.FUNCS or tl == "asc":
            if self.take() != "(":
                raise ConvError(f"{t} needs (")
            if tl == "asc":
                s = self.take()
                v = ord(s[1]) if s and s.startswith('"') and len(s) > 2 else 0
            else:
                v = self.FUNCS[tl](self.binary(0))
            if self.take() != ")":
                raise ConvError(f"{t}( without )")
            return v
        return None


class Beebasm(Ca65):
    """The subset of beebasm described in docs/conv6502.md: statements separated
    by :, .label, { } and FOR loops as scopes, BBC BASIC expressions."""
    NAME = "beebasm"
    COND = {"if": "if", "elif": "elseif", "else": "else", "endif": "endif"}
    BLOCKS = {"macro": (("macro",), ("endmacro",), "define_macro"),
              "for": (("for",), ("next",), "for_loop")}
    INCLUDE = {"include"}
    FORWARD_ZP = True
    EXPR = _BeebExpr

    def read(self, path, depth=0):
        """Each statement on its own (: separates them; a backslash or ; starts a comment)."""
        out = []
        for where, raw, here in super().read(path, depth):
            if not raw.strip():
                out.append((where, "", here))
            for st in self.statements(raw):
                out.append((where, st, here))
        return out

    @staticmethod
    def statements(raw):
        out, cur, q = [], [], None
        for i, ch in enumerate(raw):
            if q:
                cur.append(ch)
                if ch == q:
                    q = None
                continue
            if ch == '"':
                q = ch
            elif ch in "\\;":                   # a comment: its own statement, with ;
                out.append("".join(cur))
                out.append(";" + raw[i + 1:])
                return [x.strip() for x in out if x.strip()]
            elif ch == ":":
                out.append("".join(cur))
                cur = []
                continue
            elif ch in "{}":
                out += ["".join(cur), ch]
                cur = []
                continue
            cur.append(ch)
        out.append("".join(cur))
        return [x.strip() for x in out if x.strip()]

    @staticmethod
    def strip(raw):
        return raw

    def head(self, text):
        t = text.strip()
        if t.startswith("."):                   # after a label
            parts = t.split(None, 1)
            t = parts[1] if len(parts) > 1 else ""
        m = re.match(r"([A-Za-z_][A-Za-z0-9_$]*)\s*(.*)", t)
        if not m:
            return "", t
        return m.group(1).lower(), m.group(2).strip()

    def one_pass(self, lines, final):
        self.nscope = 0
        super().one_pass(lines, final)

    def lookup_name(self, name):
        name = name.lstrip("*")
        return super().lookup_name(name)

    def line(self, text, where, raw, here):
        t = text.strip()
        if t.startswith(";"):                   # a comment (kept by note())
            return
        if t == "{":
            self.nscope += 1
            self.scope.append(f"__b{self.nscope}")
            return
        if t == "}":
            if not self.scope:
                raise ConvError("} without {")
            self.scope.pop()
            return
        m = re.match(r"\.(\*?[A-Za-z_][A-Za-z0-9_]*)\s*(.*)", t)
        if m:
            name = m.group(1)
            if name.startswith("*"):            # a global label from inside a scope
                saved, self.scope = self.scope, []
                self.label(name[1:], where)
                self.scope = saved
            else:
                self.label(name, where)
            t = m.group(2).strip()
        if not t:
            return
        m = re.match(r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)", t)
        if m and m.group(1).lower() not in ("a",):
            self.set_symbol(self.full(m.group(1)), self.expr(m.group(2)), "const", where,
                            redefine=True)
            return
        w, rest = self.head(t)
        if w.upper() in OPC and len(w) == 3:
            self.instruction(w.upper(), rest, where, raw)
        elif w in self.macros:
            self.call_macro(w, rest, where)
        else:
            self.beeb_directive(w, rest, where, raw, here)

    def beeb_directive(self, d, rest, where, raw, here):
        a = self.split_args(rest) if rest else []
        if d in ("guard", "clear", "print", "randomize", "mapchar", "putfile", "putbasic",
                 "puttext"):
            return
        if d == "cpu":
            if self.expr(a[0]) != 0:
                raise ConvError("CPU 1 (65C02) is not translated")
        elif d == "org":
            self.flush_labels("data")
            self.pc = self.expr(a[0])
        elif d == "save":
            if len(a) >= 3:
                self.src_entry = self.expr(a[3]) if len(a) >= 4 else self.expr(a[1])
        elif d in ("equb", "equs"):
            out = bytearray()
            for x in a:
                if x.startswith('"'):
                    out += self.string(x).encode("latin-1")
                elif x.lower().startswith("chr$("):
                    out.append(self.expr(x[5:-1]) & 0xFF)
                else:
                    out.append(self.expr(x) & 0xFF)
            self.data(bytes(out), where, raw)
        elif d == "equw":
            out = bytearray()
            for x in a:
                v = self.expr(x)
                out += bytes((v & 0xFF, (v >> 8) & 0xFF))
            self.data(bytes(out), where, raw)
        elif d == "equd":
            out = bytearray()
            for x in a:
                v = self.expr(x)
                out += bytes((v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF))
            self.data(bytes(out), where, raw)
        elif d == "skip":
            self.data(bytes(self.expr(a[0])), where, raw)
        elif d == "skipto":
            n = self.expr(a[0]) - self.pc
            if n < 0:
                raise ConvError("SKIPTO backwards")
            self.data(bytes(n), where, raw)
        elif d == "align":
            n = self.expr(a[0])
            self.data(bytes((-self.pc) % n if n else 0), where, raw)
        elif d == "incbin":
            self.data(open(self.find(self.string(a[0]), here), "rb").read(), where, raw)
        elif d == "error":
            raise ConvError(f"ERROR {rest}")
        elif d == "assert":
            if self.final and any(self.expr(x) == 0 for x in a):
                raise ConvError(f"ASSERT failed: {rest}")
        else:
            raise ConvError(f"directive or instruction not supported: {d}")

    def for_loop(self, rest, body):
        a = self.split_args(rest)
        var = a[0].strip()
        first, last = self.expr(a[1]), self.expr(a[2])
        last = last - 0x10000 if last & 0x8000 else last
        step = self.expr(a[3]) if len(a) > 3 else 1
        step = step - 0x10000 if step & 0x8000 else step
        if step == 0:
            raise ConvError("FOR with STEP 0")
        k = first
        while (k <= last) if step > 0 else (k >= last):
            self.nscope += 1
            self.scope.append(f"__f{self.nscope}")
            self.set_symbol(self.full(var), k & 0xFFFF, "const", "", redefine=True)
            self.depth += 1
            try:
                self.process(body)
            finally:
                self.depth -= 1
            self.scope.pop()
            k += step


FRONTENDS = {"ca65": Ca65, "dasm": Dasm, "beebasm": Beebasm}


# ------------------------------------------------------------- the PDP-11
# The support libraries (--support): the file and the routines it gives
SUPPORT = {
    "pet": ("conv6502/pet.s", {"sys_chrout", "sys_getin", "sys_chrin", "sys_stop",
                               "sys_e455", "sys_e62e", "sys_e685", "hwrd6", "hwwr6",
                               "sys_open", "sys_close", "sys_chkin", "sys_chkout",
                               "sys_clrchn", "sys_clall", "sys_load", "sys_save"}),
    "bbc": ("conv6502/bbc.s", {"sys_oswrch", "sys_osasci", "sys_osnewl", "sys_osrdch",
                               "sys_osbyte", "sys_osword", "sys_oscli", "sys_brk",
                               "hwrd6", "hwwr6", "sys_osfile", "sys_osfind", "sys_osbget",
                               "sys_osbput", "sys_osargs", "sys_osgbpb"}),
}


class Translator:
    def __init__(self, stmts, sym, kinds, base, size, platform, source, code_org=0o1000,
                 entry=None):
        self.stmts = stmts
        self.sym = sym
        self.kinds = kinds
        self.base, self.size = base, size
        self.plat = PLATFORMS[platform]
        self.platform = platform
        self.source = source
        self.code_org = code_org
        self.entry = entry
        self.out = []
        self.names = {}
        self.used_helpers = set()
        self.sys_used = {}
        self.hw_used = False
        self.notes = []
        self.support = False            # --support: the platform's library
        self.real = False               # --real-returns: 6502 addresses on the stack
        self.zp_wrap = True             # zp,X and zp,Y stay in the zero page (--no-zp-wrap)
        self.cc_carry = False           # the PDP-11 C is the borrow of a CMPB (BCC/BCS)
        self.fused_until = -1           # the last branch that reads the flags of a CMPB
        self.cur_k = -1
        self.fold, self.cin = set(), {}
        self.todo = {}                  # system calls left to the programmer
        self.sym_notes = {}             # constant -> its comment (from the front-end)
        self.tail_notes = []            # comments after the last statement

    # ---------------------------------------------------------- names
    def name(self, full, code=False):
        """An asm11 name for a 6502 symbol: _name (its value), c_name (its code)."""
        if full not in self.names:
            n = re.sub(r"::", ".", full)
            n = n.replace("@", "$")
            n = re.sub(r"[^A-Za-z0-9_$.]", "_", n)
            n = n.lstrip("_") or "u"
            if full.startswith("__u"):
                n = "u" + full[3:]
            taken = {v.upper() for v in self.names.values()}
            cand, k = n, 1
            while cand.upper() in taken:
                k += 1
                cand = f"{n}_{k}"
            self.names[full] = cand
        return ("c_" if code else "_") + self.names[full]

    # ---------------------------------------------------------- analysis
    def analyse(self):
        self.ins = [s for s in self.stmts if s.kind == "ins"]
        self.by_addr = {s.addr: k for k, s in enumerate(self.ins)}
        self.code_ranges = [(s.addr, s.addr + len(s.code)) for s in self.ins]
        self.targets = set()
        for s in self.ins:
            t = self.target(s)
            if t is not None:
                self.targets.add(t)
        for s in self.ins:                      # labelled instructions may be targets
            if s.labels:
                self.targets.add(self.by_addr[s.addr])
        self.targets.add(self.entry_index())
        pos = {id(st): i for i, st in enumerate(self.stmts)}
        if self.real:                           # RTS finds them by their 6502 address
            for k, st in enumerate(self.ins):
                if st.op == "JSR" and st.addr + 3 in self.by_addr:
                    self.targets.add(self.by_addr[st.addr + 3])
                i = pos[id(st)]
                if i and self.stmts[i - 1].kind == "data":
                    self.targets.add(k)
        self.retwarn = {}                       # instruction -> why (no --real-returns)
        for k, st in enumerate(self.ins):
            if st.op != "JSR" or st.value not in self.by_addr:
                continue
            i = pos[id(st)] + 1
            if i < len(self.stmts) and self.stmts[i].kind == "data":
                self.retwarn[k] = "data after the JSR: its routine reads them"
            t = self.by_addr[st.value]
            for j, r in enumerate(self.ins[t:t + 6]):
                if r.op in ("PHA", "PHP", "JSR", "RTS", "RTI", "JMP", "BRK"):
                    break
                if r.op == "PLA":
                    self.retwarn[t] = "this routine takes its return address (PLA)"
                    break
                if r.op == "TSX" and any(q.mode in ("absx", "zpx") and 0x101 <= q.value <= 0x103
                                         for q in self.ins[t + j + 1:t + j + 5]):
                    self.retwarn[t] = "this routine reads its return address (TSX)"
                    break
        if self.real:
            self.retwarn = {}
        self.uses_v = any(s.op in ("BVC", "BVS", "PHP", "BRK") for s in self.ins)
        self.uses_d = any(s.op == "SED" for s in self.ins)
        # the code bytes go to the 6502 memory too if the program reads or writes them
        self.selfmod = set()
        code = [(a, b) for a, b in self.code_ranges]

        def in_code(v):
            return any(a <= v < b for a, b in code)
        self.code_in_memory = False
        for k, s in enumerate(self.ins):
            if s.mode in ("zp", "abs", "absx", "absy") and s.op not in ("JMP", "JSR") \
                    and in_code(s.value):
                self.code_in_memory = True
                if s.op in ("STA", "STX", "STY", "INC", "DEC", "ASL", "LSR", "ROL", "ROR"):
                    self.selfmod.add(k)
        self.liveness()

    def target(self, s):
        """Index of the instruction a branch, JMP or JSR goes to (inside the program)."""
        if s.op in BRANCHES or (s.op in ("JMP", "JSR") and s.mode == "abs"):
            return self.by_addr.get(s.value)
        return None

    FLAGS = ("NZ", "C", "V")

    def reads_writes(self, s):
        op = s.op
        allf = {"NZ", "C", "V"}
        if op in ("BEQ", "BNE", "BMI", "BPL"):
            return {"NZ"}, set()
        if op in ("BCC", "BCS"):
            return {"C"}, set()
        if op in ("BVC", "BVS"):
            return {"V"}, set()
        if op in ("ADC", "SBC"):
            return {"C"}, allf
        if op in ("ROL", "ROR"):
            return {"C"}, {"NZ", "C"}
        if op in ("ASL", "LSR", "CMP", "CPX", "CPY"):
            return set(), {"NZ", "C"}
        if op == "BIT":
            return set(), {"NZ", "V"}
        if op in ("CLC", "SEC"):
            return set(), {"C"}
        if op == "CLV":
            return set(), {"V"}
        if op in ("PLP", "RTI"):
            return set(), allf
        if op in ("PHP", "BRK", "JSR", "RTS") or (op == "JMP" and (s.mode == "ind" or
                                                                    self.target(s) is None)):
            return allf, set()
        if op in ("LDA", "LDX", "LDY", "TAX", "TAY", "TXA", "TYA", "TSX", "PLA", "INX",
                  "INY", "DEX", "DEY", "INC", "DEC", "AND", "ORA", "EOR"):
            return set(), {"NZ"}
        return set(), set()

    def successors(self, k):
        s = self.ins[k]
        nxt = [k + 1] if k + 1 < len(self.ins) and self.ins[k + 1].addr == s.addr + len(s.code) else []
        if s.op in BRANCHES:
            t = self.target(s)
            return nxt + ([t] if t is not None else [None])
        if s.op == "JMP":
            t = self.target(s)
            return [t] if t is not None else []
        if s.op in ("RTS", "RTI", "BRK"):
            return []
        if s.op == "JSR":
            return nxt
        return nxt if nxt else [None]           # falls into data: unknown

    def calls_known(self):
        """Do the program's RTS go back only to its own JSRs? Then the flags wanted
        after a RTS are those wanted after some JSR (and a JSR wants what its routine
        wants). Not when code addresses may be taken (data, immediates, vectors), with
        JMP (ind), routines that handle their return address, or --real-returns."""
        if self.real or self.retwarn:
            return False
        for k, s in enumerate(self.ins):
            if s.op == "JMP" and s.mode == "ind":
                return False
            if s.op == "JSR" and s.value in self.by_addr and not (
                    k + 1 < len(self.ins) and self.ins[k + 1].addr == s.addr + 3):
                return False
        code = {n.lower() for s in self.ins for n in s.labels}
        for st in self.stmts:
            if st.kind == "ins" and (st.op in BRANCHES or st.op in ("JMP", "JSR")):
                continue
            text = re.sub(r'"[^"]*"|\'[^\']*\'', "", st.text)
            text = re.split(r"[;\\]", text)[0]
            names = {w.lower() for w in re.findall(r"[@.A-Za-z_][\w.@]*", text)}
            if (names - {n.lower() for n in st.labels}) & code:
                return False
        return True

    def liveness(self):
        n = len(self.ins)
        self.ipa = self.calls_known()
        rw = [self.reads_writes(s) for s in self.ins]
        succ = [self.successors(k) for k in range(n)]
        if self.ipa:                            # a JSR goes on in its routine, a RTS
            sites = []                          # after every JSR
            for k, s in enumerate(self.ins):
                if s.op == "JSR" and s.value in self.by_addr:
                    succ[k] = [self.by_addr[s.value]]
                    rw[k] = (set(), set())
                    sites.append(k + 1)
            for k, s in enumerate(self.ins):
                if s.op == "RTS":
                    succ[k] = sites
                    rw[k] = (set(), set())
        allf = {"NZ", "C", "V"}
        live_in = [set() for _ in range(n)]
        live_out = [set() for _ in range(n)]
        changed = True
        while changed:
            changed = False
            for k in range(n - 1, -1, -1):
                out = set()
                for t in succ[k]:
                    out |= allf if t is None else live_in[t]
                inn = rw[k][0] | (out - rw[k][1])
                if out != live_out[k] or inn != live_in[k]:
                    live_out[k], live_in[k] = out, inn
                    changed = True
        if not self.uses_v:
            for s in live_out + live_in:
                s.discard("V")
        self.live_out, self.live_in = live_out, live_in
        self.carry_folds()

    def adjacent(self, k):
        """Is instruction k + 1 right after k, and not reached from elsewhere?"""
        return (k + 1 < len(self.ins) and (k + 1) not in self.targets and
                self.ins[k + 1].addr == self.ins[k].addr + len(self.ins[k].code))

    def carry_folds(self):
        """CLC or SEC whose carry only an ADC or SBC further down the same straight
        code reads: the constant goes into the ADC/SBC and the CLC/SEC emits nothing."""
        self.fold, self.cin = set(), {}
        if self.uses_d:
            return
        for k, s in enumerate(self.ins):
            if s.op not in ("CLC", "SEC"):
                continue
            j = k
            while self.adjacent(j):
                j += 1
                r, w = self.reads_writes(self.ins[j])
                if self.ins[j].op in ("ADC", "SBC"):
                    self.fold.add(k)
                    self.cin[j] = 1 if s.op == "SEC" else 0
                    break
                if "C" in r or "C" in w or self.ins[j].op in BRANCHES or \
                        self.ins[j].op in ("JMP", "JSR", "RTS", "RTI", "BRK"):
                    break

    def branch_run(self, k):
        """The branches right after the compare k that can read the PDP-11 flags of a
        CMPB (C as a borrow): some BCC/BCS among them, and no C or N/Z wanted after."""
        run, j = [], k
        while self.adjacent(j) and self.ins[j + 1].op in ("BCC", "BCS", "BEQ", "BNE", "BMI", "BPL"):
            j += 1
            run.append(j)
        if not any(self.ins[i].op in ("BCC", "BCS") for i in run):
            return None
        for i in run:
            t = self.target(self.ins[i])
            if t is None or self.live_in[t] & {"C", "NZ"}:
                return None
        last = run[-1]
        if last + 1 >= len(self.ins) or self.live_in[last + 1] & {"C", "NZ"}:
            return None
        if self.ins[last + 1].addr != self.ins[last].addr + len(self.ins[last].code):
            return None
        return run

    # ---------------------------------------------------------- output
    def emit(self, line=""):
        self.out.append(line)

    def ins_line(self, text, comment=""):
        self.out.append(f"        {text:<24}{('; ' + comment) if comment else ''}".rstrip())

    def hexv(self, v):
        return f"0x{v & 0xFFFF:X}"

    def addr_text(self, s, delta=0):
        """The 6502 address of the operand as asm11 text (a symbol when simple)."""
        if s.render and delta == 0:
            name, off = s.render
            if self.kinds.get(name) != "code":
                t = self.name(name)
                return t + (f"+{self.hexv(off)}" if off > 0 else f"-{self.hexv(-off)}" if off < 0 else "")
        return self.hexv((s.value + delta) & 0xFFFF)

    def is_hw(self, s):
        return s.mode in ("abs", "absx", "absy") and s.value >= self.size

    def mem(self, s, delta=0):
        """Setup lines and the operand for the memory byte of s."""
        a = self.addr_text(s, delta)
        m = s.mode
        if m in ("zp", "abs"):
            return [], f"@#B6+{a}"
        if m in ("zpx", "zpy"):                 # (zp + index) & $FF, as the 6502
            r = "r1" if m == "zpx" else "r2"
            if not self.zp_wrap:                # (--no-zp-wrap: as an absolute,X)
                return [], f"B6+{a}({r})"
            return [f"mov {r}, r5", f"add #{a}, r5", "bic #177400, r5"], "B6(r5)"
        if m == "absx":
            return [], f"B6+{a}(r1)"
        if m == "absy":
            return [], f"B6+{a}(r2)"
        if m == "izx":
            return ["clr r5", f"bisb B6+{self.addr_text(s, 1) if not s.render else a + '+1'}(r1), r5",
                    "swab r5", f"bisb B6+{a}(r1), r5"], "B6(r5)"
        if m == "izy":
            if s.value % 2 == 0:                # (an even pointer: one word, as both
                return [f"mov @#B6+{a}, r5", "add r2, r5"], "B6(r5)"    # are little-endian)
            a1 = (a + "+1") if s.render else self.hexv(s.value + 1)
            return ["clr r5", f"bisb @#B6+{a1}, r5", "swab r5", f"bisb @#B6+{a}, r5",
                    "add r2, r5"], "B6(r5)"
        raise ConvError(f"mode {m}")

    def hw_name(self, v):
        for a, n in sorted(self.plat["hw"].items(), reverse=True):
            if v >= a:
                return n
        return "hardware"

    def src(self, s):
        """Setup lines and an operand that reads the byte (or #n)."""
        if s.mode == "imm":
            return [], f"#{self.imm(s)}"
        if self.is_hw(s):
            self.hw_used = True
            note = f"*** {self.hw_name(s.value)} ${s.value:04X}: hwrd6"
            lines = [f"mov #{self.hexv(s.value)}, r5"]
            if s.mode in ("zpx", "absx"):
                lines.append("add r1, r5")
            elif s.mode in ("zpy", "absy"):
                lines.append("add r2, r5")
            lines.append(("jsr pc, hwrd6", note))
            return lines, "r5"
        return self.mem(s)

    def imm(self, s):
        if s.render and self.kinds.get(s.render[0]) == "const" and not s.render[1] and s.value < 0x100:
            return self.name(s.render[0])
        return self.hexv(s.value & 0xFF)

    def put(self, lines):
        for ln in lines:
            if isinstance(ln, tuple):
                self.ins_line(ln[0], ln[1])
            else:
                self.ins_line(ln)

    # ---------------------------------------------------------- translate
    def translate(self):
        self.analyse()
        p = self.plat
        self.emit(f"; {os.path.basename(self.source)}, converted by tools/conv6502.py "
                  f"(platform {self.platform})")
        self.emit("; Every 6502 instruction is a comment followed by its PDP-11 code.")
        self.emit("; R0 = A, R1 = X, R2 = Y, R3 = N and Z, R4 = C, R5 scratch;")
        self.emit("; v6 = V, i6 = I, d6 = D, s6 = the next free byte of the 6502 stack.")
        self.emit("; Lines with *** need a hand: system calls and hardware.")
        self.emit("")
        self.emit(f"B6 = {self.hexv(self.base)}                   ; the 6502 memory "
                  f"(${0:04X}-${self.size - 1:04X})")
        self.emit(f"M6 = {self.hexv(self.size)}                   ; its size")
        self.emit("")
        consts = sorted(n for n in self.sym if self.kinds.get(n) == "const")
        if consts:
            self.emit("; ---- constants")
            for n in consts:
                c = self.sym_notes.get(n, "")
                d = f"{self.name(n)} = {self.hexv(self.sym[n])}"
                self.emit(f"{d:<31} {c}".rstrip() if c else d)
            self.emit("")
        self.emit("; ---- labels (their 6502 addresses)")
        for s in self.stmts:
            for n in s.labels:
                self.emit(f"{self.name(n)} = {self.hexv(self.sym[n])}")
        self.emit("")
        self.emit(f"        . = {self.code_org:o}")
        entry = self.entry_index()
        if self.support:                        # no interrupt until the library's
            self.emit("start6: mtps #340               ; vectors are in place")
            self.ins_line("mov #1000, sp")
            self.ins_line("jsr pc, sup_init", f"(the support: {SUPPORT[self.platform][0]})")
            self.ins_line("mov #B6+0x1FF, s6", "S = $FF")
        else:
            self.emit("start6: mov #B6+0x1FF, s6      ; S = $FF")
        for r in ("r0", "r1", "r2", "r3", "r4"):
            self.ins_line(f"clr {r}")
        self.ins_line("clr v6")
        self.ins_line("clr i6")
        self.ins_line("clr d6")
        if self.support:                        # called as from BASIC: its RTS ends
            self.used_helpers |= {"pret6", "rts6", "jmpi6", "rti6", "plp6", "php6"}
            self.ins_line("mov #exit6, r5")
            self.ins_line("jsr pc, pret6")
            self.ins_line(f"jmp {self.code_label(entry)}")
            self.emit("exit6:  jmp sup_exit")
        else:
            self.ins_line(f"jmp {self.code_label(entry)}")
        self.emit("")
        self.nz, self.nzcc = "r3", False
        self.local = 0
        k = 0
        for s in self.stmts:
            if s.kind != "ins":
                continue
            self.one(k, s)
            k += 1
        for n in self.tail_notes:
            self.emit(n)
        self.emit("")
        self.helpers()
        self.emit("")
        self.emit("        .iif gt <.-B6>, .error the PDP-11 code reaches the 6502 memory (--base)")
        self.data()
        self.emit("        .end start6")
        return "\n".join(self.out) + "\n"

    def entry_index(self):
        if self.entry is not None:
            v = self.entry
            if v not in self.by_addr:
                raise ConvError(f"no instruction at the entry address ${v:04X}")
            return self.by_addr[v]
        if not self.ins:
            raise ConvError("no instructions")
        return 0

    def code_label(self, k):
        s = self.ins[k]
        names = [n for n in s.labels]
        if names:
            return self.name(names[0], code=True)
        return f"c_a{s.addr:04X}"

    def new_local(self):
        self.local += 1
        return f"{self.local}$"

    def put_notes(self, s):
        for n in s.notes:
            if n == "" and self.out and self.out[-1] == "":
                continue
            self.emit(n)

    def one(self, k, s):
        self.put_notes(s)
        if k in self.targets or s.labels:
            for n in s.labels:
                self.emit(f"{self.name(n, code=True)}:")
            if not s.labels:
                self.emit(f"c_a{s.addr:04X}:")
            self.nz, self.nzcc = "r3", False
            self.local = 0
        self.emit(f"; {s.text}")
        live = self.live_out[k]
        nxt = self.ins[k + 1] if k + 1 < len(self.ins) else None
        fast = (nxt is not None and nxt.op in ("BEQ", "BNE", "BMI", "BPL") and
                (k + 1) not in self.targets and "NZ" not in self.live_out[k + 1] and
                nxt.addr == s.addr + len(s.code))
        self.fast = fast
        self.cur_k = k
        if not (s.op in BRANCHES and k <= self.fused_until):
            self.cc_carry = False
        if k in self.retwarn:
            self.emit(f"        ; *** {self.retwarn[k]}: convert with --real-returns")
            self.notes.append(f"{s.where}: {self.retwarn[k]} (--real-returns)")
        if k in self.selfmod:
            self.emit(f"        ; *** it writes into the code (${s.value:04X}): "
                      "the translation does not change")
            self.notes.append(f"{s.where}: {s.op} into the code (${s.value:04X})")
        getattr(self, "op_" + s.op.lower(), self.op_generic)(s, live)
        # N and Z into R3 when someone may read them later
        if "NZ" in self.reads_writes(s)[1] and "NZ" in live and not self.fast and self.nz != "r3":
            self.materialize()

    def materialize(self):
        src = self.nz
        if src in ("r0", "r1", "r2", "r5") or src.startswith(("@", "B6")):
            self.ins_line(f"movb {src}, r3")
            self.nz, self.nzcc = "r3", True     # (MOVB: the flags of the byte)
        else:
            self.nz, self.nzcc = "r3", False

    def set_nz(self, src, cc):
        self.nz, self.nzcc = src, cc

    # ---- loads, stores, transfers
    def load(self, reg, s):
        lines, op = self.src(s)
        self.put(lines)
        if op.startswith("#"):
            self.ins_line(f"clr {reg}" if s.value & 0xFF == 0 else f"mov {op}, {reg}")
            self.set_nz(reg, False)
        elif op == "r5":
            self.ins_line(f"mov r5, {reg}")
            self.set_nz(reg, False)
        else:
            self.ins_line(f"clr {reg}")
            self.ins_line(f"bisb {op}, {reg}")
            self.set_nz(reg, True)

    def op_lda(self, s, live):
        self.load("r0", s)

    def op_ldx(self, s, live):
        self.load("r1", s)

    def op_ldy(self, s, live):
        self.load("r2", s)

    def store(self, reg, s):
        if self.is_hw(s):
            self.hw_used = True
            self.ins_line(f"movb {reg}, hwv6")
            self.ins_line(f"mov #{self.hexv(s.value)}, r5")
            if s.mode in ("zpx", "absx"):
                self.ins_line("add r1, r5")
            elif s.mode in ("zpy", "absy"):
                self.ins_line("add r2, r5")
            self.ins_line("jsr pc, hwwr6", f"*** {self.hw_name(s.value)} ${s.value:04X}: hwwr6")
            return
        lines, op = self.mem(s)
        self.put(lines)
        self.ins_line(f"movb {reg}, {op}")
        if self.nz == "r5":                     # (the scratch register is gone)
            pass

    def op_sta(self, s, live):
        self.store("r0", s)

    def op_stx(self, s, live):
        self.store("r1", s)

    def op_sty(self, s, live):
        self.store("r2", s)

    def transfer(self, a, b):
        self.ins_line(f"mov {a}, {b}")
        self.set_nz(b, False)

    def op_tax(self, s, live):
        self.transfer("r0", "r1")

    def op_tay(self, s, live):
        self.transfer("r0", "r2")

    def op_txa(self, s, live):
        self.transfer("r1", "r0")

    def op_tya(self, s, live):
        self.transfer("r2", "r0")

    def op_tsx(self, s, live):
        self.ins_line("mov s6, r1")
        self.ins_line("sub #B6+0x100, r1")
        self.set_nz("r1", False)

    def op_txs(self, s, live):
        self.ins_line("mov r1, s6")
        self.ins_line("add #B6+0x100, s6")

    # ---- increments
    def op_inx(self, s, live):
        self.ins_line("incb r1")
        self.set_nz("r1", True)

    def op_dex(self, s, live):
        self.ins_line("decb r1")
        self.set_nz("r1", True)

    def op_iny(self, s, live):
        self.ins_line("incb r2")
        self.set_nz("r2", True)

    def op_dey(self, s, live):
        self.ins_line("decb r2")
        self.set_nz("r2", True)

    def rmw(self, s, ops, live):
        """A read-modify-write of memory (or of the hardware, through hwv6)."""
        if self.is_hw(s):
            lines, _ = self.src(s)
            self.put(lines)
            self.ins_line("movb r5, hwv6")
            ops("hwv6")
            self.store_hw_back(s)
            self.nz = "hwv6"
            self.ins_line("movb hwv6, r3")
            self.nz, self.nzcc = "r3", False
            return
        lines, op = self.mem(s)
        self.put(lines)
        ops(op)
        if op.startswith("B6(r5)"):             # (R5 may change before it is needed)
            if "NZ" in live:
                self.ins_line(f"movb {op}, r3")
            self.nz, self.nzcc = "r3", False

    def store_hw_back(self, s):
        self.ins_line(f"mov #{self.hexv(s.value)}, r5")
        if s.mode in ("zpx", "absx"):
            self.ins_line("add r1, r5")
        self.ins_line("jsr pc, hwwr6", f"*** {self.hw_name(s.value)} ${s.value:04X}: hwwr6")

    def op_inc(self, s, live):
        def f(op):
            self.ins_line(f"incb {op}")
            self.set_nz(op, True)
        self.rmw(s, f, live)

    def op_dec(self, s, live):
        def f(op):
            self.ins_line(f"decb {op}")
            self.set_nz(op, True)
        self.rmw(s, f, live)

    # ---- logic
    def op_ora(self, s, live):
        lines, op = self.src(s)
        self.put(lines)
        self.ins_line(f"bisb {op}, r0")
        self.set_nz("r0", True)

    def op_and(self, s, live):
        if s.mode == "imm":
            self.ins_line(f"bic #{self.hexv(~s.value & 0xFF)}, r0")
        else:
            lines, op = self.src(s)
            self.put(lines)
            self.byte_r5(op)
            self.ins_line("com r5")
            self.ins_line("bic r5, r0")
        self.set_nz("r0", False)

    def op_eor(self, s, live):
        lines, op = self.src(s)
        self.put(lines)
        self.byte_r5(op)
        self.ins_line("xor r5, r0")
        self.set_nz("r0", False)

    def operand_r5(self, s):
        """The operand byte, zero-extended, in R5."""
        lines, op = self.src(s)
        self.put(lines)
        self.byte_r5(op)

    def byte_r5(self, op):
        if op.startswith("#"):
            self.ins_line(f"mov {op}, r5")
        elif "r5" in op and op != "r5":         # (its address is in R5)
            self.ins_line(f"movb {op}, r5")
            self.ins_line("bic #177400, r5")
        elif op != "r5":
            self.ins_line("clr r5")
            self.ins_line(f"bisb {op}, r5")

    # ---- arithmetic
    def op_adc(self, s, live):
        self.add_sub(s, live, False)

    def op_sbc(self, s, live):
        self.add_sub(s, live, True)

    def add_sub(self, s, live, sub):
        """ADC; SBC is an ADC of the complemented operand (as in the 6502): A + M + C,
        C = bit 8, V = (A ^ result) & (M ^ result) & 80. The carry in is R4, or the
        constant of a CLC/SEC folded into it."""
        if self.uses_d:                         # binary or decimal, by D (adc6/sbc6)
            self.operand_r5(s)
            h = "sbc6" if sub else "adc6"
            self.used_helpers.add(h)
            self.ins_line(f"jsr pc, {h}")
            self.set_nz("r0", False)
            return
        v = "V" in live
        cin = self.cin.get(self.cur_k)
        if s.mode == "imm" and not v:
            n = (~s.value if sub else s.value) & 0xFF
            if cin is None:
                self.ins_line("add r4, r0")
            if cin is None and not sub:
                self.ins_line(f"add #{self.imm(s)}, r0")
            elif n + (cin or 0):
                self.ins_line(f"add #{self.hexv(n + (cin or 0))}, r0")
        else:
            self.operand_r5(s)
            if sub:
                self.ins_line("comb r5")
            if v:
                self.ins_line("mov r0, -(sp)")  # A, for V
            if cin is None:
                self.ins_line("add r4, r0")
            elif cin:
                self.ins_line("inc r0")
            self.ins_line("add r5, r0")
        if "C" in live and not v:               # C = bit 8, and A without it
            self.ins_line("mov r0, r4")
            self.ins_line("clrb r4")
            self.ins_line("sub r4, r0")
            self.ins_line("swab r4")
            self.set_nz("r0", False)
            return
        if "C" in live:                         # C = bit 8
            self.ins_line("mov r0, r4")
            self.ins_line("clrb r4")
            self.ins_line("swab r4")
        if v:
            self.ins_line("xor r0, (sp)")
            self.ins_line("xor r0, r5")
            self.ins_line("com r5")
            self.ins_line("bic r5, (sp)")
            self.ins_line("mov (sp)+, v6")
            self.ins_line("bic #177577, v6")
        self.ins_line("bic #177400, r0")
        self.set_nz("r0", False)

    def compare(self, reg, s, live):
        run = self.branch_run(self.cur_k)
        if run or (self.fast and "C" not in live):
            # CMPB: N and Z of the byte as the 6502, and C = borrow (the 6502's, inverted),
            # for the branches right after
            lines, op = self.src(s)
            self.put(lines)
            self.ins_line(f"cmpb {reg}, {op}")
            self.set_nz("cc", True)
            if run:
                self.cc_carry, self.fused_until, self.fast = True, run[-1], True
            return
        if "NZ" not in live:
            if "C" in live or self.is_hw(s):
                lines, op = self.src(s)
                self.put(lines)
                self.ins_line(f"cmpb {reg}, {op}")
                if "C" in live:
                    self.ins_line("mov #1, r4")
                    self.ins_line("sbc r4")     # C = 1 - borrow
            self.set_nz("r3", False)
            return
        lines, op = self.src(s)
        self.put(lines)
        if op.startswith("#"):
            self.ins_line(f"mov {reg}, r3")
            self.ins_line(f"sub {op}, r3")
        else:
            self.byte_r5(op)
            self.ins_line(f"mov {reg}, r3")
            self.ins_line("sub r5, r3")
        if "C" in live:
            self.ins_line("mov #1, r4")
            self.ins_line("sbc r4")             # C = 1 - borrow
        if "NZ" in live:
            self.ins_line("movb r3, r3")        # N from bit 7
        self.set_nz("r3", False)

    def op_cmp(self, s, live):
        self.compare("r0", s, live)

    def op_cpx(self, s, live):
        self.compare("r1", s, live)

    def op_cpy(self, s, live):
        self.compare("r2", s, live)

    def op_bit(self, s, live):
        lines, op = self.src(s)
        self.put(lines)
        nxt = self.ins[self.ins.index(s) + 1] if self.fast else None
        if self.fast and nxt.op in ("BEQ", "BNE"):
            self.ins_line(f"bitb {op}, r0")
            self.set_nz("cc", True)
        elif self.fast:
            self.ins_line(f"tstb {op}")             # N from the memory byte
            self.set_nz("cc", True)
        elif "NZ" in live:
            a, b = self.new_local(), self.new_local()
            self.ins_line("clr r3")
            self.ins_line(f"bitb {op}, r0")         # Z = (A & M) == 0
            self.ins_line(f"beq {a}")
            self.ins_line("inc r3")
            self.emit(f"{a}:")
            self.ins_line(f"tstb {op}")             # N = bit 7 of M
            self.ins_line(f"bpl {b}")
            self.ins_line("bis #100000, r3")
            self.emit(f"{b}:")
            self.set_nz("r3", False)
        if "V" in live:
            c = self.new_local()
            self.ins_line("clr v6")
            self.ins_line(f"bitb #100, {op}")       # V = bit 6 of M
            self.ins_line(f"beq {c}")
            self.ins_line("inc v6")
            self.emit(f"{c}:")

    # ---- shifts
    def shift(self, s, live, first, opc, carry_in):
        def f(op):
            c = "C" in live
            if carry_in:
                self.ins_line("asr r4")             # C from R4 (and R4 = 0)
            elif c:
                self.ins_line("clr r4")             # (and C = 0)
            elif first == "lsr":
                self.ins_line("clc")
            self.ins_line(f"{opc} {op}")
            if c:
                self.ins_line("adc r4")
                self.set_nz(op, False)
            else:
                self.set_nz(op, True)
        if s.mode == "acc":
            f("r0")
            if self.nz == "r0":
                pass
            return
        self.rmw(s, f, live)

    def op_asl(self, s, live):
        self.shift(s, live, "asl", "aslb", False)

    def op_lsr(self, s, live):
        self.shift(s, live, "lsr", "rorb", False)

    def op_rol(self, s, live):
        self.shift(s, live, "rol", "rolb", True)

    def op_ror(self, s, live):
        self.shift(s, live, "ror", "rorb", True)

    # ---- flags
    def op_clc(self, s, live):
        if self.cur_k in self.fold:
            self.ins_line("", "(into the ADC/SBC below)")
        elif "C" in live:
            self.ins_line("clr r4")

    def op_sec(self, s, live):
        if self.cur_k in self.fold:
            self.ins_line("", "(into the ADC/SBC below)")
        elif "C" in live:
            self.ins_line("mov #1, r4")

    def op_clv(self, s, live):
        if "V" in live:
            self.ins_line("clr v6")

    def op_cld(self, s, live):
        if self.uses_d:
            self.ins_line("clr d6")

    def op_sed(self, s, live):
        self.ins_line("mov #10, d6")

    def op_cli(self, s, live):
        self.ins_line("clr i6", "(only the flag: interrupts are not translated)")

    def op_sei(self, s, live):
        self.ins_line("mov #4, i6", "(only the flag: interrupts are not translated)")

    def op_nop(self, s, live):
        pass

    # ---- stack
    def op_pha(self, s, live):
        self.ins_line("movb r0, @s6")
        self.ins_line("dec s6")

    def op_pla(self, s, live):
        self.ins_line("inc s6")
        self.ins_line("clr r0")
        self.ins_line("bisb @s6, r0")
        self.set_nz("r0", True)

    def op_php(self, s, live):
        self.used_helpers.add("php6")
        self.ins_line("jsr pc, php6")

    def op_plp(self, s, live):
        self.used_helpers.add("plp6")
        self.ins_line("jsr pc, plp6")
        self.set_nz("r3", False)

    # ---- control
    def branch_to(self, s):
        k = self.by_addr.get(s.value)
        if k is None:
            raise ConvError(f"{s.where}: the target ${s.value:04X} is not an instruction")
        return self.code_label(k)

    def op_branch(self, s, live):
        t = self.branch_to(s)
        op = s.op
        if op in ("BCC", "BCS") and self.cc_carry:  # after a CMPB: the borrow
            self.ins_line(f"{'jlo' if op == 'BCC' else 'jhis'} {t}")
            return
        if op in ("BCC", "BCS"):
            self.ins_line("tst r4")
            self.ins_line(f"{'jeq' if op == 'BCC' else 'jne'} {t}")
            return
        if op in ("BVC", "BVS"):
            self.ins_line("tst v6")
            self.ins_line(f"{'jeq' if op == 'BVC' else 'jne'} {t}")
            return
        j = {"BEQ": "jeq", "BNE": "jne", "BMI": "jmi", "BPL": "jpl"}[op]
        if self.nz == "cc" or self.nzcc:
            pass                                    # the PDP-11 flags are the 6502's
        elif self.nz == "r3":
            self.ins_line("tstb r3" if op in ("BEQ", "BNE") else "tst r3")
        else:
            self.ins_line(f"tstb {self.nz}")
        self.ins_line(f"{j} {t}")

    op_beq = op_bne = op_bmi = op_bpl = op_bcc = op_bcs = op_bvc = op_bvs = op_branch

    def system(self, v):
        name = self.plat["sys"].get(v, f"{v:04X}")
        label = f"sys_{name.lower()}"
        self.sys_used[label] = (v, name)
        return label, name

    def sys_comment(self, label, name, v):
        if self.support and label in SUPPORT[self.platform][1]:
            return f"{name} (${v:04X}): {os.path.basename(SUPPORT[self.platform][0])}"
        return f"*** {name} (${v:04X}): system"

    def op_jmp(self, s, live):
        if s.mode == "ind":
            self.used_helpers.add("jmpi6")
            a = self.addr_text(s)
            a1 = (a + "+1") if s.render else self.hexv(s.value + 1)
            if s.value & 0xFF == 0xFF:          # the 6502 bug: the high byte from $xx00
                a1 = self.hexv(s.value & 0xFF00)
                self.emit("        ; (the pointer ends a page: the 6502 reads its high byte"
                          f" from ${s.value & 0xFF00:04X})")
            self.ins_line("clr r5")
            self.ins_line(f"bisb @#B6+{a1}, r5")
            self.ins_line("swab r5")
            self.ins_line(f"bisb @#B6+{a}, r5")
            self.ins_line("jmp jmpi6")
            return
        k = self.by_addr.get(s.value)
        if k is not None:
            self.ins_line(f"jbr {self.code_label(k)}")
            return
        label, name = self.system(s.value)
        self.ins_line(f"jsr pc, {label}", self.sys_comment(label, name, s.value))
        self.used_helpers.add("rts6")
        self.ins_line("jmp rts6")

    def op_jsr(self, s, live):
        k = self.by_addr.get(s.value)
        if k is not None:
            self.used_helpers.add("rts6")
            if self.real:                       # the 6502's return address (its last byte)
                self.used_helpers |= {"call6r", "jmpi6"}
                self.ins_line("jsr r5, call6r")
                self.ins_line(f".word {self.code_label(k)}, {self.hexv(s.addr + 2)}")
            else:
                self.used_helpers.add("call6")
                self.ins_line("jsr r5, call6")
                self.ins_line(f".word {self.code_label(k)}")
            self.nz, self.nzcc = "r3", False
            return
        label, name = self.system(s.value)
        self.ins_line(f"jsr pc, {label}", self.sys_comment(label, name, s.value))
        self.nz, self.nzcc = "r3", False

    def op_rts(self, s, live):
        self.used_helpers.add("rts6")
        self.ins_line("jmp rts6")

    def op_rti(self, s, live):
        self.used_helpers.add("rti6")
        self.used_helpers.add("plp6")
        self.ins_line("jmp rti6")

    def op_brk(self, s, live):
        label, name = self.system(0xFFFE)
        self.sys_used.pop(label)
        self.sys_used["sys_brk"] = (0, "BRK")
        self.ins_line(f"mov #{self.hexv(s.addr + 1)}, r5", "(the address after the BRK)")
        self.ins_line("jsr pc, sys_brk", self.sys_comment("sys_brk", "BRK", s.addr))

    def op_generic(self, s, live):
        raise ConvError(f"{s.where}: {s.op} not translated")

    # ---------------------------------------------------------- helpers
    HELPERS = {
        "call6": """; JSR: the return address on the 6502 stack (high byte first), then the target
call6:  tst (sp)+               ; (the R5 that JSR saved)
        mov (r5)+, -(sp)        ; the target
        swab r5
        movb r5, @s6
        dec s6
        swab r5
        movb r5, @s6
        dec s6
        jmp @(sp)+""",
        "call6r": """; JSR (--real-returns): the 6502 return address (the JSR's last byte) on
; the 6502 stack, then the target
call6r: tst (sp)+               ; (the R5 that JSR saved)
        mov (r5)+, -(sp)        ; the target
        mov (r5), r5            ; the 6502 return address
        swab r5
        movb r5, @s6
        dec s6
        swab r5
        movb r5, @s6
        dec s6
        jmp @(sp)+""",
        "rts6r": """; RTS (--real-returns): the 6502 return address + 1, to its code (ctab6); a
; return of the PDP-11 side (pret6) is one of the slots
rts6:   inc s6
        clr r5
        bisb @s6, r5            ; low
        inc s6
        swab r5
        bisb @s6, r5            ; high
        swab r5
        inc r5
ret6:   cmp r5, #177700
        blo 1$
        bic #177701, r5         ; (slot x 2)
        mov rslot6(r5), r5
        jmp (r5)
1$:     jmp jmpi6""",
        "rti6r": """; RTI (--real-returns): the flags, then the return address (not + 1)
rti6:   jsr pc, plp6
        inc s6
        clr r5
        bisb @s6, r5
        inc s6
        swab r5
        bisb @s6, r5
        swab r5
        jmp ret6""",
        "pret6": """; A return to the PDP-11 address R5 on the 6502 stack (the support library,
; start6), as a JSR would leave it
pret6:  swab r5
        movb r5, @s6
        dec s6
        swab r5
        movb r5, @s6
        dec s6
        rts pc""",
        "pret6r": """; A return to the PDP-11 address R5 on the 6502 stack (--real-returns): a
; slot, and its pseudo address $FFC0 + 2 x slot
pret6:  mov r4, -(sp)
        mov rnext6, r4
        mov r5, rslot6(r4)
        mov r4, r5
        add #177700, r5
        add #2, rnext6
        bic #177701, rnext6
        swab r5
        movb r5, @s6
        dec s6
        swab r5
        movb r5, @s6
        dec s6
        mov (sp)+, r4
        rts pc
rnext6: .word 0
rslot6: .blkw 32.""",
        "rts6": """; RTS: the return address from the 6502 stack
rts6:   inc s6
        clr r5
        bisb @s6, r5            ; low
        inc s6
        swab r5
        bisb @s6, r5            ; high
        swab r5
        jmp (r5)""",
        "php6": """; PHP: N V 1 B D I Z C from R3, v6, R4
php6:   mov #60, r5             ; bits 5 and 4
        tst r4
        beq 1$
        inc r5
1$:     tstb r3
        bne 2$
        bis #2, r5
2$:     tst v6
        beq 3$
        bis #100, r5
3$:     tst r3
        bpl 4$
        bis #200, r5
4$:     bis i6, r5              ; I
        bis d6, r5              ; D
        movb r5, @s6
        dec s6
        rts pc""",
        "plp6": """; PLP: R3, v6 and R4 from the byte on the 6502 stack
plp6:   inc s6
        clr r5
        bisb @s6, r5
        mov r5, r4
        bic #177776, r4         ; C
        mov r5, v6
        bic #177677, v6         ; V
        mov r5, i6
        bic #177773, i6         ; I
        mov r5, d6
        bic #177767, d6         ; D
        mov #1, r3              ; Z: a low byte of 0
        bit #2, r5
        beq 1$
        clr r3
1$:     tstb r5                 ; N: bit 15
        bpl 2$
        bis #100000, r3
2$:     rts pc""",
        "adc6": """; ADC with D (R5 = the operand): binary, or decimal as the NMOS 6502 (the
; result and C; N and Z from the result)
adc6:   tst d6
        bne 10$
        mov r0, -(sp)           ; binary: A, for V
        add r4, r0
        add r5, r0
        mov r0, r4
        swab r4
        bic #177776, r4         ; C
        xor r0, (sp)            ; V = (A ^ result) & (M ^ result) & 80
        xor r0, r5
        com r5
        bic r5, (sp)
        mov (sp)+, v6
        bic #177577, v6
        bic #177400, r0
        rts pc
10$:    mov r1, -(sp)           ; decimal
        mov r2, -(sp)
        mov r0, r1              ; low digit: A + M + C, + 6 over 9
        bic #177760, r1
        mov r5, r2
        bic #177760, r2
        add r2, r1
        add r4, r1
        cmp r1, #9.
        blos 11$
        add #6, r1
11$:    mov r0, r2              ; high digit, + 1 if the low one carried
        asr r2
        asr r2
        asr r2
        asr r2
        mov r5, r4
        asr r4
        asr r4
        asr r4
        asr r4
        add r4, r2
        cmp r1, #15.
        blos 12$
        inc r2
12$:    clr v6
        cmp r2, #9.
        blos 13$
        add #6, r2
13$:    clr r4                  ; C: a third digit
        cmp r2, #15.
        blos 14$
        inc r4
14$:    asl r2
        asl r2
        asl r2
        asl r2
        bic #177760, r1
        bis r1, r2
        bic #177400, r2
        mov r2, r0
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc""",
        "sbc6": """; SBC with D (R5 = the operand): binary, or decimal as the NMOS 6502
sbc6:   tst d6
        bne 10$
        mov r0, -(sp)           ; binary: A, for V
        sub r5, r0
        add r4, r0
        dec r0
        mov r0, r4              ; C = no borrow
        swab r4
        com r4
        bic #177776, r4
        mov (sp), v6            ; V = (A ^ M) & (A ^ result) & 80
        xor r0, v6
        xor r5, (sp)
        com (sp)
        bic (sp)+, v6
        bic #177577, v6
        bic #177400, r0
        rts pc
10$:    mov r1, -(sp)           ; decimal
        mov r2, -(sp)
        mov r0, r1              ; C as in binary
        sub r5, r1
        add r4, r1
        dec r1
        mov r1, -(sp)
        mov r0, r1              ; low digit: A - M - 1 + C
        bic #177760, r1
        mov r5, r2
        bic #177760, r2
        sub r2, r1
        add r4, r1
        dec r1
        mov r0, r2              ; high digit
        asr r2
        asr r2
        asr r2
        asr r2
        mov r5, r4
        asr r4
        asr r4
        asr r4
        asr r4
        sub r4, r2
        tst r1
        bge 11$
        sub #6, r1              ; the low digit borrowed
        dec r2
11$:    tst r2
        bge 12$
        sub #6, r2
12$:    asl r2
        asl r2
        asl r2
        asl r2
        bic #177760, r1
        bis r1, r2
        bic #177400, r2
        mov r2, r0
        clr v6
        clr r4
        tst (sp)+               ; (the binary result: C if not negative)
        bmi 13$
        inc r4
13$:    mov (sp)+, r2
        mov (sp)+, r1
        rts pc""",
        "rti6": """; RTI: the flags, then the return address (not + 1)
rti6:   jsr pc, plp6
        jmp rts6""",
        "jmpi6": """; JMP (ind): the 6502 address in R5 to the code that has it (ctab6)
jmpi6:  mov r4, -(sp)
        mov #ctab6, r4
1$:     tst (r4)
        beq 3$
        cmp r5, (r4)+
        beq 2$
        tst (r4)+
        br  1$
2$:     mov (r4), r5
        mov (sp)+, r4
        jmp (r5)
3$:     halt                    ; *** JMP to an address with no translated code (R5)""",
    }

    def helpers(self):
        if "rti6" in self.used_helpers:
            self.used_helpers |= {"plp6", "rts6"}
        self.emit("; ---------------------------------------------------------- helpers")
        if self.real and "rts6" in self.used_helpers:   # (the table and the slots)
            self.used_helpers |= {"jmpi6", "pret6"}
        for h in ("call6", "call6r", "rts6", "php6", "plp6", "rti6", "jmpi6", "pret6", "adc6",
                  "sbc6"):
            if h in self.used_helpers:
                text = self.HELPERS[h + "r" if self.real and h + "r" in self.HELPERS else h]
                if h == "jmpi6" and self.support:   # the library knows a few more
                    text = text.replace("3$:     halt                    ; *** JMP to an "
                                        "address with no translated code (R5)",
                                        "3$:     mov (sp)+, r4\n        jmp sup_jmpx"
                                        "              ; (the support library)")
                self.emit(text)
                self.emit("")
        if "jmpi6" in self.used_helpers:
            self.emit("ctab6:                          ; 6502 address, PDP-11 code")
            for k, s in enumerate(self.ins):
                if s.labels or (self.real and k in self.targets):
                    self.ins_line(f".word {self.hexv(s.addr)}, {self.code_label(k)}")
            self.ins_line(".word 0")
            self.emit("")
        given = SUPPORT[self.platform][1] if self.support else set()
        if self.support:
            self.emit(f"        .include \"{SUPPORT[self.platform][0]}\"")
            self.emit("")
        todo = {k: v for k, v in self.sys_used.items() if k not in given}
        self.todo = todo
        if todo or (self.hw_used and "hwrd6" not in given):
            self.emit("; ------------------------------------------- *** to be written by hand")
        for label, (v, name) in sorted(todo.items()):
            where = f"${v:04X} " if v else ""
            self.emit(f"{label}:" + " " * max(1, 24 - len(label)) +
                      f"; *** {where}{name}: A = R0, X = R1, Y = R2; flags R3, R4")
            self.ins_line("halt")
            self.ins_line("rts pc")
        if self.hw_used and "hwrd6" not in given:
            self.emit("hwrd6:                          ; *** read the 6502 address R5 -> R5")
            self.ins_line("clr r5")
            self.ins_line("rts pc")
            self.emit("hwwr6:                          ; *** write hwv6 at the 6502 address R5")
            self.ins_line("rts pc")
        if self.hw_used or self.support:
            self.emit("hwv6:   .word 0")
        self.emit("s6:     .word 0")
        self.emit("v6:     .word 0")
        self.emit("i6:     .word 0                 ; I (bit 2), for PHP and PLP")
        self.emit("d6:     .word 0                 ; D (bit 3): decimal ADC and SBC")

    # ---------------------------------------------------------- data
    def data(self):
        self.emit("")
        self.emit("; ---------------------------------------------------------- the 6502 memory")
        pc = None
        if self.code_in_memory:
            self.emit("; (the program reads or writes its own code: the 6502 code bytes"
                      " are here too)")
        for s in self.stmts:
            if s.kind == "ins" and self.code_in_memory:
                if pc != s.addr:
                    self.emit(f"        . = B6+{self.hexv(s.addr)}")
                self.ins_line(".byte " + ", ".join(f"0x{x:02X}" for x in s.code), s.text)
                pc = s.addr + len(s.code)
                continue
            if s.kind != "data" or not s.data:
                continue
            if s.addr + len(s.data) > self.size:
                raise ConvError(f"{s.where}: data beyond the 6502 memory (--size)")
            self.put_notes(s)
            if pc != s.addr:
                self.emit(f"        . = B6+{self.hexv(s.addr)}")
            self.emit(f"; {s.text}")
            b = s.data
            if len(b) > 64 and len(set(b)) == 1:
                self.ins_line(f".blkb {len(b)}." if b[0] == 0 else f".rept {len(b)}.")
                if b[0] != 0:
                    self.ins_line(f".byte 0x{b[0]:02X}")
                    self.ins_line(".endr")
            else:
                for i in range(0, len(b), 12):
                    self.ins_line(".byte " + ", ".join(f"0x{x:02X}" for x in b[i:i + 12]))
            pc = s.addr + len(b)


# ------------------------------------------------------------------ command
def convert(path, platform="none", base=None, size=None, org=0x0400, zp=0x00, segs=None,
            include=(), code_org=0o1000, entry=None, dialect="ca65", cfg=None, support=False,
            real_returns=False, zp_wrap=True):
    """-> (asm11 source, the 6502 statements, the symbols, the translator)."""
    p = PLATFORMS[platform]
    paths = [path] if isinstance(path, str) else list(path)
    if len(paths) > 1 and dialect != "ca65":
        raise ConvError("several sources are linked only in the ca65 dialect")
    fe = FRONTENDS[dialect](include, segs, org, zp, cfg)
    stmts = fe.assemble(paths if len(paths) > 1 else paths[0])
    path = paths[0]
    e = fe.src_entry
    if entry is not None:
        e = entry if isinstance(entry, int) else fe.sym[entry]
    t = Translator(stmts, fe.sym, fe.kinds, base if base is not None else p["base"],
                   size if size is not None else p["size"], platform, path, code_org, e)
    t.sym_notes, t.tail_notes = fe.sym_notes, fe.pending_notes
    if support and platform not in SUPPORT:
        raise ConvError(f"there is no support library for --platform {platform} (yet)")
    t.support = support
    t.real = real_returns
    t.zp_wrap = zp_wrap
    return t.translate(), stmts, fe.sym, t


def num(s):
    s = s.strip()
    if s.startswith("$"):
        return int(s[1:], 16)
    return int(s, 0)


def main():
    ap = argparse.ArgumentParser(description="6502 assembler source (ca65, DASM, beebasm) "
                                 "to asm11")
    ap.add_argument("source", nargs="+", help="the 6502 source (ca65: several, linked as ld65)")
    ap.add_argument("-o", "--output", help="the asm11 source (default: <source>11.s)")
    ap.add_argument("--dialect", choices=sorted(FRONTENDS), default="ca65",
                    help="the 6502 assembler the source is written for")
    ap.add_argument("--platform", choices=sorted(PLATFORMS), default="none")
    ap.add_argument("--base", type=num, help="where the 6502 memory goes on the PDP-11")
    ap.add_argument("--size", type=num, help="bytes of 6502 memory (the rest is hardware)")
    ap.add_argument("--org", type=num, default=0x0400, help="start of the code segment")
    ap.add_argument("--zp", type=num, default=0x00, help="start of the zero page segment")
    ap.add_argument("--seg", action="append", default=[], help="NAME=address of a segment")
    ap.add_argument("--cfg", help="an ld65 configuration that places the segments (ca65)")
    ap.add_argument("--real-returns", action="store_true",
                    help="6502 return addresses on the stack (for routines that read them)")
    ap.add_argument("--no-zp-wrap", action="store_true",
                    help="zp,X and zp,Y without the wrap in the zero page (smaller code)")
    ap.add_argument("--support", action="store_true",
                    help="include the platform's support library (screen, system calls)")
    ap.add_argument("--code", type=num, default=0o1000, help="origin of the PDP-11 code")
    ap.add_argument("--entry", help="entry label or address (default: the first instruction)")
    ap.add_argument("-I", dest="include", action="append", default=[])
    o = ap.parse_args()
    segs = {}
    for s in o.seg:
        k, _, v = s.partition("=")
        segs[k.upper()] = num(v)
    entry = None
    if o.entry:
        entry = num(o.entry) if o.entry[0] in "$0123456789" else o.entry
    try:
        text, _, _, t = convert(o.source if len(o.source) > 1 else o.source[0], o.platform, o.base, o.size, o.org, o.zp, segs,
                                o.include, o.code, entry, o.dialect, o.cfg, o.support,
                                o.real_returns, not o.no_zp_wrap)
    except ConvError as e:
        sys.exit(f"{o.source}:\n{e}")
    out = o.output or os.path.splitext(o.source[0])[0] + "11.s"
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    hw = t.hw_used and not (t.support and "hwrd6" in SUPPORT[t.platform][1])
    print(f"{out}: {len(t.ins)} instructions; {len(t.todo)} system calls to write"
          + (", hardware accesses to write" if hw else "")
          + (f"; not translated: {', '.join(t.notes)}" if t.notes else ""))


if __name__ == "__main__":
    main()
