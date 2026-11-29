"""El BASIC del firmware de la Xyloni, en el modelo (sim/xyloni_modelo.py).

Cada prueba arranca el firmware en el modelo, teclea unas líneas (con la
distribución española, como las teclearía alguien) y compara la pantalla, fila
a fila, con lo esperado. Sin Verilog: segundos por prueba.

  python sim/basic_check.py            todas
  python sim/basic_check.py -v NOMBRE  una, enseñando la pantalla
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
import firmware_check as fc  # noqa: E402
import xyloni_modelo  # noqa: E402
from asm11 import Assembler  # noqa: E402

_FW = None


def firmware():
    global _FW
    if _FW is None:
        a = Assembler([fc.INC])
        words, sym = a.run(open(fc.FW, encoding="utf-8").read(), fc.FW)
        _FW = (words, sym, a.entry)
    return _FW


class Sesion:
    def __init__(self):
        words, self.sym, entry = firmware()
        self.m = xyloni_modelo.Xyloni()
        self.m.cargar(words, entry)
        self.espera()

    def espera(self):
        n = self.m.correr_hasta_espera(self.sym["K_GETC"])
        if self.m.halted:
            raise RuntimeError(f"la CPU se ha parado en {self.m.r[7]:06o}")
        return n

    def linea(self, texto):
        self.m.teclear(fc.texto(texto) + fc.tecla(fc.ENTER))
        self.espera()

    def lineas(self, *ts):
        for t in ts:
            if t.endswith("<ESC>"):         # Intro, un rato, y Esc
                self.m.teclear(fc.texto(t[:-5]) + fc.tecla(fc.ENTER))
                self.m.correr(300000)
                self.m.teclear(fc.tecla(0x76))
                self.espera()
            else:
                self.linea(t)

    def filas(self):
        return [fc.fila_texto([c & 0xFF for c in row]) for row in self.m.pantalla()]

    def tras(self, marca):
        """Filas desde la última que empieza por marca (incluida), sin las vacías del final."""
        f = self.filas()
        i = max(k for k, r in enumerate(f) if r.startswith(marca))
        out = f[i:]
        while out and not out[-1]:
            out.pop()
        return out


# Cada prueba: (líneas que se teclean, filas de la pantalla desde la 3 (tras la
# bienvenida) hasta la última no vacía, comprobación extra del modelo o None)
PRUEBAS = {
    "aritmetica": (
        ["A=5", "B=A*3-2", "PRINT A;B;A/2;A MOD 3;-A", "CONTADOR=10", "CONTADOR=CONTADOR+1",
         "PRINT CONTADOR", "PRINT 3>2;2>3;5 AND 3;5 OR 2;NOT 0;&H1F;&O17",
         "PRINT 7/-2;-7 MOD 3;32767+1"],
        ["A=5", "Listo.", "B=A*3-2", "Listo.", "PRINT A;B;A/2;A MOD 3;-A",
         " 5  13  2  2 -5", "Listo.", "CONTADOR=10", "Listo.", "CONTADOR=CONTADOR+1",
         "Listo.", "PRINT CONTADOR", " 11", "Listo.",
         "PRINT 3>2;2>3;5 AND 3;5 OR 2;NOT 0;&H1F;", "&O17",
         "-1  0  1  7 -1  31  15", "Listo.", "PRINT 7/-2;-7 MOD 3;32767+1", "-3 -1",
         "?Desbordamiento", "Listo."], None),
    "print": (
        ["PRINT 1+2*3, -7", "? \"HOLA\";\"QUE TAL\"", "PRINT 1;:PRINT 2,\"X\";TAB(25);\"T\";SPC(3);\"S\""],
        ["PRINT 1+2*3, -7", " 7        -7", "Listo.", "? \"HOLA\";\"QUE TAL\"", "HOLAQUE TAL",
         "Listo.", "PRINT 1;:PRINT 2,\"X\";TAB(25);\"T\";SPC(3);", "\"S\"",
         " 1  2     X              T   S", "Listo."], None),
    "control": (
        ["10 GOSUB 100", "20 IF X=1 THEN PRINT \"SI\" ELSE PRINT \"NO\"",
         "30 X=X+1: IF X<3 GOTO 20", "40 ON 2 GOSUB 100,110:END", "100 PRINT \"SUB\";:RETURN",
         "110 FOR I=3 TO 1 STEP -1:FOR J=1 TO 2:PRINT I*10+J;:NEXT:NEXT:RETURN", "RUN"],
        ["10 GOSUB 100", "20 IF X=1 THEN PRINT \"SI\" ELSE PRINT \"NO", "\"",
         "30 X=X+1: IF X<3 GOTO 20", "40 ON 2 GOSUB 100,110:END", "100 PRINT \"SUB\";:RETURN",
         "110 FOR I=3 TO 1 STEP -1:FOR J=1 TO 2:PR", "INT I*10+J;:NEXT:NEXT:RETURN", "RUN",
         "SUBNO", "SI", "NO", " 31  32  21  22  11  12", "Listo."], None),
    "cadenas": (
        ["A$=\"HOLA\"", "B$=A$+\" MUNDO\"", "PRINT B$;LEN(B$)",
         "PRINT LEFT$(B$,3);\"|\";RIGHT$(B$,5);\"|\";MID$(B$,6,3);\"|\";MID$(B$,9)",
         "PRINT CHR$(65);ASC(\"Z\");STR$(-12);\"|\";VAL(\"123\")+1;HEX$(255);\" \";OCT$(8)",
         "PRINT \"AB\"<\"AC\";\"B\"=\"B\";\"X\">\"XA\";\"ñ\""],
        ["A$=\"HOLA\"", "Listo.", "B$=A$+\" MUNDO\"", "Listo.", "PRINT B$;LEN(B$)",
         "HOLA MUNDO 10", "Listo.", "PRINT LEFT$(B$,3);\"|\";RIGHT$(B$,5);\"|\";M",
         "ID$(B$,6,3);\"|\";MID$(B$,9)", "HOL|MUNDO|MUN|DO", "Listo.",
         "PRINT CHR$(65);ASC(\"Z\");STR$(-12);\"|\";VA", "L(\"123\")+1;HEX$(255);\" \";OCT$(8)",
         "A 90 -12| 124 FF 10", "Listo.", "PRINT \"AB\"<\"AC\";\"B\"=\"B\";\"X\">\"XA\";\"ñ\"",
         "-1 -1  0 ñ", "Listo."], None),
    "matrices": (
        ["DIM A(5)", "FOR I=0 TO 5:A(I)=I*I:NEXT", "PRINT A(3);A(5)", "DIM M(2,3)", "M(1,2)=7",
         "PRINT M(1,2);M(0,0)", "N$(3)=\"TRES\"", "PRINT N$(3);N$(2);\".\"", "PRINT A(6)",
         "DIM A(2)"],
        ["DIM A(5)", "Listo.", "FOR I=0 TO 5:A(I)=I*I:NEXT", "Listo.", "PRINT A(3);A(5)",
         " 9  25", "Listo.", "DIM M(2,3)", "Listo.", "M(1,2)=7", "Listo.", "PRINT M(1,2);M(0,0)",
         " 7  0", "Listo.", "N$(3)=\"TRES\"", "Listo.", "PRINT N$(3);N$(2);\".\"", "TRES.",
         "Listo.", "PRINT A(6)", "?Indice fuera de rango", "Listo.", "DIM A(2)",
         "?Matriz ya dimensionada", "Listo."], None),
    "datos": (
        ["10 DATA 1,2,\"TRES\",CUATRO", "20 READ A,B,C$,D$", "30 PRINT A+B;C$;D$", "40 RESTORE",
         "50 READ X", "60 PRINT X", "70 READ Y,Z,W", "RUN"],
        ["10 DATA 1,2,\"TRES\",CUATRO", "20 READ A,B,C$,D$", "30 PRINT A+B;C$;D$", "40 RESTORE",
         "50 READ X", "60 PRINT X", "70 READ Y,Z,W", "RUN", " 3 TRESCUATRO", " 1",
         "?Error de sintaxis en 10", "Listo."], None),
    "input": (
        ["10 INPUT \"NOMBRE\";N$", "20 INPUT A,B", "30 PRINT N$;A+B", "RUN", "PEPE", "1,X", "3,4"],
        ["10 INPUT \"NOMBRE\";N$", "20 INPUT A,B", "30 PRINT N$;A+B", "RUN", "NOMBRE? PEPE",
         "? 1,X", "?Repite", "? 3,4", "PEPE 7", "Listo."], None),
    "lineas": (
        ["10 REM PRUEBA", "20 PRINT \"A\"", "30 PRINT \"B\"", "20 PRINT \"AA\"", "40 PRINT 4",
         "40", "LIST 20-30", "LIST -10", "NEW", "LIST"],
        ["10 REM PRUEBA", "20 PRINT \"A\"", "30 PRINT \"B\"", "20 PRINT \"AA\"", "40 PRINT 4", "40",
         "LIST 20-30", "20 PRINT \"AA\"", "30 PRINT \"B\"", "Listo.", "LIST -10", "10 REM PRUEBA",
         "Listo.", "NEW", "Listo.", "LIST", "Listo."], None),
    "errores": (
        ["10 X=5", "20 Y=X/0", "RUN", "10 PRINT \"HOLA", "20 PRINT 1+", "RUN", "GOTO 99"],
        ["10 X=5", "20 Y=X/0", "RUN", "?División por cero en 20", "Listo.", "10 PRINT \"HOLA",
         "20 PRINT 1+", "RUN", "HOLA", "?Error de sintaxis en 20", "Listo.", "GOTO 99",
         "?Línea inexistente", "Listo."], None),
    "errores2": (
        ["RETURN", "NEXT", "PRINT \"A\"+1", "X$=5", "PRINT HOLAQUELARGONOMBRE", "CONT",
         "PRINT 1:X"],
        ["RETURN", "?RETURN sin GOSUB", "Listo.", "NEXT", "?NEXT sin FOR", "Listo.",
         "PRINT \"A\"+1", "?Tipos distintos", "Listo.", "X$=5", "?Tipos distintos", "Listo.",
         "PRINT HOLAQUELARGONOMBRE", "?Nombre demasiado largo", "Listo.", "CONT",
         "?No se puede continuar", "Listo.", "PRINT 1:X", " 1", "?Error de sintaxis", "Listo."],
        None),
    "basura": (
        ["5 C$=\"FIJA\"+STR$(7):D$(2)=C$+C$", "10 DIM B$(9):FOR I=1 TO 600",
         "20 A$=STR$(I)+\"ABCDEFGHIJKLMNOPQRSTUVWXYZ\"",
         "30 B$(I MOD 10)=A$+A$+A$:NEXT", "40 PRINT LEN(B$(0));LEFT$(B$(0),8);B$(9)=B$(9)",
         "50 PRINT MID$(B$(9),32,9);C$;D$(2)", "RUN"],
        ["5 C$=\"FIJA\"+STR$(7):D$(2)=C$+C$", "10 DIM B$(9):FOR I=1 TO 600",
         "20 A$=STR$(I)+\"ABCDEFGHIJKLMNOPQRSTUVWXY",
         "Z\"", "30 B$(I MOD 10)=A$+A$+A$:NEXT", "40 PRINT LEN(B$(0));LEFT$(B$(0),8);B$(9)",
         "=B$(9)", "50 PRINT MID$(B$(9),32,9);C$;D$(2)", "RUN", " 90  600ABCD-1",
         "599ABCDEFFIJA 7FIJA 7FIJA 7", "Listo."],
        None),
    "parar": (
        ["10 I=I+1:GOTO 10", "RUN<ESC>", "PRINT I>100:J=I", "CONT<ESC>", "PRINT I>J"],
        ["10 I=I+1:GOTO 10", "RUN", "Parado en 10", "Listo.", "PRINT I>100:J=I", "-1", "Listo.",
         "CONT", "Parado en 10", "Listo.", "PRINT I>J", "-1", "Listo."], None),
    "pantalla": (
        ["COLOR 14,4", "PRINT \"X\"", "LOCATE 20,10:PRINT \"Y\";:POKE 49152,65:DOKE 49154,-2",
         "PRINT PEEK(49152);DEEK(49154);PEEK(49155)", "SOUND 440,10,2",
         "CHAR 192,1,2,3,4,5,6,7,8", "PRINT HEX$(TIME>0)", "KEYB \"US\""],
        None, lambda s: comprueba_pantalla(s)),
}


def comprueba(nombre, verbose=False):
    lineas, esperado, extra = PRUEBAS[nombre]
    s = Sesion()
    s.lineas(*lineas)
    f = s.filas()
    if verbose:
        for i, r in enumerate(f):
            if r:
                print(f"{i:2} {r}")
    if esperado is None:
        return extra(s)
    got = f[3:]
    while got and not got[-1]:
        got.pop()
    ok = got == esperado and f[2] == "Listo."
    if not ok:
        print(f"FAIL: basic {nombre}:")
        for k in range(max(len(got), len(esperado))):
            a = got[k] if k < len(got) else None
            b = esperado[k] if k < len(esperado) else None
            if a != b:
                print(f"   fila {k + 3}: {a!r}, esperaba {b!r}")
    if ok and extra:
        ok = extra(s)
    return ok


def comprueba_pantalla(s):
    """COLOR, LOCATE, POKE/PEEK/DEEK, SOUND, CHAR y KEYB, en el estado del modelo."""
    p = s.m.pantalla()
    f = s.filas()
    errores = []
    x = [(r, c) for r in range(30) for c in range(40) if p[r][c] & 0xFF == ord("X")]
    if not x or p[x[0][0]][x[0][1]] >> 8 != 0x4E:
        errores.append(f"color de la X: {x}")
    y = [(r, c) for r in range(30) for c in range(40) if p[r][c] == 0x4E00 | ord("Y")]
    if not any(c == 10 for _, c in y):  # la pantalla ha subido: la columna sí se conserva
        errores.append(f"LOCATE 20,10: {y}")
    if " 65 -2  255" not in f:
        errores.append("PEEK/DEEK: " + repr([r for r in f if "65" in r]))
    son = [(frq, vol) for _, frq, vol in s.m.sonidos]
    if (3550, 10) not in son or son[-1][1] != 0:
        errores.append(f"SOUND: {son}")
    if list(s.m.uram[:8]) != [1, 2, 3, 4, 5, 6, 7, 8] or not s.m.uch:
        errores.append(f"CHAR: {list(s.m.uram[:8])}, UCH={s.m.uch}")
    if s.m.mem[s.sym["KB_DIST"]] != 1:
        errores.append("KEYB \"US\"")
    if "FFFF" not in f:
        errores.append("TIME")
    for e in errores:
        print(f"FAIL: basic pantalla: {e}")
    return not errores


def check():
    ok = True
    for n in PRUEBAS:
        ok &= comprueba(n)
    if ok:
        print(f"PASS: BASIC ({len(PRUEBAS)} pruebas)")
    return ok


if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[1] == "-v":
        sys.exit(0 if comprueba(sys.argv[2], True) else 1)
    sys.exit(0 if check() else 1)
