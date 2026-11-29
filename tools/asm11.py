"""Ensamblador PDP-11 mínimo (subconjunto de MACRO-11) para pruebas.

No pretende ser la cadena de herramientas del proyecto: sirve para escribir
programas de prueba legibles.

Sintaxis
  ; comentario
  etiqueta:   instr  operandos
  nombre = expresión          símbolo
  .= expresión                origen (también ". = expresión")
  .word e1, e2, ...           palabras
  .byte e1, e2, ...           bytes
  .ascii /texto/              texto (delimitador cualquiera, como en MACRO-11)
  .asciz /texto/              texto terminado en 0
  .blkw n                     n palabras a cero
  .blkb n                     n bytes a cero
  .even                       alinear a palabra
  .include "fichero"          incluir otro fuente (se busca junto al que lo
                              incluye, en los directorios dados y en sw/include,
                              donde está updp11_soc.mac, el mapa del SoC)
  .end [expresión]            fin del programa; la expresión es la dirección de
                              entrada (como en MACRO-11). Lo que sigue se ignora.

Números: octal por defecto (como en DEC), decimal con punto final (10.),
hexadecimal con prefijo 0x (0xFF00), carácter con apóstrofo ('A). Expresiones
con + - * / & (y) ! (o) entre términos (números, caracteres, símbolos y "." =
dirección actual), de izquierda a derecha y sin precedencia, como en MACRO-11:
2+3*4 = 20.

Etiquetas locales, como en MACRO-11: n$ (1$, 2$...) vale solo entre dos
etiquetas normales; se pueden repetir en cada tramo.

Operandos: R0..R7, SP, PC, (R), (R)+, @(R)+, -(R), @-(R), X(R), @X(R),
#e, @#e, e (relativo al PC), @e (diferido relativo al PC).

Uso como módulo:  words, symbols = assemble(texto)   # words: {dirección: palabra}
                  a = Assembler(); words, symbols = a.run(texto); a.entry  # entrada o None
                  a.run(texto, ruta)   # ruta del fuente, para .include relativo
Línea de órdenes: python tools/asm11.py fuente.s   (lista dirección: palabra)
"""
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
NOOP = {"HALT": 0, "WAIT": 1, "RTI": 2, "BPT": 3, "IOT": 4, "RESET": 5, "RTT": 6,
        "NOP": 0o240, "CLC": 0o241, "CLV": 0o242, "CLZ": 0o244, "CLN": 0o250, "CCC": 0o257,
        "SEC": 0o261, "SEV": 0o262, "SEZ": 0o264, "SEN": 0o270, "SCC": 0o277}


class AsmError(Exception):
    pass


def strip_comment(raw):
    """Quita el comentario (;...) respetando el texto de .ascii/.asciz; cambia 'c por su código."""
    out = []
    i = 0
    m = re.search(r"\.ASCI[IZ]\s+(\S)", raw, re.I)
    if m:                                   # texto: hasta el delimitador de cierre
        end = raw.find(m.group(1), m.end())
        if end >= 0:
            return raw[:end + 1]
    while i < len(raw):
        ch = raw[i]
        if ch == "'" and i + 1 < len(raw):      # 'c -> su código, en decimal
            out.append(f"{ord(raw[i + 1])}.")
            i += 2
            continue
        if ch == ";":
            break
        out.append(ch)
        i += 1
    return "".join(out)


def parse_number(tok):
    if re.fullmatch(r"0[xX][0-9a-fA-F]+", tok):
        return int(tok, 16)
    if re.fullmatch(r"[0-9]+\.", tok):
        return int(tok[:-1], 10)
    if re.fullmatch(r"[0-7]+", tok):
        return int(tok, 8)
    raise AsmError(f"número no válido: {tok}")


class Assembler:
    def __init__(self, include_dirs=()):
        self.include_dirs = list(include_dirs) + [INCLUDE_DIR]
        self.sym = {}
        self.locals = {}                # etiquetas locales: "n$@bloque" -> valor
        self.block = 0
        self.bytes = {}
        self.entry = None           # dirección de .end, si la hay
        self.pc = 0
        self.final = False

    # -------------------------------------------------------------- expresiones
    def expr(self, s):
        s = s.strip()
        if not s:
            raise AsmError("expresión vacía")
        toks = re.findall(r"'.|0[xX][0-9a-fA-F]+|[0-9]+\$|[0-9]+\.?|[A-Za-z_$.][A-Za-z0-9_$.]*"
                          r"|[-+*/&!]|\s+", s)
        if "".join(toks) != s:
            raise AsmError(f"expresión no válida: {s}")
        toks = [t for t in toks if not t.isspace() or t.startswith("'")]
        if not toks:
            raise AsmError(f"expresión no válida: {s}")
        # De izquierda a derecha y sin precedencia, como MACRO-11
        total, op, neg, expect_term = 0, "+", False, True
        for t in toks:
            if t in ("+", "-", "*", "/", "&", "!"):
                if expect_term:
                    if t == "-":
                        neg = not neg
                    elif t != "+":
                        raise AsmError(f"expresión no válida: {s}")
                else:
                    op, expect_term = t, True
                continue
            if not expect_term:
                raise AsmError(f"expresión no válida: {s}")
            if t.startswith("'"):
                v = ord(t[1])
            elif t == ".":
                v = self.pc
            elif t.endswith("$") and t[0].isdigit():
                v = self.local_value(t)
            elif re.match(r"[0-9]", t):
                v = parse_number(t)
            elif t.upper() in self.sym:
                v = self.sym[t.upper()]
            elif self.final:
                raise AsmError(f"símbolo no definido: {t}")
            else:
                v = 0
            if neg:
                v = -v
            if op == "+":
                total += v
            elif op == "-":
                total -= v
            elif op == "*":
                total *= v
            elif op == "/":
                if v == 0:
                    if self.final:
                        raise AsmError("división por cero")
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
            raise AsmError(f"expresión no válida: {s}")
        return total & 0xFFFF

    # -------------------------------------------------------------- operandos
    def operand(self, s, ext_addr):
        """Devuelve (campo de 6 bits, [palabras de extensión])."""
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

    # -------------------------------------------------------------- emisión
    def emit(self, w):
        if self.pc & 1:
            raise AsmError(f"palabra en dirección impar {self.pc:06o}")
        self.bytes[self.pc] = w & 0xFF
        self.bytes[self.pc + 1] = (w >> 8) & 0xFF
        self.pc = (self.pc + 2) & 0xFFFF

    def emitb(self, b):
        self.bytes[self.pc] = b & 0xFF
        self.pc = (self.pc + 1) & 0xFFFF

    @property
    def words(self):
        w = {}
        for a in sorted(self.bytes):
            e = a & 0xFFFE
            w[e] = self.bytes.get(e, 0) | (self.bytes.get(e + 1, 0) << 8)
        return w

    def instr(self, op, args):
        pc0 = self.pc
        if op in NOOP:
            self.emit(NOOP[op]); return
        if op in DOUBLE:
            if len(args) != 2:
                raise AsmError(f"{op} necesita 2 operandos")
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
            off = (self.expr(args[0]) - (pc0 + 2)) & 0xFFFF
            off = off - 0x10000 if off & 0x8000 else off
            if self.final and (off & 1 or not -256 <= off <= 254):
                raise AsmError(f"salto fuera de alcance ({off})")
            self.emit(BRANCH[op] | ((off >> 1) & 0xFF)); return
        if op == "SOB":
            r = REGS[args[0].strip().upper()]
            off = ((pc0 + 2) - self.expr(args[1])) & 0xFFFF
            if self.final and (off & 1 or off > 126):
                raise AsmError("SOB fuera de alcance")
            self.emit(0o077000 | (r << 6) | ((off >> 1) & 0o77)); return
        if op in ("JSR", "XOR"):
            r = REGS[args[0].strip().upper()]
            d, de = self.operand(args[1], pc0 + 2)
            self.emit((0o004000 if op == "JSR" else 0o074000) | (r << 6) | d)
            for w in de:
                self.emit(w)
            return
        if op in EIS:                   # MUL src,R  (registro el segundo)
            if len(args) != 2:
                raise AsmError(f"{op} necesita 2 operandos")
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
        raise AsmError(f"instrucción desconocida: {op}")

    # -------------------------------------------------------------- pasadas
    def expand(self, text, path, depth=0):
        """Líneas con su origen, sustituyendo cada .include por su fichero."""
        here = os.path.dirname(os.path.abspath(path)) if path else os.getcwd()
        name = os.path.basename(path) if path else None
        out = []
        for n, raw in enumerate(text.splitlines(), 1):
            where = f"{name}:{n}" if name else f"línea {n}"
            m = re.fullmatch(r"\.include\s+(\S)(.+)\1", strip_comment(raw).strip(), re.I)
            if not m:
                out.append((where, raw))
                continue
            if depth > 8:
                raise AsmError(f"{where}: .include anidado demasiadas veces")
            for d in [here] + self.include_dirs:
                f = os.path.join(d, m.group(2))
                if os.path.isfile(f):
                    break
            else:
                raise AsmError(f"{where}: no encuentro {m.group(2)}")
            out += self.expand(open(f, encoding="utf-8").read(), f, depth + 1)
        return out

    def run(self, text, path=None):
        lines = self.expand(text, path)
        for self.final in (False, True):
            self.pc = 0
            self.bytes = {}
            self.entry = None
            self.ended = False
            self.block = 0              # bloque de las etiquetas locales (n$)
            for where, raw in lines:
                line = strip_comment(raw).strip()
                try:
                    self.line(line)
                except (AsmError, KeyError, IndexError) as e:
                    raise AsmError(f"{where}: {e}: {raw.strip()}") from None
                if self.ended:
                    break
        return self.words, self.sym

    def local_value(self, t):
        key = f"{t}@{self.block}"
        if key in self.locals:
            return self.locals[key]
        if self.final:
            raise AsmError(f"etiqueta local no definida en este bloque: {t}")
        return 0

    def line(self, line):
        while True:
            m = re.match(r"([0-9]+\$|[A-Za-z_$][A-Za-z0-9_$.]*)\s*:\s*(.*)", line)
            if not m:
                break
            name = m.group(1)
            if name[0].isdigit():       # local: vale hasta la siguiente etiqueta normal
                self.locals[f"{name}@{self.block}"] = self.pc
            else:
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
            self.sym[m.group(1).upper()] = self.expr(m.group(2)); return
        parts = line.split(None, 1)
        op = parts[0].upper()
        if op in (".ASCII", ".ASCIZ"):
            t = parts[1].strip()
            if len(t) < 2 or t[-1] != t[0]:
                raise AsmError("texto mal delimitado")
            for ch in t[1:-1]:
                self.emitb(ord(ch))
            if op == ".ASCIZ":
                self.emitb(0)
            return
        args = [a for a in re.split(r",(?![^(]*\))", parts[1])] if len(parts) > 1 else []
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


def assemble(text, path=None):
    return Assembler().run(text, path)


if __name__ == "__main__":
    words, sym = assemble(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1])
    for a in sorted(words):
        print(f"{a:06o} ({a:04X}): {words[a]:06o} ({words[a]:04X})")
