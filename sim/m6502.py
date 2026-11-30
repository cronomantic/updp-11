"""Model of the NMOS 6502 (instruction level), reference for the 6502 -> PDP-11 translator.

The same 6502 program runs here and, translated, on the PDP-11 ISA model;
memory and registers are compared afterwards. Written from the documented
behaviour of the NMOS part (MCS6500 programming manual, 6502.org notes):

  - the 151 documented opcodes with their NMOS cycle counts: +1 when an
    indexed read (abs,X  abs,Y  (zp),Y) crosses a page (stores and
    read-modify-write never add it), +1 for a taken branch and +1 more when
    it lands on another page than the next instruction
  - zp,X  zp,Y and (zp,X) wrap inside page 0; a (zp,X) or (zp),Y pointer
    read at $FF takes its high byte from $00
  - JMP ($xxFF) takes the high byte from $xx00 (the NMOS bug)
  - BIT copies bits 7 and 6 of memory to N and V, Z from A AND memory
  - decimal ADC/SBC: the result and C are right for valid BCD. The other
    flags follow the NMOS part as Bruce Clark describes it ("Decimal Mode",
    6502.org): ADC takes Z from the binary sum and N, V from the result
    before the high nibble adjust; SBC sets N, V, Z as in binary mode
  - BRK pushes PC+2 and P with B set, sets I (D untouched, as on the NMOS)
    and jumps through $FFFE; PHP pushes B set; PLP and RTI leave B alone
  - an undocumented opcode raises IllegalOpcode before any side effect
B is just a latch for the p property (the real part has no B flip-flop).
There are no external interrupts (IRQ/NMI) nor bus-level timing.

Usage:
  cpu = CPU6502()
  cpu.load(0x0200, code)            # bytes or a list of ints
  cpu.reset(0x0200)                 # PC, S = $FF, I = 1, D = 0
  why = cpu.run(10000)              # "brk", "stop" or "limit"
  cpu.a, cpu.x, cpu.y, cpu.s, cpu.pc, cpu.p, cpu.C, cpu.mem[...]
  n = cpu.step()                    # one instruction, returns its cycles
  cpu.trace = lambda pc, op: print(f"{pc:04X} {op:02X}")
Memory goes through read() and write(): a subclass can put devices there.
"""

# Mnemonic, then (opcode, addressing mode, cycles) for each mode; a "+" after
# the cycles means one more when the indexed address crosses a page.
#   imp implied  acc A  imm #n  zp  zpx zp,X  zpy zp,Y  abs  abx abs,X
#   aby abs,Y  izx (zp,X)  izy (zp),Y  ind (abs)  rel branch offset
_TABLE = """
ADC 69 imm 2  65 zp 3  75 zpx 4  6D abs 4  7D abx 4+  79 aby 4+  61 izx 6  71 izy 5+
AND 29 imm 2  25 zp 3  35 zpx 4  2D abs 4  3D abx 4+  39 aby 4+  21 izx 6  31 izy 5+
ASL 0A acc 2  06 zp 5  16 zpx 6  0E abs 6  1E abx 7
BCC 90 rel 2
BCS B0 rel 2
BEQ F0 rel 2
BIT 24 zp 3  2C abs 4
BMI 30 rel 2
BNE D0 rel 2
BPL 10 rel 2
BRK 00 imp 7
BVC 50 rel 2
BVS 70 rel 2
CLC 18 imp 2
CLD D8 imp 2
CLI 58 imp 2
CLV B8 imp 2
CMP C9 imm 2  C5 zp 3  D5 zpx 4  CD abs 4  DD abx 4+  D9 aby 4+  C1 izx 6  D1 izy 5+
CPX E0 imm 2  E4 zp 3  EC abs 4
CPY C0 imm 2  C4 zp 3  CC abs 4
DEC C6 zp 5  D6 zpx 6  CE abs 6  DE abx 7
DEX CA imp 2
DEY 88 imp 2
EOR 49 imm 2  45 zp 3  55 zpx 4  4D abs 4  5D abx 4+  59 aby 4+  41 izx 6  51 izy 5+
INC E6 zp 5  F6 zpx 6  EE abs 6  FE abx 7
INX E8 imp 2
INY C8 imp 2
JMP 4C abs 3  6C ind 5
JSR 20 abs 6
LDA A9 imm 2  A5 zp 3  B5 zpx 4  AD abs 4  BD abx 4+  B9 aby 4+  A1 izx 6  B1 izy 5+
LDX A2 imm 2  A6 zp 3  B6 zpy 4  AE abs 4  BE aby 4+
LDY A0 imm 2  A4 zp 3  B4 zpx 4  AC abs 4  BC abx 4+
LSR 4A acc 2  46 zp 5  56 zpx 6  4E abs 6  5E abx 7
NOP EA imp 2
ORA 09 imm 2  05 zp 3  15 zpx 4  0D abs 4  1D abx 4+  19 aby 4+  01 izx 6  11 izy 5+
PHA 48 imp 3
PHP 08 imp 3
PLA 68 imp 4
PLP 28 imp 4
ROL 2A acc 2  26 zp 5  36 zpx 6  2E abs 6  3E abx 7
ROR 6A acc 2  66 zp 5  76 zpx 6  6E abs 6  7E abx 7
RTI 40 imp 6
RTS 60 imp 6
SBC E9 imm 2  E5 zp 3  F5 zpx 4  ED abs 4  FD abx 4+  F9 aby 4+  E1 izx 6  F1 izy 5+
SEC 38 imp 2
SED F8 imp 2
SEI 78 imp 2
STA 85 zp 3  95 zpx 4  8D abs 4  9D abx 5  99 aby 5  81 izx 6  91 izy 6
STX 86 zp 3  96 zpy 4  8E abs 4
STY 84 zp 3  94 zpx 4  8C abs 4
TAX AA imp 2
TAY A8 imp 2
TSX BA imp 2
TXA 8A imp 2
TXS 9A imp 2
TYA 98 imp 2
"""


def _parse_table():
    ops = {}
    for line in _TABLE.strip().splitlines():
        name, *rest = line.split()
        for i in range(0, len(rest), 3):
            op, mode, cyc = int(rest[i], 16), rest[i + 1], rest[i + 2]
            assert op not in ops, f"opcode {op:02X} twice"
            ops[op] = (name, mode, int(cyc.rstrip("+")), cyc.endswith("+"))
    return ops


# opcode -> (mnemonic, mode, cycles, page-cross penalty)
OPCODES = _parse_table()


class IllegalOpcode(Exception):
    """An undocumented opcode: the model does not run it."""

    def __init__(self, opcode, address):
        super().__init__(f"undocumented 6502 opcode ${opcode:02X} at ${address:04X}")
        self.opcode = opcode
        self.address = address


class CPU6502:
    """NMOS 6502. Registers a, x, y, s, pc; flags N V B D I Z C (0 or 1)."""

    def __init__(self):
        self.mem = bytearray(65536)
        self.a = self.x = self.y = 0
        self.s = 0xFF
        self.pc = 0
        self.N = self.V = self.B = self.D = self.I = self.Z = self.C = 0
        self.cycles = 0                 # total since reset()
        self.trace = None               # trace(pc, opcode) before each instruction
        self._crossed = False           # the last indexed address crossed a page
        self._dispatch = [None] * 256
        for op, (name, mode, cyc, pen) in OPCODES.items():
            self._dispatch[op] = (getattr(self, "op_" + name.lower()),
                                  getattr(self, "_am_" + mode), cyc, pen)

    # --- state --------------------------------------------------------------

    @property
    def p(self):
        """Status byte NV1BDIZC (bit 5 always reads 1)."""
        return (self.N << 7 | self.V << 6 | 0x20 | self.B << 4 | self.D << 3
                | self.I << 2 | self.Z << 1 | self.C)

    @p.setter
    def p(self, v):
        self.B = (v >> 4) & 1
        self._set_p(v)

    def _set_p(self, v):
        """P as PLP and RTI load it: everything but B."""
        self.N, self.V = (v >> 7) & 1, (v >> 6) & 1
        self.D, self.I = (v >> 3) & 1, (v >> 2) & 1
        self.Z, self.C = (v >> 1) & 1, v & 1

    def reset(self, pc):
        """Start at pc with S = $FF, I = 1, D = 0 (no vector read)."""
        self.pc = pc & 0xFFFF
        self.s = 0xFF
        self.I, self.D = 1, 0
        self.cycles = 0

    def load(self, adr, data):
        """Copy bytes (or a list of ints) to memory from adr."""
        for i, b in enumerate(data):
            self.mem[(adr + i) & 0xFFFF] = b & 0xFF

    def read(self, adr):
        return self.mem[adr]

    def write(self, adr, v):
        self.mem[adr] = v & 0xFF

    # --- execution ----------------------------------------------------------

    def step(self):
        """Run one instruction; returns its cycles."""
        pc = self.pc
        op = self.read(pc)
        if self.trace:
            self.trace(pc, op)
        entry = self._dispatch[op]
        if entry is None:
            raise IllegalOpcode(op, pc)
        fn, mode, cyc, pen = entry
        self.pc = (pc + 1) & 0xFFFF
        self._crossed = False
        extra = fn(mode())              # branches return their extra cycles
        if pen and self._crossed:
            cyc += 1
        if extra:
            cyc += extra
        self.cycles += cyc
        return cyc

    def run(self, max_steps, stop_at=None, stop_on_brk=True):
        """Run until a BRK (not executed: PC points at it), a stop_at PC (an
        address or a collection of them, checked before every instruction,
        the first one too) or max_steps instructions.
        Returns "brk", "stop" or "limit"."""
        if stop_at is None:
            stops = ()
        elif isinstance(stop_at, int):
            stops = (stop_at,)
        else:
            stops = set(stop_at)
        n = 0
        while True:
            if self.pc in stops:
                return "stop"
            if stop_on_brk and self.read(self.pc) == 0x00:
                return "brk"
            if n >= max_steps:
                return "limit"
            self.step()
            n += 1

    # --- addressing modes: each one returns the effective address -----------

    def _fetch(self):
        v = self.read(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return v

    def _fetch16(self):
        lo = self._fetch()
        return lo | self._fetch() << 8

    def _zp_word(self, z):
        """Pointer in page 0: the high byte of $FF comes from $00."""
        return self.read(z) | self.read((z + 1) & 0xFF) << 8

    def _indexed(self, base, i):
        eff = (base + i) & 0xFFFF
        self._crossed = (base ^ eff) & 0xFF00 != 0
        return eff

    def _am_imp(self):
        return None

    _am_acc = _am_imp                   # None means A for the shifts

    def _am_imm(self):
        adr = self.pc
        self.pc = (adr + 1) & 0xFFFF
        return adr

    def _am_zp(self):
        return self._fetch()

    def _am_zpx(self):
        return (self._fetch() + self.x) & 0xFF

    def _am_zpy(self):
        return (self._fetch() + self.y) & 0xFF

    def _am_abs(self):
        return self._fetch16()

    def _am_abx(self):
        return self._indexed(self._fetch16(), self.x)

    def _am_aby(self):
        return self._indexed(self._fetch16(), self.y)

    def _am_izx(self):
        return self._zp_word((self._fetch() + self.x) & 0xFF)

    def _am_izy(self):
        return self._indexed(self._zp_word(self._fetch()), self.y)

    def _am_ind(self):
        ptr = self._fetch16()           # the high byte does not carry: JMP ($xxFF)
        return self.read(ptr) | self.read((ptr & 0xFF00) | ((ptr + 1) & 0xFF)) << 8

    def _am_rel(self):
        off = self._fetch()
        if off & 0x80:
            off -= 0x100
        return (self.pc + off) & 0xFFFF

    # --- helpers ------------------------------------------------------------

    def _nz(self, v):
        self.N = v >> 7
        self.Z = int(v == 0)
        return v

    def _push(self, v):
        self.write(0x100 | self.s, v)
        self.s = (self.s - 1) & 0xFF

    def _pull(self):
        self.s = (self.s + 1) & 0xFF
        return self.read(0x100 | self.s)

    def _rmw(self, adr, f):
        """Read-modify-write on A (adr None) or memory, setting N and Z."""
        if adr is None:
            self.a = self._nz(f(self.a))
        else:
            self.write(adr, self._nz(f(self.read(adr))))

    def _compare(self, reg, adr):
        d = reg - self.read(adr)
        self.C = int(d >= 0)
        self._nz(d & 0xFF)

    def _branch(self, target, cond):
        if not cond:
            return 0
        extra = 1 if (target ^ self.pc) & 0xFF00 == 0 else 2
        self.pc = target
        return extra

    # --- loads, stores, transfers --------------------------------------------

    def op_lda(self, adr):
        self.a = self._nz(self.read(adr))

    def op_ldx(self, adr):
        self.x = self._nz(self.read(adr))

    def op_ldy(self, adr):
        self.y = self._nz(self.read(adr))

    def op_sta(self, adr):
        self.write(adr, self.a)

    def op_stx(self, adr):
        self.write(adr, self.x)

    def op_sty(self, adr):
        self.write(adr, self.y)

    def op_tax(self, adr):
        self.x = self._nz(self.a)

    def op_tay(self, adr):
        self.y = self._nz(self.a)

    def op_txa(self, adr):
        self.a = self._nz(self.x)

    def op_tya(self, adr):
        self.a = self._nz(self.y)

    def op_tsx(self, adr):
        self.x = self._nz(self.s)

    def op_txs(self, adr):
        self.s = self.x                 # no flags

    # --- arithmetic and logic ------------------------------------------------

    def op_adc(self, adr):
        m, a, c = self.read(adr), self.a, self.C
        s = a + m + c
        if not self.D:
            self.V = (~(a ^ m) & (a ^ s) & 0x80) >> 7
            self.C = s >> 8
            self.a = self._nz(s & 0xFF)
            return
        lo = (a & 0x0F) + (m & 0x0F) + c
        if lo >= 0x0A:
            lo = ((lo + 0x06) & 0x0F) + 0x10
        r = (a & 0xF0) + (m & 0xF0) + lo
        # NMOS flags: Z from the binary sum, N and V before the high adjust
        sr = _signed(a & 0xF0) + _signed(m & 0xF0) + lo
        self.Z = int(s & 0xFF == 0)
        self.N = (r >> 7) & 1
        self.V = int(sr < -128 or sr > 127)
        if r >= 0xA0:
            r += 0x60
        self.C = int(r >= 0x100)
        self.a = r & 0xFF

    def op_sbc(self, adr):
        m, a, c = self.read(adr), self.a, self.C
        s = a + (m ^ 0xFF) + c          # flags as in binary, decimal too (NMOS)
        self.V = ((a ^ m) & (a ^ s) & 0x80) >> 7
        self.C = s >> 8
        self._nz(s & 0xFF)
        if not self.D:
            self.a = s & 0xFF
            return
        lo = (a & 0x0F) - (m & 0x0F) + c - 1
        if lo < 0:
            lo = ((lo - 0x06) & 0x0F) - 0x10
        r = (a & 0xF0) - (m & 0xF0) + lo
        if r < 0:
            r -= 0x60
        self.a = r & 0xFF

    def op_and(self, adr):
        self.a = self._nz(self.a & self.read(adr))

    def op_ora(self, adr):
        self.a = self._nz(self.a | self.read(adr))

    def op_eor(self, adr):
        self.a = self._nz(self.a ^ self.read(adr))

    def op_bit(self, adr):
        m = self.read(adr)
        self.N, self.V = m >> 7, (m >> 6) & 1
        self.Z = int(self.a & m == 0)

    def op_cmp(self, adr):
        self._compare(self.a, adr)

    def op_cpx(self, adr):
        self._compare(self.x, adr)

    def op_cpy(self, adr):
        self._compare(self.y, adr)

    # --- shifts, increments ---------------------------------------------------

    def op_asl(self, adr):
        def f(v):
            self.C = v >> 7
            return (v << 1) & 0xFF
        self._rmw(adr, f)

    def op_lsr(self, adr):
        def f(v):
            self.C = v & 1
            return v >> 1
        self._rmw(adr, f)

    def op_rol(self, adr):
        def f(v):
            r = ((v << 1) | self.C) & 0xFF
            self.C = v >> 7
            return r
        self._rmw(adr, f)

    def op_ror(self, adr):
        def f(v):
            r = (v >> 1) | (self.C << 7)
            self.C = v & 1
            return r
        self._rmw(adr, f)

    def op_inc(self, adr):
        self._rmw(adr, lambda v: (v + 1) & 0xFF)

    def op_dec(self, adr):
        self._rmw(adr, lambda v: (v - 1) & 0xFF)

    def op_inx(self, adr):
        self.x = self._nz((self.x + 1) & 0xFF)

    def op_iny(self, adr):
        self.y = self._nz((self.y + 1) & 0xFF)

    def op_dex(self, adr):
        self.x = self._nz((self.x - 1) & 0xFF)

    def op_dey(self, adr):
        self.y = self._nz((self.y - 1) & 0xFF)

    # --- branches and jumps -------------------------------------------------

    def op_bpl(self, t):
        return self._branch(t, not self.N)

    def op_bmi(self, t):
        return self._branch(t, self.N)

    def op_bvc(self, t):
        return self._branch(t, not self.V)

    def op_bvs(self, t):
        return self._branch(t, self.V)

    def op_bcc(self, t):
        return self._branch(t, not self.C)

    def op_bcs(self, t):
        return self._branch(t, self.C)

    def op_bne(self, t):
        return self._branch(t, not self.Z)

    def op_beq(self, t):
        return self._branch(t, self.Z)

    def op_jmp(self, adr):
        self.pc = adr

    def op_jsr(self, adr):
        ret = (self.pc - 1) & 0xFFFF    # address of the last byte of the JSR
        self._push(ret >> 8)
        self._push(ret & 0xFF)
        self.pc = adr

    def op_rts(self, adr):
        lo = self._pull()
        self.pc = ((self._pull() << 8 | lo) + 1) & 0xFFFF

    def op_brk(self, adr):
        ret = (self.pc + 1) & 0xFFFF    # BRK skips the byte after it
        self._push(ret >> 8)
        self._push(ret & 0xFF)
        self._push(self.p | 0x10)
        self.I = 1
        self.pc = self.read(0xFFFE) | self.read(0xFFFF) << 8

    def op_rti(self, adr):
        self._set_p(self._pull())
        lo = self._pull()
        self.pc = self._pull() << 8 | lo

    # --- stack and flags -----------------------------------------------------

    def op_pha(self, adr):
        self._push(self.a)

    def op_php(self, adr):
        self._push(self.p | 0x10)

    def op_pla(self, adr):
        self.a = self._nz(self._pull())

    def op_plp(self, adr):
        self._set_p(self._pull())

    def op_clc(self, adr):
        self.C = 0

    def op_cld(self, adr):
        self.D = 0

    def op_cli(self, adr):
        self.I = 0

    def op_clv(self, adr):
        self.V = 0

    def op_sec(self, adr):
        self.C = 1

    def op_sed(self, adr):
        self.D = 1

    def op_sei(self, adr):
        self.I = 1

    def op_nop(self, adr):
        pass


def _signed(v):
    return v - 0x100 if v & 0x80 else v
