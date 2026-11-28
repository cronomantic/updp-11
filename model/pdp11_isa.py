"""Modelo de referencia del juego de instrucciones PDP-11 (nivel ISA).

Escrito de forma independiente al RTL, al estilo de SIMH: el PC es un registro
más (así #n, @#a, a y @a salen solos de los modos 2, 3, 6 y 7), y cada
instrucción se ejecuta en el orden natural del manual. Semántica de un
PDP-11/40 (la fuente de "OPR R,(R)+" es el valor inicial de R) con las
desviaciones documentadas de esta implementación:

  - -(PC) y @-(PC) son modos reservados (trap a 010).
  - SOB con R7 es reservado (trap a 010).
  - Todo trap de instrucción (EMT, TRAP, BPT, IOT, reservada, JMP/JSR modo 0)
    ocurre antes de cualquier efecto lateral y apila la dirección siguiente
    al opcode.
  - Dirección de instrucción impar: trap a 004 apilando el PC impar.
  - EIS (MUL, DIV, ASH, ASHC) como SIMH (pdp11_cpu.c, J11/11-70); con
    eis=False son reservadas. FIS, FPU, MFPI/MTPI, MFPT: reservados (trap a 010).
  - PSW mapeado en 177776 (psw_mmio=True): las escrituras no cambian el bit T.
  - Con odd_trap=True, un acceso de palabra impar a un dato, o un acceso a la
    zona inexistente nxm=(desde, hasta), provoca un trap a 004 que apila la
    dirección siguiente a la instrucción completa; los efectos laterales ya
    hechos se quedan (como el core; los programas de prueba evitan los casos
    en que el orden importa). Con odd_trap=False lanza OddAddress / NXM.
  - Un fetch en dirección impar o inexistente: trap a 004 apilando su dirección.

Uso: cpu = CPU(); cpu.r[...] = ...; cpu.mem[...]; cpu.step()
Un acceso de palabra a dirección impar en un dato lanza OddAddress.
"""

from alu_ref import alu, OP

M16 = 0xFFFF


class OddAddress(Exception):
    pass


class NXM(Exception):
    """Acceso a memoria inexistente."""


class _FetchFault(Exception):
    pass


def n_ext(ir):
    """Palabras de extensión que usa la instrucción ir."""
    def ext(field):
        m, r = (field >> 3) & 7, field & 7
        return int(m in (6, 7) or (r == 7 and m in (2, 3)))
    b15, op3, op6 = ir >> 15, (ir >> 12) & 7, (ir >> 6) & 0o77
    if op3 in (1, 2, 3, 4, 5, 6):
        return ext((ir >> 6) & 0o77) + ext(ir & 0o77)
    one = False
    if op3 == 7 and not b15 and ((ir >> 9) & 7) in (0, 1, 2, 3, 4):   # EIS, XOR
        one = True
    elif op3 == 0:
        if 0o50 <= op6 <= 0o63 or op6 == 0o67 or (b15 and op6 == 0o64):
            one = True
        elif not b15 and (op6 in (0o01, 0o03) or (ir >> 9) == 0o04):
            one = True
    return ext(ir & 0o77) if one else 0


class _Trap(Exception):
    def __init__(self, vec, pc=None):
        super().__init__(vec)
        self.vec = vec
        self.pc = pc


def sext8(v):
    v &= 0xFF
    return v | 0xFF00 if v & 0x80 else v


def eis_calc(op, hi, lo, src2):
    """MUL (0), DIV (1), ASH (2), ASHC (3) como SIMH (pdp11_cpu.c).

    hi = R, lo = R|1 (con R impar, el mismo valor), src2 = operando.
    Devuelve (nuevo R, nuevo R|1, NZVC). Si DIV falla, R y R|1 vuelven tal
    cual. ASH no usa lo y devuelve lo sin cambios.
    """
    def s16(v):
        return v - 0x10000 if v & 0x8000 else v

    def s32(v):
        v &= 0xFFFFFFFF
        return v - 0x100000000 if v & 0x80000000 else v

    n = z = v = c = 0
    if op == 0:                                     # MUL
        d = s16(hi) * s16(src2)
        hi, lo = (d >> 16) & M16, d & M16
        n, z, c = d < 0, d == 0, not (-0o100000 <= d <= 0o77777)
    elif op == 1:                                   # DIV
        src = (hi << 16) | lo
        if src2 == 0:
            z = v = c = 1
        elif src == 0x80000000 and src2 == 0xFFFF:
            v = 1
        else:
            s, d2 = s32(src), s16(src2)
            q = abs(s) // abs(d2)
            if (s < 0) != (d2 < 0):
                q = -q                              # división de C: hacia cero
            n = q < 0
            if not (-0o100000 <= q <= 0o77777):
                v = 1
            else:
                hi, lo = q & M16, (s - d2 * q) & M16
                z = q == 0
    elif op == 2:                                   # ASH
        k = src2 & 0o77
        sign = hi >> 15
        src = s16(hi)
        if k == 0:
            d = src
        elif k <= 15:
            d = src << k
            i = (src >> (16 - k)) & M16
            v = i != (0xFFFF if d & 0x8000 else 0)
            c = i & 1
        elif k <= 31:
            d = 0
            v = src != 0
            c = (src << (k - 16)) & 1
        elif k == 32:
            d = -sign
            c = sign
        else:
            d = (src >> (64 - k)) | (-sign << (k - 32))
            c = (src >> (63 - k)) & 1
        hi = d & M16
        n, z = hi >> 15, hi == 0
    else:                                           # ASHC
        k = src2 & 0o77
        sign = hi >> 15
        src = s32((hi << 16) | lo)
        if k == 0:
            d = src
        elif k <= 31:
            d = (src << k) & 0xFFFFFFFF
            i = (src >> (32 - k)) | (-sign << k)
            v = i != (-1 if d & 0x80000000 else 0)
            c = i & 1
        elif k == 32:
            d = -sign
            c = sign
        else:
            d = (src >> (64 - k)) | (-sign << (k - 32))
            c = (src >> (63 - k)) & 1
        hi, lo = (d >> 16) & M16, d & M16
        n, z = hi >> 15, (hi | lo) == 0
    cc = (int(bool(n)) << 3) | (int(bool(z)) << 2) | (int(bool(v)) << 1) | int(bool(c))
    return hi, lo, cc


class CPU:
    PSW_ADDR = 0o177776

    def __init__(self, psw_mmio=True, odd_trap=False, nxm=None, eis=True):
        self.r = [0] * 8          # R0..R7 (R7 = PC)
        self.psw = 0
        self.mem = bytearray(65536)
        self.halted = False
        self.waiting = False
        self.psw_mmio = psw_mmio
        self.odd_trap = odd_trap
        self.nxm = nxm            # (desde, hasta): rango de bytes inexistente
        self.eis = eis
        self.resets = 0

    def check_nxm(self, a):
        if self.nxm and self.nxm[0] <= a < self.nxm[1]:
            raise NXM(a)

    # ---------------------------------------------------------------- memoria
    def is_psw(self, a):
        return self.psw_mmio and (a & 0xFFFE) == self.PSW_ADDR

    def set_psw_mmio(self, v):
        self.psw = (v & ~0o20) | (self.psw & 0o20)      # el bit T no se escribe

    def rw(self, a):
        a &= M16
        if a & 1:
            raise OddAddress(a)
        self.check_nxm(a)
        if self.is_psw(a):
            return self.psw
        return self.mem[a] | (self.mem[a + 1] << 8)

    def ww(self, a, v):
        a &= M16
        if a & 1:
            raise OddAddress(a)
        self.check_nxm(a)
        if self.is_psw(a):
            self.set_psw_mmio(v & M16)
            return
        self.mem[a] = v & 0xFF
        self.mem[a + 1] = (v >> 8) & 0xFF

    def rb(self, a):
        a &= M16
        self.check_nxm(a)
        if self.is_psw(a):
            return (self.psw >> 8) & 0xFF if a & 1 else self.psw & 0xFF
        return self.mem[a]

    def wb(self, a, v):
        a &= M16
        self.check_nxm(a)
        if self.is_psw(a):
            if a & 1:
                self.set_psw_mmio((self.psw & 0xFF) | ((v & 0xFF) << 8))
            else:
                self.set_psw_mmio((self.psw & 0xFF00) | (v & 0xFF))
            return
        self.mem[a] = v & 0xFF

    def fetch(self):
        a = self.r[7]
        if a & 1 or (self.nxm and self.nxm[0] <= a < self.nxm[1]):
            raise _FetchFault(a)
        v = self.mem[a] | (self.mem[(a + 1) & M16] << 8)   # el fetch no ve el PSW mapeado
        self.r[7] = (self.r[7] + 2) & M16
        return v

    # ---------------------------------------------------------------- flags
    @property
    def cc(self):
        return self.psw & 0xF

    def set_cc(self, cc):
        self.psw = (self.psw & ~0xF) | (cc & 0xF)

    # ---------------------------------------------------------------- operandos
    def ea(self, mode, reg, byte):
        """Dirección efectiva (modos 1..7), con sus efectos laterales."""
        inc = 1 if (byte and reg < 6) else 2
        r = self.r
        if mode == 1:
            return r[reg]
        if mode == 2:
            a = r[reg]
            r[reg] = (r[reg] + inc) & M16
            return a
        if mode == 3:
            a = self.rw(r[reg])
            r[reg] = (r[reg] + 2) & M16
            return a
        if mode == 4:
            if reg == 7:
                raise _Trap(0o10)
            r[reg] = (r[reg] - inc) & M16
            return r[reg]
        if mode == 5:
            if reg == 7:
                raise _Trap(0o10)
            r[reg] = (r[reg] - 2) & M16
            return self.rw(r[reg])
        if mode == 6:
            x = self.fetch()
            return (r[reg] + x) & M16
        if mode == 7:
            x = self.fetch()
            return self.rw((r[reg] + x) & M16)
        raise ValueError("modo 0 no tiene dirección")

    def check_resv(self, mode, reg):
        if reg == 7 and mode in (4, 5):
            raise _Trap(0o10)

    def read_op(self, mode, reg, byte):
        """Lee un operando; devuelve (valor, dirección o None si es registro)."""
        self.check_resv(mode, reg)
        if mode == 0:
            v = self.r[reg]
            return (v & 0xFF if byte else v), None
        a = self.ea(mode, reg, byte)
        return (self.rb(a) if byte else self.rw(a)), a

    def dst_addr(self, mode, reg, byte):
        self.check_resv(mode, reg)
        return None if mode == 0 else self.ea(mode, reg, byte)

    def write_dst(self, reg, addr, byte, v, sext=False):
        if addr is None:
            if byte:
                if sext:
                    self.r[reg] = sext8(v)
                else:
                    self.r[reg] = (self.r[reg] & 0xFF00) | (v & 0xFF)
            else:
                self.r[reg] = v & M16
        elif byte:
            self.wb(addr, v)
        else:
            self.ww(addr, v)

    def push(self, v):
        self.r[6] = (self.r[6] - 2) & M16
        self.ww(self.r[6], v)

    def pop(self):
        v = self.rw(self.r[6])
        self.r[6] = (self.r[6] + 2) & M16
        return v

    def trap(self, vec, pc):
        # Como SIMH: se lee el vector, luego se apilan PSW y PC
        new_pc = self.rw(vec)
        new_psw = self.rw(vec + 2)
        sp = self.r[6]
        self.ww(sp - 2, self.psw)
        self.ww(sp - 4, pc)
        self.r[6] = (sp - 4) & M16
        self.r[7] = new_pc
        self.psw = new_psw

    def alu(self, name, byte, a, b):
        y, cc, _ = alu(OP[name], byte, a & M16, b & M16, self.cc)
        self.set_cc(cc)
        return y

    # ---------------------------------------------------------------- ejecución
    def interrupt(self, vec):
        """Acepta una interrupción entre instrucciones."""
        self.waiting = False
        self.trap(vec, self.r[7])

    def step(self):
        ipc = self.r[7]
        try:
            ir = self.fetch()
        except _FetchFault:
            self.trap(0o4, ipc)
            return
        regs = list(self.r)
        try:
            self.precheck(ir)
            self.execute(ir)
        except _Trap as t:
            self.r = regs                 # sin efectos laterales
            self.trap(t.vec, (ipc + 2) & M16)
        except _FetchFault:               # palabra de extensión inexistente
            self.r = regs
            self.trap(0o4, ipc)
        except (OddAddress, NXM):
            if not self.odd_trap:
                raise
            self.trap(0o4, (ipc + 2 + 2 * n_ext(ir)) & M16)

    def precheck(self, ir):
        """Modos reservados en cualquier operando: trap antes de ejecutar."""
        b15 = ir >> 15
        op3 = (ir >> 12) & 7
        op6 = (ir >> 6) & 0o77
        src = ((ir >> 9) & 7, (ir >> 6) & 7)
        dst = ((ir >> 3) & 7, ir & 7)
        ops = []
        if op3 in (1, 2, 3, 4, 5, 6):
            ops = [src, dst]
        elif op3 == 7 and not b15 and ((ir >> 9) & 7) == 4:      # XOR
            ops = [dst]
        elif op3 == 7 and not b15 and ((ir >> 9) & 7) < 4 and self.eis:   # EIS
            ops = [dst]
        elif op3 == 0 and (0o50 <= op6 <= 0o63 or op6 == 0o67            # 1 op., SXT, MFPS
                           or (not b15 and op6 in (0o01, 0o03))           # JMP, SWAB
                           or (b15 and op6 == 0o64)                       # MTPS
                           or (not b15 and (ir >> 9) == 0o04)):           # JSR
            ops = [dst]
        for m, rg in ops:
            self.check_resv(m, rg)

    def execute(self, ir):
        r = self.r
        b15 = ir >> 15
        op3 = (ir >> 12) & 7
        op6 = (ir >> 6) & 0o77
        sm, sr = (ir >> 9) & 7, (ir >> 6) & 7
        dm, dr = (ir >> 3) & 7, ir & 7

        # ---- doble operando
        if op3 in (1, 2, 3, 4, 5, 6):
            byte = b15 and op3 != 6
            name = {1: "MOV", 2: "CMP", 3: "BIT", 4: "BIC", 5: "BIS",
                    6: "SUB" if b15 else "ADD"}[op3]
            src, _ = self.read_op(sm, sr, byte)
            if name == "MOV":
                addr = self.dst_addr(dm, dr, byte)
                v = self.alu("MOV", byte, src, 0)
                self.write_dst(dr, addr, byte, v, sext=True)
            elif name in ("CMP", "BIT"):
                dst, _ = self.read_op(dm, dr, byte)
                self.alu(name, byte, src, dst)
            else:
                dst, addr = self.read_op(dm, dr, byte)
                v = self.alu(name, byte, src, dst)
                self.write_dst(dr, addr, byte, v)
            return

        if op3 == 7:
            if b15:
                raise _Trap(0o10)                       # FPU
            if sm == 4:                                 # XOR
                src = r[sr]
                dst, addr = self.read_op(dm, dr, False)
                self.write_dst(dr, addr, False, self.alu("XOR", 0, src, dst))
                return
            if sm == 7:                                 # SOB
                if sr == 7:
                    raise _Trap(0o10)
                r[sr] = (r[sr] - 1) & M16
                if r[sr] != 0:
                    r[7] = (r[7] - 2 * (ir & 0o77)) & M16
                return
            if sm < 4 and self.eis:                     # MUL, DIV, ASH, ASHC
                src2, _ = self.read_op(dm, dr, False)
                self.eis_op(sm, sr, src2)
                return
            raise _Trap(0o10)                           # FIS, 076

        # ---- op3 == 0
        if (ir >> 11) & 0o17 == 0 and (b15 or (ir >> 8) & 7):   # saltos
            cond = (b15 << 3) | ((ir >> 8) & 7)
            if self.cond(cond):
                off = ir & 0xFF
                if off & 0x80:
                    off -= 0x100
                r[7] = (r[7] + 2 * off) & M16
            return
        if b15 and (ir >> 8) == 0o210:
            raise _Trap(0o30)                           # EMT
        if b15 and (ir >> 8) == 0o211:
            raise _Trap(0o34)                           # TRAP

        if not b15:
            if ir == 0:
                self.halted = True
                return
            if ir == 1:
                self.waiting = True
                return
            if ir in (2, 6):                            # RTI, RTT
                r[7] = self.pop()
                self.psw = self.pop()
                return
            if ir == 3:
                raise _Trap(0o14)
            if ir == 4:
                raise _Trap(0o20)
            if ir == 5:
                self.resets += 1                        # RESET
                return
            if op6 == 0o01:                             # JMP
                if dm == 0:
                    raise _Trap(0o4)
                r[7] = self.dst_addr(dm, dr, False)
                return
            if (ir >> 3) == 0o0020:                     # RTS
                r[7] = r[dr]
                r[dr] = self.pop()
                return
            if (ir >> 3) == 0o0023:                     # SPL
                self.psw = (self.psw & ~0o340) | ((ir & 7) << 5)
                return
            if (ir >> 5) == 0o005:                      # códigos de condición
                mask = ir & 0o17
                if ir & 0o20:
                    self.psw |= mask
                else:
                    self.psw &= ~mask
                return
            if op6 == 0o03:                             # SWAB
                dst, addr = self.read_op(dm, dr, False)
                self.write_dst(dr, addr, False, self.alu("SWAB", 0, 0, dst))
                return
            if (ir >> 9) == 0o04:                       # JSR
                if dm == 0:
                    raise _Trap(0o4)
                t = self.dst_addr(dm, dr, False)
                self.push(r[sr])
                r[sr] = r[7]
                r[7] = t
                return
            if op6 == 0o64:                             # MARK
                r[6] = (r[7] + 2 * (ir & 0o77)) & M16
                r[7] = r[5]
                r[5] = self.pop()
                return
            if op6 == 0o67:                             # SXT
                addr = self.dst_addr(dm, dr, False)
                self.write_dst(dr, addr, False, self.alu("SXT", 0, 0, 0))
                return

        if 0o50 <= op6 <= 0o63:                         # un operando
            name = ["CLR", "COM", "INC", "DEC", "NEG", "ADC", "SBC", "TST",
                    "ROR", "ROL", "ASR", "ASL"][op6 - 0o50]
            byte = bool(b15)
            if name == "CLR":
                addr = self.dst_addr(dm, dr, byte)
                self.write_dst(dr, addr, byte, self.alu("CLR", byte, 0, 0))
            elif name == "TST":
                dst, _ = self.read_op(dm, dr, byte)
                self.alu("TST", byte, 0, dst)
            else:
                dst, addr = self.read_op(dm, dr, byte)
                self.write_dst(dr, addr, byte, self.alu(name, byte, 0, dst))
            return

        if b15 and op6 == 0o64:                         # MTPS
            src, _ = self.read_op(dm, dr, True)
            self.psw = (self.psw & ~0o357) | (src & 0o357)
            return
        if b15 and op6 == 0o67:                         # MFPS
            addr = self.dst_addr(dm, dr, True)
            v = self.alu("MOV", 1, self.psw & 0xFF, 0)
            self.write_dst(dr, addr, True, v, sext=True)
            return

        raise _Trap(0o10)

    def eis_op(self, op, rn, src2):
        """MUL, DIV, ASH, ASHC sobre el registro rn y el operando src2."""
        r = self.r
        hi, lo, cc = eis_calc(op, r[rn], r[rn | 1], src2)
        r[rn] = hi
        if op != 2:                     # ASH solo escribe rn
            r[rn | 1] = lo              # con rn impar, el mismo registro
        self.set_cc(cc)

    def cond(self, c):
        n, z, v, cy = (self.psw >> 3) & 1, (self.psw >> 2) & 1, (self.psw >> 1) & 1, self.psw & 1
        return {
            1: True, 2: not z, 3: bool(z), 4: not (n ^ v), 5: bool(n ^ v),
            6: not (z or (n ^ v)), 7: bool(z or (n ^ v)),
            8: not n, 9: bool(n), 10: not (cy or z), 11: bool(cy or z),
            12: not v, 13: bool(v), 14: not cy, 15: bool(cy),
        }[c]
