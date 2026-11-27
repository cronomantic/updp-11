"""Modelo de referencia de la ALU del uPDP-11.

Escrito de forma independiente al RTL, siguiendo las expresiones de SIMH
(PDP11/pdp11_cpu.c). La convención de operandos es la del RTL:
a = fuente (src), b = destino (src2 en SIMH).

alu(op, byte, a, b, cc) -> (y, cc_out, cc_we), con cc = (N<<3)|(Z<<2)|(V<<1)|C.
"""

OPS = [
    "ADD", "SUB", "CMP", "BIT", "BIC", "BIS", "XOR", "MOV",
    "CLR", "COM", "INC", "DEC", "NEG", "ADC", "SBC", "TST",
    "ROR", "ROL", "ASR", "ASL", "SWAB", "SXT", "CCOP",
]
OP = {name: i for i, name in enumerate(OPS)}
WORD_ONLY = {"SWAB", "SXT", "CCOP"}


def alu(op, byte, a, b, cc):
    name = OPS[op] if isinstance(op, int) else op
    if name in WORD_ONLY:
        byte = 0
    m = 0o377 if byte else 0o177777
    sign = 0o200 if byte else 0o100000
    mn = 0o200 if byte else 0o100000    # valor mínimo negativo
    mx = 0o177 if byte else 0o77777     # valor máximo positivo

    N = (cc >> 3) & 1
    Z = (cc >> 2) & 1
    V = (cc >> 1) & 1
    C = cc & 1
    src = a & m
    src2 = b & m
    we = 0b1111

    def nz(d):
        return (1 if d & sign else 0), (1 if d == 0 else 0)

    if name == "ADD":
        dst = (src2 + src) & m
        N, Z = nz(dst)
        V = 1 if ((~src ^ src2) & (src ^ dst)) & sign else 0
        C = 1 if dst < src else 0
    elif name == "SUB":
        dst = (src2 - src) & m
        N, Z = nz(dst)
        V = 1 if ((src ^ src2) & (~src ^ dst)) & sign else 0
        C = 1 if src2 < src else 0
    elif name == "CMP":
        dst = (src - src2) & m
        N, Z = nz(dst)
        V = 1 if ((src ^ src2) & (~src2 ^ dst)) & sign else 0
        C = 1 if src < src2 else 0
    elif name in ("BIT", "BIC", "BIS", "XOR", "MOV"):
        dst = {
            "BIT": src2 & src,
            "BIC": src2 & ~src & m,
            "BIS": src2 | src,
            "XOR": src ^ src2,
            "MOV": src,
        }[name]
        N, Z = nz(dst)
        V = 0
        we = 0b1110
    elif name == "CLR":
        dst = 0
        N, Z, V, C = 0, 1, 0, 0
    elif name == "COM":
        dst = src2 ^ m
        N, Z = nz(dst)
        V, C = 0, 1
    elif name == "INC":
        dst = (src2 + 1) & m
        N, Z = nz(dst)
        V = 1 if dst == mn else 0
        we = 0b1110
    elif name == "DEC":
        dst = (src2 - 1) & m
        N, Z = nz(dst)
        V = 1 if dst == mx else 0
        we = 0b1110
    elif name == "NEG":
        dst = (-src2) & m
        N, Z = nz(dst)
        V = 1 if dst == mn else 0
        C = Z ^ 1
    elif name == "ADC":
        dst = (src2 + C) & m
        N, Z = nz(dst)
        V = 1 if (C and dst == mn) else 0
        C = C & Z
    elif name == "SBC":
        dst = (src2 - C) & m
        N, Z = nz(dst)
        V = 1 if (C and dst == mx) else 0
        C = 1 if (C and dst == m) else 0
    elif name == "TST":
        dst = src2
        N, Z = nz(dst)
        V, C = 0, 0
    elif name == "ROR":
        dst = (src2 >> 1) | (sign if C else 0)
        N, Z = nz(dst)
        C = src2 & 1
        V = N ^ C
    elif name == "ROL":
        dst = ((src2 << 1) | C) & m
        N, Z = nz(dst)
        C = 1 if src2 & sign else 0
        V = N ^ C
    elif name == "ASR":
        dst = (src2 >> 1) | (src2 & sign)
        N, Z = nz(dst)
        C = src2 & 1
        V = N ^ C
    elif name == "ASL":
        dst = (src2 << 1) & m
        N, Z = nz(dst)
        C = 1 if src2 & sign else 0
        V = N ^ C
    elif name == "SWAB":
        dst = ((src2 >> 8) | (src2 << 8)) & 0o177777
        N = 1 if dst & 0o200 else 0
        Z = 1 if (dst & 0o377) == 0 else 0
        V, C = 0, 0
    elif name == "SXT":
        dst = 0o177777 if N else 0
        Z = N ^ 1
        V = 0
        we = 0b0110
    elif name == "CCOP":
        dst = b
        we = a & 0o17
        val = 0b1111 if a & 0o20 else 0
        new = (N << 3) | (Z << 2) | (V << 1) | C
        new = (new & ~we) | (val & we)
        return dst, new & 0xF, we
    else:
        raise ValueError(name)

    # Mezcla del resultado en modo byte (convención del RTL)
    if byte:
        if name == "MOV":
            y = (0o177400 | dst) if dst & 0o200 else dst
        else:
            y = (b & 0o177400) | dst
    else:
        y = dst & 0o177777

    new = (N << 3) | (Z << 2) | (V << 1) | C
    out = (new & we) | (cc & ~we & 0xF)
    return y, out, we
