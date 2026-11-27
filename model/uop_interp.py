"""Intérprete secuencial de micro-ops del uPDP-11.

Define la semántica de cada micro-op tal como la ejecutarán EX, MEM y WB
(ver docs/core.md §4). Sirve para verificar el decodificador: las micro-ops de
una instrucción, ejecutadas aquí, deben dejar el mismo estado que el modelo
ISA (pdp11_isa.py).
"""

from alu_ref import alu, OPS

M16 = 0xFFFF
UK_ALU, UK_LD, UK_ST, UK_BR, UK_EIS, UK_SYS = range(6)
SYS_MTPS, SYS_SPL, SYS_RESET = range(3)
REG_PC, REG_PSW, REG_ZERO = 7, 12, 15


class UopError(Exception):
    pass


class Uop:
    __slots__ = ("kind", "op", "byte", "rd", "rs1", "rs2", "a_imm", "b_imm",
                 "imm", "setcc", "last", "next_pc")

    def __init__(self, **kw):
        for k in self.__slots__:
            setattr(self, k, kw[k])

    def __repr__(self):
        kind = ["ALU", "LD", "ST", "BR", "EIS", "SYS"][self.kind]
        op = OPS[self.op] if self.kind == UK_ALU and self.op < len(OPS) else self.op
        return (f"{kind}:{op} b={self.byte} rd={self.rd} rs1={self.rs1} rs2={self.rs2} "
                f"aimm={self.a_imm} bimm={self.b_imm} imm={self.imm:06o} cc={self.setcc} "
                f"last={self.last} npc={self.next_pc:06o}")


def sext8(v):
    v &= 0xFF
    return v | 0xFF00 if v & 0x80 else v


class State:
    """Estado arquitectónico + temporales: r[0..7], t[0..3], psw, mem."""

    def __init__(self, cpu):
        self.r = list(cpu.r)
        self.t = [0, 0, 0, 0]
        self.psw = cpu.psw
        self.mem = bytearray(cpu.mem)

    def read(self, idx):
        if idx < 7:
            return self.r[idx]
        if idx == REG_PC:
            raise UopError("una micro-op lee R7")
        if 8 <= idx <= 11:
            return self.t[idx - 8]
        if idx == REG_PSW:
            return self.psw
        if idx == REG_ZERO:
            return 0
        raise UopError(f"lectura del registro reservado {idx}")

    def write(self, idx, v):
        v &= M16
        if idx < 8:
            self.r[idx] = v
        elif 8 <= idx <= 11:
            self.t[idx - 8] = v
        elif idx == REG_PSW:
            self.psw = v
        elif idx == REG_ZERO:
            pass
        else:
            raise UopError(f"escritura del registro reservado {idx}")

    def rw(self, a):
        a &= M16
        if a & 1:
            raise UopError(f"acceso de palabra impar {a:06o}")
        return self.mem[a] | (self.mem[a + 1] << 8)

    def ww(self, a, v):
        a &= M16
        if a & 1:
            raise UopError(f"acceso de palabra impar {a:06o}")
        self.mem[a] = v & 0xFF
        self.mem[a + 1] = (v >> 8) & 0xFF

    def mov_cc(self, v, byte):
        n = (v >> 7) & 1 if byte else (v >> 15) & 1
        z = int((v & (0xFF if byte else M16)) == 0)
        self.psw = (self.psw & ~0xE) | (n << 3) | (z << 2)      # V=0, C intacto

    def cond(self, c, rs1):
        if c == 0:
            return self.read(rs1) != 0
        p = self.psw
        n, z, v, cy = (p >> 3) & 1, (p >> 2) & 1, (p >> 1) & 1, p & 1
        return {
            1: True, 2: not z, 3: bool(z), 4: not (n ^ v), 5: bool(n ^ v),
            6: not (z or (n ^ v)), 7: bool(z or (n ^ v)),
            8: not n, 9: bool(n), 10: not (cy or z), 11: bool(cy or z),
            12: not v, 13: bool(v), 14: not cy, 15: bool(cy),
        }[c]


def run(state, uops, start_pc):
    """Ejecuta las micro-ops de una instrucción. Devuelve el PC final."""
    pc = start_pc
    for i, u in enumerate(uops):
        if u.last != (i == len(uops) - 1):
            raise UopError("marca 'last' mal puesta")
        a = u.imm if u.a_imm else state.read(u.rs1)
        b = u.imm if u.b_imm else state.read(u.rs2)
        if u.kind == UK_ALU:
            y, cc, _ = alu(u.op, u.byte, a, b, state.psw & 0xF)
            if u.setcc:
                state.psw = (state.psw & ~0xF) | cc
            if u.rd == REG_PC:
                if not u.last:
                    raise UopError("escritura en PC que no es la última micro-op")
                pc = y
            else:
                state.write(u.rd, y)
        elif u.kind == UK_LD:
            if not u.b_imm:
                raise UopError("LD sin desplazamiento inmediato")
            addr = (state.read(u.rs1) + u.imm) & M16
            v = sext8(state.mem[addr]) if u.byte else state.rw(addr)
            if u.rd == REG_PC:
                raise UopError("LD directo al PC")
            state.write(u.rd, v)
            if u.setcc:
                state.mov_cc(v, u.byte)
        elif u.kind == UK_ST:
            if not u.b_imm:
                raise UopError("ST sin desplazamiento inmediato")
            addr = (state.read(u.rs1) + u.imm) & M16
            d = state.read(u.rs2)
            if u.byte:
                state.mem[addr] = d & 0xFF
            else:
                state.ww(addr, d)
            if u.setcc:
                state.mov_cc(d, u.byte)
        elif u.kind == UK_BR:
            if not u.last:
                raise UopError("salto que no es la última micro-op")
            pc = u.imm if state.cond(u.op & 0xF, u.rs1) else u.next_pc
        elif u.kind == UK_SYS:
            if u.op == SYS_MTPS:
                state.psw = (state.psw & ~0o357) | (a & 0o357)
            elif u.op == SYS_SPL:
                state.psw = (state.psw & ~0o340) | ((u.imm & 7) << 5)
            elif u.op == SYS_RESET:
                pass
            else:
                raise UopError(f"SYS desconocida {u.op}")
        else:
            raise UopError(f"tipo de micro-op {u.kind}")
    return pc
