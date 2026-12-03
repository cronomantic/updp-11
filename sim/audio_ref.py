"""Reference model of the sound by samples (rtl/periph/updp11_audio.v, docs/audio.md).

AudioRef keeps the registers and the voices; write() and read() are the CPU's
accesses (reg: the word of the window, 0-11), mix(mem, wave, vol) makes one
output sample (mem: the VRAM, bytes; wave and vol: the square wave of
updp11_sound) and returns (left, right) as 16-bit values. irq is the
interrupt request (ack() clears it, as irq_ack does).
"""


def _sb(b):
    return b - 256 if b & 0x80 else b


def _merge(old, val, sel):
    return ((val if sel & 2 else old) & 0xFF00) | ((val if sel & 1 else old) & 0x00FF)


def _sat(s):
    q = s >> 3
    return max(-32768, min(32767, q)) & 0xFFFF


class AudioRef:
    def __init__(self):
        self.flags = self.on = self.ie = self.st_p = self.vsel = 0
        self.n_adr = [0] * 8
        self.n_len = [1] * 8
        self.rate = [0x1000] * 8
        self.vol = [0] * 8
        self.one = [0] * 8
        self.c_adr = [0] * 8
        self.c_len = [1] * 8
        self.pos = [0] * 8          # sample x 4096 + fraction
        self.irq = 0

    def _irq_off(self):
        if self.flags & self.ie == 0:
            self.irq = 0

    def write(self, reg, val, sel=3):
        v = self.vsel
        if reg == 0:
            if sel & 1:
                self.flags &= ~val & 0xFF
        elif reg == 1:
            if sel & 1:
                d = val & 0xFF
                self.st_p = (self.st_p | (d & ~self.on)) & d
                self.on = d
        elif reg == 2:
            if sel & 1:
                d = val & 0xFF
                if d & ~self.ie & self.flags:
                    self.irq = 1
                self.ie = d
        elif reg == 3:
            if sel & 1:
                self.vsel = val & 7
        elif reg == 4:
            self.n_adr[v] = (self.n_adr[v] & 0x1F0000) | _merge(self.n_adr[v] & 0xFFFF, val, sel)
        elif reg == 5:
            if sel & 1:
                self.n_adr[v] = (self.n_adr[v] & 0xFFFF) | ((val & 0x1F) << 16)
        elif reg == 6:
            self.n_len[v] = (self.n_len[v] & 0x1F0000) | _merge(self.n_len[v] & 0xFFFF, val, sel)
        elif reg == 7:
            if sel & 1:
                self.n_len[v] = (self.n_len[v] & 0xFFFF) | ((val & 0x1F) << 16)
        elif reg == 8:
            self.rate[v] = _merge(self.rate[v], val, sel)
        elif reg == 9:
            self.vol[v] = _merge(self.vol[v], val, sel)
        elif reg == 10:
            if sel & 1:
                self.one[v] = val & 1
        self._irq_off()

    def read(self, reg):
        v = self.vsel
        return {0: self.flags, 1: self.on, 2: self.ie, 3: self.vsel,
                4: self.n_adr[v] & 0xFFFF, 5: self.n_adr[v] >> 16,
                6: self.n_len[v] & 0xFFFF, 7: self.n_len[v] >> 16,
                8: self.rate[v], 9: self.vol[v], 10: self.one[v],
                11: (self.pos[v] >> 12) & 0xFFFF}.get(reg, 0)

    def ack(self):
        self.irq = 0

    def mix(self, mem, wave=0, svol=0):
        acc_l = acc_r = 0
        fset = 0
        for v in range(8):
            bit = 1 << v
            if not self.on & bit:
                continue
            if self.st_p & bit:             # just started: its first buffer
                self.c_adr[v], self.c_len[v] = self.n_adr[v], self.n_len[v]
                self.pos[v] = 0
                self.st_p &= ~bit
                fset |= bit
            pa = (self.c_adr[v] + (self.pos[v] >> 12)) & 0x1FFFFF
            s0 = _sb(mem[pa])
            s1 = _sb(mem[(pa + 1) & 0x1FFFFF])
            y = s0 + (((s1 - s0) * (self.pos[v] & 0xFFF)) >> 12)
            acc_l += y * (self.vol[v] & 0xFF)
            acc_r += y * (self.vol[v] >> 8)
            pn = self.pos[v] + self.rate[v]
            pi = (pn >> 12) & 0x1FFFFF
            if pi >= self.c_len[v]:         # the end of the buffer
                self.pos[v] = ((pi - self.c_len[v]) << 12) | (pn & 0xFFF)
                fset |= bit
                if self.one[v]:
                    self.on &= ~bit
                else:
                    self.c_adr[v], self.c_len[v] = self.n_adr[v], self.n_len[v]
            else:
                self.pos[v] = pn
        sq = svol * 2048 if wave else -svol * 2048
        self.flags |= fset
        if fset & self.ie:
            self.irq = 1
        return _sat(acc_l + sq), _sat(acc_r + sq)
