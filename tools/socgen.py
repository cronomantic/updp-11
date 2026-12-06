"""uPDP-11 SoC generator from a TOML description.

Usage:
  python tools/socgen.py socs/pdp11_classic.toml            # generate everything
  python tools/socgen.py socs/pdp11_classic.toml --check    # is the generated output up to date?
  python tools/socgen.py socs/pdp11_classic.toml --sources  # RTL files it needs

A description produces (see docs/socgen.md):
  - the Verilog of the whole SoC (CPU, debugger, memory, decoder,
    peripherals and interrupts);
  - updp11_soc.h, with the registers and vectors for C (included by updp11.h);
  - updp11_soc.mac (asm11) and updp11_soc.inc (GNU as), with the same symbols;
  - a Markdown page with the memory map and the registers;
  - the machine file of the emulator (emu/), with everything resolved, and
    what the board connects to each device ([emulator] section).

The output paths are given in the [output] section, relative to the repository
root; when missing, they go next to the description.
"""
import argparse
import os
import sys
import tomllib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


class SocError(Exception):
    pass


def o6(v):
    return f"{v:06o}"


def oh(v):
    """Octal with the hexadecimal in parentheses."""
    return f"{v:06o} ({v:04X})"


def log2(n):
    k = n.bit_length() - 1
    if n <= 0 or (1 << k) != n:
        raise SocError(f"{n} is not a power of 2")
    return k


# ---------------------------------------------------------------------------
# Devices
# ---------------------------------------------------------------------------
class Device:
    """A decoder slave with registers, interrupts and pins."""
    kind = ""
    window = 8
    fixed_base = None           # DEC address (if any)
    vectors = ()                # (request suffix, fixed vector or None, default priority)
    regs = ()                   # (name, offset, description)
    bits = ()                   # (symbol, value, description), common to the type
    rtl = ()                    # RTL files
    descr = ""

    def __init__(self, d, idx):
        self.d = d
        self.name = d.get("name", self.default_name(idx))
        if not self.name.isidentifier():
            raise SocError(f"invalid device name: {self.name!r}")
        self.base = d.get("base", self.fixed_base)
        self.prio = d.get("priority")
        self.vec = d.get("vector")
        self.irqs = []          # (request signal, ack signal, vector, priority, symbol)
        known = {"type", "name", "base", "priority", "vector"} | set(self.params())
        extra = set(d) - known
        if extra:
            raise SocError(f"{self.name}: unknown keys: {', '.join(sorted(extra))}")

    def default_name(self, idx):
        return f"{self.kind}{idx}"

    def params(self):
        return {}

    @property
    def up(self):
        return self.name.upper()

    def sym(self, reg):
        return f"{self.up}_{reg}"

    def mask(self):
        return 0xFFFF & ~(self.window - 1)

    def ports(self):
        return []

    def extra(self):
        """Extra windows, after the register window: [(suffix, base, size, what)]."""
        return []

    def instance(self, k):
        """k: decoder index of the register window (the extra() windows
        follow it)."""
        raise NotImplementedError

    def header_regs(self):
        """(symbol, address, comment)."""
        return [(self.sym(r), self.base + off, c) for r, off, c in self.regs]


class DL11(Device):
    kind = "dl11"
    fixed_base = 0o177560
    regs = (("RCSR", 0, "7 DONE, 6 IE"), ("RBUF", 2, "7-0 character; reading it clears DONE"),
            ("XCSR", 4, "7 READY, 6 IE"), ("XBUF", 6, "writing sends the character"))
    rtl = ("rtl/periph/updp11_uart.v", "rtl/periph/updp11_dl11.v")
    descr = "DL11 console"

    def default_name(self, idx):
        return "con"

    def header_regs(self):          # DEC names, no prefix
        return [(r, self.base + off, c) for r, off, c in self.regs]


class KW11L(Device):
    kind = "kw11l"
    window = 2
    fixed_base = 0o177546
    regs = (("LKS", 0, "7 MONITOR (writing 0 clears it), 6 IE"),)
    rtl = ("rtl/periph/updp11_kw11l.v",)
    descr = "KW11-L line clock"

    def default_name(self, idx):
        return "lclk"

    def params(self):
        return {"hz": 50}

    def header_regs(self):
        return [("LKS", self.base, self.regs[0][2])]

    def instance(self, k):
        req, ack = self.irqs[0][0], self.irqs[0][1]
        return f"""    updp11_kw11l #(.CLK_HZ(CLK_HZ), .LINE_HZ(LINE_HZ)) {self.name} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .irq({req}), .irq_ack({ack})
    );
"""


class SWR(Device):
    kind = "swr"
    window = 2
    fixed_base = 0o177570
    rtl = ("rtl/periph/updp11_swr.v",)
    descr = "console switches / display"

    def default_name(self, idx):
        return "swr"

    def header_regs(self):
        return [("SWR", self.base, "switches (on read)"),
                ("DISP", self.base, "display (on write)")]

    def instance(self, k):
        return f"""    updp11_swr {self.name} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .sw(swr_sw), .disp(swr_disp)
    );
"""


class NewDevice(Device):
    """Our own peripherals: 8-byte window, one floating vector."""
    vectors = (("irq", None, 4),)

    def wb(self, k):
        return (f"        .clk(clk), .rst(init),\n"
                f"        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .adr_i(s_adr[2:1]),"
                f" .sel_i(s_sel),\n"
                f"        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]),"
                f" .err_o(s_err[{k}]),\n"
                f"        .stall_o(s_stall[{k}]),\n"
                f"        .irq({self.irqs[0][0]}), .irq_ack({self.irqs[0][1]}),\n")


class GPIO(NewDevice):
    kind = "gpio"
    regs = (("CSR", 0, "7 CHG, 6 IE"), ("DIR", 2, "1 = output"), ("OUT", 4, "outputs"),
            ("IN", 6, "pins (read only)"))
    bits = (("GPIO_CHG", 0o200, "some input has changed (writing 0 clears it)"),
            ("GPIO_IE", 0o100, "interrupt on change"))
    rtl = ("rtl/periph/updp11_gpio.v",)
    descr = "GPIO"

    def params(self):
        return {"bits": 8}

    def width(self):
        w = self.d.get("bits", 8)
        if not 1 <= w <= 16:
            raise SocError(f"{self.name}: bits = {w} (1 to 16)")
        return w

    def ports(self):
        w = self.width()
        r = f"[{w - 1}:0] " if w > 1 else ""
        n = self.name
        return [f"input  wire {r}{n}_i", f"output wire {r}{n}_o", f"output wire {r}{n}_oe"]

    def instance(self, k):
        n = self.name
        return (f"    updp11_gpio #(.W({self.width()})) {n} (\n" + self.wb(k) +
                f"        .gpio_i({n}_i), .gpio_o({n}_o), .gpio_oe({n}_oe)\n    );\n")


class Timer(NewDevice):
    kind = "timer"
    vectors = (("irq", None, 6),)
    regs = (("CSR", 0, "0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF"),
            ("CSB", 2, "reload"), ("CTR", 4, "count (read only)"))
    bits = (("TIM_RUN", 0o1, "counting"), ("TIM_REP", 0o2, "repeat"),
            ("TIM_PS1", 0o0, "prescaler 1"), ("TIM_PS8", 0o4, "prescaler 8"),
            ("TIM_PS64", 0o10, "prescaler 64"), ("TIM_PS1024", 0o14, "prescaler 1024"),
            ("TIM_OUT", 0o40, "level of the waveform output"), ("TIM_IE", 0o100, "interrupt"),
            ("TIM_DONE", 0o200, "end of count (writing 0 clears it)"),
            ("TIM_OVF", 0o100000, "end of count with DONE already set"))
    rtl = ("rtl/periph/updp11_timer.v",)
    descr = "timer"

    def default_name(self, idx):
        return f"tim{idx}"

    def ports(self):
        return [f"output wire {self.name}_out"]

    def instance(self, k):
        n = self.name
        return f"    updp11_timer {n} (\n" + self.wb(k) + f"        .tout({n}_out)\n    );\n"


class SPI(NewDevice):
    kind = "spi"
    regs = (("CSR", 0, "0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS"),
            ("DATA", 2, "writing sends; reading gives what was received"),
            ("DIV", 4, "SCK = clock / (2 (DIV + 1))"))
    bits = (("SPI_CPHA", 0o1, "sample on the second edge"), ("SPI_CPOL", 0o2, "SCK idles high"),
            ("SPI_LSB", 0o4, "low bit first"), ("SPI_IE", 0o100, "interrupt"),
            ("SPI_DONE", 0o200, "ready"), ("SPI_CS0", 0o400, "CS0 active"),
            ("SPI_CS1", 0o1000, "CS1 active"), ("SPI_CS2", 0o2000, "CS2 active"),
            ("SPI_CS3", 0o4000, "CS3 active"))
    rtl = ("rtl/periph/updp11_spi.v",)
    descr = "SPI"

    def params(self):
        return {"cs": 1}

    def ncs(self):
        c = self.d.get("cs", 1)
        if not 1 <= c <= 4:
            raise SocError(f"{self.name}: cs = {c} (1 to 4)")
        return c

    def ports(self):
        n, c = self.name, self.ncs()
        r = f"[{c - 1}:0] " if c > 1 else ""
        return [f"output wire {n}_sck", f"output wire {n}_mosi", f"input  wire {n}_miso",
                f"output wire {r}{n}_cs_n"]

    def instance(self, k):
        n = self.name
        return (f"    updp11_spi #(.NCS({self.ncs()})) {n} (\n" + self.wb(k) +
                f"        .sck({n}_sck), .mosi({n}_mosi), .miso({n}_miso), .cs_n({n}_cs_n)\n    );\n")


class I2C(NewDevice):
    kind = "i2c"
    regs = (("CSR", 0, "0 START, 1 STOP, 2 WRITE, 3 READ, 4 NAK, 5 RXNAK, 6 IE, 7 DONE"),
            ("DATA", 2, "byte sent / received"),
            ("DIV", 4, "SCL = clock / (4 (DIV + 1))"))
    bits = (("I2C_START", 0o1, "start condition"), ("I2C_STOP", 0o2, "stop condition"),
            ("I2C_WRITE", 0o4, "send DATA"), ("I2C_READ", 0o10, "receive into DATA"),
            ("I2C_NAK", 0o20, "answer NACK when reading"),
            ("I2C_RXNAK", 0o40, "the slave did not answer ACK"),
            ("I2C_IE", 0o100, "interrupt"), ("I2C_DONE", 0o200, "ready"))
    rtl = ("rtl/periph/updp11_i2c.v",)
    descr = "I²C"

    def ports(self):
        n = self.name
        return [f"input  wire {n}_scl_i", f"output wire {n}_scl_oe",
                f"input  wire {n}_sda_i", f"output wire {n}_sda_oe"]

    def instance(self, k):
        n = self.name
        return (f"    updp11_i2c {n} (\n" + self.wb(k) +
                f"        .scl_i({n}_scl_i), .scl_oe({n}_scl_oe), .sda_i({n}_sda_i),"
                f" .sda_oe({n}_sda_oe)\n    );\n")


COLORS = ("BLACK", "BLUE", "GREEN", "CYAN", "RED", "MAGENTA", "BROWN", "LIGHT_GRAY",
           "DARK_GRAY", "LIGHT_BLUE", "LIGHT_GREEN", "LIGHT_CYAN", "LIGHT_RED",
           "LIGHT_MAGENTA", "YELLOW", "WHITE")


class VGA(NewDevice):
    kind = "vga"
    regs = (("CSR", 0, "7 VBL (writing 0 clears it), 6 IE, 0 UCH"),
            ("FRM", 2, "frames since reset (read only)"),
            ("UADR", 4, "user characters: (code - C0) x 8 + row; advances with UDAT"),
            ("UDAT", 6, "row at UADR (8 bits)"))
    bits = (("VGA_VBL", 0o200, "vertical retrace started (60 per second)"),
            ("VGA_IE", 0o100, "interrupt on every retrace"),
            ("VGA_UCH", 0o1, "codes C0-FF are the user characters"),
            ("VGA_USER", 0o300, "first code of the user characters"),
            ("VGA_COLS", 40, "characters per row"),
            ("VGA_ROWS", 30, "rows")) + tuple(
        (f"COLOR_{c}", i, f"color {i}") for i, c in enumerate(COLORS))
    rtl = ("rtl/periph/updp11_vga.v",)
    descr = "VGA text screen"

    def default_name(self, idx):
        return "vga" if idx == 0 else f"vga{idx}"

    def params(self):
        return {"screen": 0o160000, "font": "font.hex", "pixel_hz": None}

    def __init__(self, d, idx):
        super().__init__(d, idx)
        self.screen = d.get("screen", 0o160000)
        if self.screen & 0o7777 or not 0o160000 <= self.screen < 0o170000:
            raise SocError(f"{self.name}: the screen goes at 160000 (4 KB aligned, I/O page)")
        # pixel_hz: the picture on a clock of its own (the SoC's inputs <name>_pclk and
        # <name>_prst); without it, on the system clock
        self.pixel_hz = d.get("pixel_hz")
        if self.pixel_hz is not None and (not isinstance(self.pixel_hz, int)
                                          or not 20000000 <= self.pixel_hz <= 30000000):
            raise SocError(f"{self.name}: pixel_hz = {self.pixel_hz} (Hz, about 25 MHz)")

    def extra(self):
        return [("_SCREEN", self.screen, 4096, "screen (40 x 30 words: character and color)")]

    def header_regs(self):
        return super().header_regs() + [(self.sym("SCREEN"), self.screen,
                                         "screen: row x 40 + column; low byte character, high byte color")]

    def ports(self):
        n = self.name
        p = [f"output wire [1:0] {n}_r", f"output wire [1:0] {n}_g",
             f"output wire [1:0] {n}_b", f"output wire {n}_hs", f"output wire {n}_vs"]
        if self.pixel_hz:
            p += [f"input  wire {n}_pclk", f"input  wire {n}_prst"]
        return p

    def instance(self, k):
        n = self.name
        font = self.d.get("font", "font.hex")
        if self.pixel_hz:
            own, pc = ", .OWN_PCLK(1)", f".pclk({n}_pclk), .rst_t({n}_prst)"
        else:
            own, pc = "", ".pclk(clk), .rst_t(rst)"
        lay = (f",\n        .pix_x({n}_pix_x), .pix_y({n}_pix_y), .t_idx({n}_t_idx), "
               f".t_ink({n}_t_ink), .t_vis({n}_t_vis)") if getattr(self, "layer", False) else ""
        return f"""    updp11_vga #(.FONT("{font}"){own}) {n} (
        .clk(clk), .rst(init), {pc},
        .cyc_i(s_cyc), .scr_stb(s_stb[{k + 1}]), .we_i(s_we), .adr_i(s_adr[11:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .scr_dat_o(s_rdat[{k + 1}*16 +: 16]), .scr_ack(s_ack[{k + 1}]),
        .reg_stb(s_stb[{k}]), .reg_dat_o(s_rdat[{k}*16 +: 16]), .reg_ack(s_ack[{k}]),
        .irq({self.irqs[0][0]}), .irq_ack({self.irqs[0][1]}),
        .vga_r({n}_r), .vga_g({n}_g), .vga_b({n}_b),
        .vga_hs({n}_hs), .vga_vs({n}_vs){lay}
    );
    assign s_err[{k}] = 1'b0, s_err[{k + 1}] = 1'b0, s_stall[{k}] = 1'b0, s_stall[{k + 1}] = 1'b0;
"""


class GPU(NewDevice):
    """The 2D GPU (updp11_gpu): the bitmap from the VRAM, the top of the SDRAM, with
    the text of a vga (with pixel_hz) over it. Needs sram_type = "sdram"."""
    kind = "gpu"
    window = 16
    regs = (("CSR", 0, "15 BUSY, 14 EMPTY, 7 FDONE (writing 0 clears it), 6 IE"),
            ("CMD", 2, "the blitter's command FIFO (write); free words (read)"),
            ("DCTL", 4, "0 BMP, 1 TXT, 2 TRN, 7-4 TCOL"),
            ("DISPX", 6, "x of the screen in the VRAM (0-2047), from the next retrace"),
            ("DISPY", 8, "y of the screen in the VRAM (0-1023), from the next retrace"),
            ("PALIDX", 10, "palette entry (0-255); goes on after each PALDAT access"),
            ("PALDAT", 12, "the entry: red 14-10, green 9-5, blue 4-0"),
            ("FENCE", 14, "the label of the last FENCE command"))
    bits = (("GPU_BUSY", 0o100000, "CSR: the blitter works"),
            ("GPU_EMPTY", 0o40000, "CSR: the command FIFO is empty"),
            ("GPU_FDONE", 0o200, "CSR: a FENCE command was reached (writing 0 clears it)"),
            ("GPU_IE", 0o100, "CSR: interrupt on FENCE"),
            ("GPU_BMP", 0o1, "DCTL: the bitmap shows"),
            ("GPU_TXT", 0o2, "DCTL: the text shows"),
            ("GPU_TRN", 0o4, "DCTL: the text's background TCOL is transparent"),
            ("GPU_TCOL", 0o20, "DCTL: TCOL (bits 7-4) is the colour x this"))
    rtl = ("rtl/periph/updp11_gpu.v", "rtl/periph/updp11_blit.v")
    descr = "2D GPU"

    def default_name(self, idx):
        return "gpu" if idx == 0 else f"gpu{idx}"

    def ports(self):
        n = self.name
        return [f"output wire [7:0] {n}_r", f"output wire [7:0] {n}_g",
                f"output wire [7:0] {n}_b", f"output wire {n}_hs", f"output wire {n}_vs"]

    def instance(self, k):
        n, v = self.name, self.vga
        return f"""    updp11_gpu #(.VBASE(21'h{self.vbase:06X})) {n} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .adr_i(s_adr[3:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .irq({self.irqs[0][0]}), .irq_ack({self.irqs[0][1]}),
        .v_req(gv_req), .v_addr(gv_addr), .v_len(gv_len), .v_busy(gv_busy), .v_rdata(gv_rdata),
        .v_rvalid(gv_rvalid),
        .b_req(gb_req), .b_we(gb_we), .b_addr(gb_addr), .b_len(gb_len), .b_busy(gb_busy),
        .b_wdata(gb_wdata), .b_wmask(gb_wmask), .b_wnext(gb_wnext), .b_rdata(gb_rdata),
        .b_rvalid(gb_rvalid),
        .dma_cyc(gd_cyc), .dma_stb(gd_stb), .dma_we(gd_we), .dma_adr(gd_adr), .dma_sel(gd_sel),
        .dma_dat_o(gd_wdat), .dma_dat_i(gd_rdat), .dma_ack(gd_ack), .dma_err(gd_err),
        .dma_stall(gd_stall),
        .pclk({v}_pclk), .pix_x({v}_pix_x), .pix_y({v}_pix_y), .t_idx({v}_t_idx),
        .t_ink({v}_t_ink), .t_vis({v}_t_vis), .hs_i({v}_hs), .vs_i({v}_vs),
        .r({n}_r), .g({n}_g), .b({n}_b), .hs({n}_hs), .vs({n}_vs)
    );
"""


class Audio(NewDevice):
    """Sound by samples (updp11_audio): 8 voices from the GPU's VRAM, mixed in stereo
    at 48 kHz with the square wave of a sound with level = true. Needs the GPU."""
    kind = "audio"
    window = 32
    regs = (("CSR", 0, "7-0: the voices' flags (a buffer taken; writing 1 clears it)"),
            ("ON", 2, "7-0: voice playing (0 -> 1 starts it with its ADR and LEN)"),
            ("IE", 4, "7-0: the flags that interrupt"),
            ("VSEL", 6, "the voice (0-7) of the registers below"),
            ("ADRL", 8, "next buffer: byte address in the VRAM, bits 15-0"),
            ("ADRH", 10, "bits 4-0: address bits 20-16"),
            ("LENL", 12, "next buffer: length in samples, bits 15-0"),
            ("LENH", 14, "bits 4-0: length bits 20-16"),
            ("RATE", 16, "samples per output sample, 4.12 (AUDIO_R48: 48 kHz)"),
            ("VOL", 18, "7-0 left, 15-8 right (0-255)"),
            ("CTL", 20, "0 ONE: stop at the end of the buffer"),
            ("POS", 22, "(read) bits 15-0 of the sample being played in the buffer"))
    bits = (("AUDIO_ONE", 1, "CTL: stop at the end of the buffer"),
            ("AUDIO_R48", 0o10000, "RATE: the sample's own rate is 48 kHz"))
    rtl = ("rtl/periph/updp11_audio.v",)
    descr = "sound by samples"

    def default_name(self, idx):
        return "audio" if idx == 0 else f"audio{idx}"

    def ports(self):
        n = self.name
        return [f"output wire [15:0] {n}_l", f"output wire [15:0] {n}_r", f"output wire {n}_t"]

    def instance(self, k):
        n = self.name
        sq = (f".sq_wave({self.square}_wave), .sq_vol({self.square}_vol)" if self.square
              else ".sq_wave(1'b0), .sq_vol(4'd0)")
        return f"""    // 48 kHz: CLK_HZ / 48000 cycles per output sample
    updp11_audio #(.DIV((CLK_HZ + 24000) / 48000), .VBASE(21'h{self.vbase:06X})) {n} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .adr_i(s_adr[4:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .irq({self.irqs[0][0]}), .irq_ack({self.irqs[0][1]}),
        .a_req(ga_req), .a_addr(ga_addr), .a_len(ga_len), .a_busy(ga_busy), .a_rdata(ga_rdata),
        .a_rvalid(ga_rvalid),
        {sq},
        .out_l({n}_l), .out_r({n}_r), .out_t({n}_t)
    );
"""


class PS2(NewDevice):
    kind = "ps2"
    regs = (("CSR", 0, "7 DONE (reading BUF clears it), 6 IE"),
            ("BUF", 2, "7-0 keyboard byte; 15 ERROR, 14 OVERRUN, 13 FRAMING"))
    bits = (("PS2_DONE", 0o200, "there is a byte in BUF"), ("PS2_IE", 0o100, "interrupt"),
            ("PS2_ERROR", 0o100000, "OVERRUN or FRAMING"),
            ("PS2_OVERRUN", 0o40000, "the previous byte was lost"),
            ("PS2_FRAMING", 0o20000, "bad frame (start, parity or stop)"))
    rtl = ("rtl/periph/updp11_ps2.v",)
    descr = "PS/2 keyboard"

    def default_name(self, idx):
        return "kbd" if idx == 0 else f"kbd{idx}"

    def ports(self):
        n = self.name
        return [f"input  wire {n}_clk", f"input  wire {n}_dat"]

    def instance(self, k):
        n = self.name
        return (f"    updp11_ps2 #(.CLK_HZ(CLK_HZ)) {n} (\n" + self.wb(k) +
                f"        .ps2_clk({n}_clk), .ps2_dat({n}_dat)\n    );\n")


class Sound(Device):
    """One square-wave voice with volume; no interrupts."""
    kind = "sound"
    regs = (("FRQ", 0, "note: f = step / (16 x (FRQ + 1)); step about 25 MHz (clock / PRE)"),
            ("VOL", 2, "volume: 0 (silence) to 15"))
    rtl = ("rtl/periph/updp11_sound.v",)
    descr = "sound"

    def default_name(self, idx):
        return "sound" if idx == 0 else f"sound{idx}"

    def params(self):
        return {"level": False}

    def level(self):
        """The wave and the volume as ports too (a digital audio output)."""
        v = self.d.get("level", False)
        if not isinstance(v, bool):
            raise SocError(f"{self.name}: level = true or false")
        return v

    def ports(self):
        p = [f"output wire {self.name}_out"]
        if self.level():
            p += [f"output wire {self.name}_wave", f"output wire [3:0] {self.name}_vol"]
        return p

    def instance(self, k):
        n = self.name
        lv = f",\n        .wave({n}_wave), .vol({n}_vol)" if self.level() else ""
        return f"""    // Steps of about 25 MHz whatever the clock: FRQ means the same on every board
    updp11_sound #(.PRE((CLK_HZ + 12500000) / 25000000)) {n} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .snd({n}_out){lv}
    );
"""


class PSCal(Device):
    """The PSRAM's start-up calibration, read only (updp11_psram's cal_info): two
    words per die. Not declared: the generator adds it with sram_type = "psram"."""
    kind = "pscal"
    regs = (("D0A", 0, "die 0: 15 good, 14 phase, 13-7 delay, 6-2 latency, 1 RWDS seen, 0 DQ seen"),
            ("D0B", 2, "die 0: 15-14 step reached (3 good), 12-8 most words read, 7-0 longest run"),
            ("D1A", 4, "die 1: as D0A (0 with one die)"),
            ("D1B", 6, "die 1: as D0B"))
    bits = (("PS_GOOD", 0o100000, "A: the calibration worked"),
            ("PS_RWDS", 2, "A: RWDS was seen high (the PSRAM answers)"),
            ("PS_DQ", 1, "A: DQ brought some 1"),
            ("PS_DONE", 0o140000, "B, bits 15-14: 3 = every step worked"))
    descr = "PSRAM calibration (read only)"

    def default_name(self, idx):
        return "ps"

    def instance(self, k):
        n = self.name
        cal = "psram_cal" if self.dies > 1 else "{32'd0, psram_cal}"
        return f"""    // PSRAM calibration, read only: updp11_psram's cal_info, two words per die (static
    // once the PSRAM is ready: no synchroniser)
    wire [63:0] {n}_all = {cal};
    reg  [15:0] {n}_dat;
    reg         {n}_ack;
    always @(posedge clk) begin
        {n}_ack <= !rst & s_cyc & s_stb[{k}];
        {n}_dat <= {n}_all[{{s_adr[2:1], 4'd0}} +: 16];
    end
    assign s_rdat[{k}*16 +: 16] = {n}_dat, s_ack[{k}] = {n}_ack, s_err[{k}] = 1'b0,
           s_stall[{k}] = 1'b0;
"""


def sound_pre(hz):
    """The sound's prescaler (updp11_sound PRE): steps of about 25 MHz."""
    return (hz + 12500000) // 25000000


TYPES = {c.kind: c for c in (KW11L, SWR, GPIO, Timer, SPI, I2C, VGA, PS2, Sound, GPU, Audio)}

# Mapping registers (updp11_map), at the KT11 addresses
MAP_PAR = 0o172340              # KISAR0-7
MAP_SR0 = 0o177572              # SR0
MAP_X   = 0o172360              # MAPX0-7 (over 22 bits, not DEC): where KDSAR0-7 would be


def high(paw):
    """The physical address bits above the 16-bit space (all ones: the I/O page)."""
    return ((1 << paw) - 1) & ~0o177777


def phys(a, paw):
    """16-bit address with mapping off -> physical: page 7 is the I/O page."""
    return a | high(paw) if paw > 16 and a >= 0o160000 else a


def physmask(mask, paw):
    """Mask of an I/O page window, with the extra physical bits."""
    return mask | high(paw)


# ---------------------------------------------------------------------------
# Description
# ---------------------------------------------------------------------------
class Soc:
    def __init__(self, path):
        self.path = os.path.abspath(path)
        with open(path, "rb") as f:
            t = tomllib.load(f)
        self.t = t
        s = self.sec("soc", {"module", "description", "clock_hz", "io_block", "free_vector"})
        self.module = s.get("module", os.path.splitext(os.path.basename(path))[0])
        self.description = s.get("description", "SoC uPDP-11")
        self.clk_hz = s.get("clock_hz", 33333333)
        self.io_block = s.get("io_block", 0o176000)
        self.vec_free = s.get("free_vector", 0o300)

        c = self.sec("cpu", {"eis", "reset_pc"})
        self.eis = c.get("eis", True)
        self.reset_pc = c.get("reset_pc", 0o174000)

        m = self.sec("memory", {"sram", "sram_type", "ram_kb", "cache_kb", "sram_top", "sqi_half",
                                "mapping", "phys_bits"})
        self.sram = m.get("sram", False)
        # The external RAM: "sqi" (a 23AA02M serial SRAM, updp11_sqi), "psram" (a
        # HyperBus PSRAM, updp11_psram; its pins through updp11_psram_phy, in the board)
        # or "sdram" (a 32-bit SDR SDRAM, updp11_sdram, on the system's clock), or "ddr3"
        # (a DDR3 through rtl/ddr3: the SoC has ddr3_updp11, the same four clients as
        # updp11_sdram, and gives its user's side to the board, which has ddr3_gw2a with
        # the memory's clocks and pins)
        self.sram_type = m.get("sram_type", "sqi")
        if self.sram_type not in ("sqi", "psram", "sdram", "ddr3"):
            raise SocError('[memory]: sram_type = "sqi", "psram", "sdram" or "ddr3"')
        self.ext = {"sqi": "serial SRAM", "psram": "PSRAM", "sdram": "SDRAM",
                    "ddr3": "DDR3"}[self.sram_type]
        self.ram_kb = m.get("ram_kb", 8)
        self.cache_kb = m.get("cache_kb", 8)
        # Mapping registers (updp11_map): 18-bit physical addresses (256 KB), 22
        # (4 MB, as on the 22-bit PDP-11s) or 23 (8 MB, with MAPX: the two dies of
        # the GW1NR-9's PSRAM)
        self.mapping = m.get("mapping", False)
        pb = m.get("phys_bits", 18)
        if pb not in (18, 22, 23) or (pb != 18 and not self.mapping):
            raise SocError("[memory]: phys_bits = 18, 22 or 23, and only with mapping")
        self.paw = pb if self.mapping else 16
        self.mapx = self.paw == 23
        self.dies = 2 if self.paw == 23 else 1      # PSRAM dies (4 MB each)
        # The I/O page: the last 8 KB of the physical space
        self.io_base = ((1 << self.paw) - 1) & ~0o17777
        # End of RAM with SRAM, in physical addresses: with mapping, the whole SRAM
        # except the I/O page (248 KB with 18 bits; 4088 KB with 22) or, with
        # sram_top, less: from there to the I/O page the CPU finds nothing (a bus
        # error), as the top 2 MB of the Tang Nano 20K's SDRAM, the GPU's
        # Without SRAM, with mapping: the block RAM is the whole RAM, at physical 0 (64
        # KB or more: the BASIC's 56 KB and the rest through the mapping registers, as
        # on the Tang Primer 20K before its DDR3)
        if not self.sram and self.mapping:
            self.sram_top = m.get("sram_top", self.ram_kb * 1024)
            if self.sram_top != self.ram_kb * 1024:
                raise SocError("without SRAM, sram_top is the block RAM's size")
        else:
            self.sram_top = m.get("sram_top", self.io_base if self.mapping else 0o160000)
        self.sqi_half = m.get("sqi_half", 1)
        log2(self.ram_kb)
        if self.sram_top > self.io_base:
            raise SocError("sram_top goes past the I/O page")
        if self.mapping and (self.sram_top & 0o17777 or self.sram_top < 0o160000):
            raise SocError("with mapping, sram_top is a multiple of 8 KB, 56 KB at least")
        if self.paw >= 22 and self.sram_type == "sqi":
            raise SocError(f"{self.paw}-bit mapping needs a larger RAM than the 23AA02M "
                           "(sram_type = \"psram\", \"sdram\" or \"ddr3\")")

        r = self.sec("rom", {"base", "kb", "file"})
        self.rom_base = r.get("base", 0o174000)
        self.rom_kb = r.get("kb", 1)
        self.rom_file = r.get("file", "monitor")
        log2(self.rom_kb)
        if self.rom_base & (self.rom_kb * 1024 - 1):
            raise SocError("the ROM is not aligned to its size")

        # The flash on CS1 of the SPI: where the ROM finds the firmware and where the
        # firmware keeps its files (slots of 64 KB), in bytes
        f = self.sec("flash", {"size_mb", "firmware", "slots", "nslots"})
        self.flash = bool(f)
        if f:
            self.fl_size = f.get("size_mb", 16) << 20
            self.fl_fw = f.get("firmware", 0x200000)
            self.fl_slots = f.get("slots", 0x300000)
            self.fl_nslots = f.get("nslots", (self.fl_size - self.fl_slots) >> 16)
            for k, v in (("firmware", self.fl_fw), ("slots", self.fl_slots)):
                if v & 0xFFFF or not 0 <= v < self.fl_size:
                    raise SocError(f"[flash]: {k} is a multiple of 64 KB inside the flash")
            if self.fl_nslots < 1 or self.fl_slots + (self.fl_nslots << 16) > self.fl_size:
                raise SocError("[flash]: the slots go past the end of the flash")
            if self.fl_slots <= self.fl_fw < self.fl_slots + (self.fl_nslots << 16):
                raise SocError("[flash]: the firmware is among the slots")

        k = self.sec("console", {"baud", "debugger", "fast"})
        self.baud = k.get("baud", 115200)
        # The faster speeds of the line (460800 and 921600, the DL11's XCSR bits 4-3,
        # for SERVE); without them (a full FPGA) the UART keeps one speed
        self.fast = k.get("fast", True)
        self.dbg = k.get("debugger", True)

        self.out_paths = self.sec("output", {"verilog", "c", "asm11", "gnu", "doc", "emu"})

        # Devices: the console first (its interrupts too)
        self.con = DL11({}, 0)
        self.devs = []
        count = {}
        for d in t.get("device", []):
            tp = d.get("type")
            if tp not in TYPES:
                raise SocError(f"unknown device type: {tp!r} "
                               f"(available: {', '.join(TYPES)})")
            idx = count.get(tp, 0)
            count[tp] = idx + 1
            self.devs.append(TYPES[tp](d, idx))
        if self.sram_type == "psram":       # the calibration result, for the software
            ps = PSCal({}, 0)
            ps.dies = self.dies
            self.devs.append(ps)
        names = [self.con.name] + [d.name for d in self.devs]
        dup = {n for n in names if names.count(n) > 1}
        if dup:
            raise SocError(f"duplicate names: {', '.join(sorted(dup))}")
        if sum(isinstance(d, KW11L) for d in self.devs) > 1:
            raise SocError("there can only be one KW11-L")
        if sum(isinstance(d, SWR) for d in self.devs) > 1:
            raise SocError("there can only be one switch register")
        gp = [d for d in self.devs if isinstance(d, GPU)]
        self.gpu = gp[0] if gp else None
        if gp:
            vg = [d for d in self.devs if isinstance(d, VGA) and d.pixel_hz]
            if len(gp) > 1:
                raise SocError("there can only be one GPU")
            if not self.sram or self.sram_type not in ("sdram", "ddr3"):
                raise SocError("gpu: needs the SDRAM or the DDR3 (sram = true, sram_type = "
                               "\"sdram\" or \"ddr3\")")
            if not vg:
                raise SocError("gpu: needs a vga with pixel_hz (its text and its pixel clock)")
            if self.sram_top + (2 << 20) > (8 << 20) or self.paw != 23:
                raise SocError("gpu: its 2 MB of VRAM go from sram_top (6 MB at most, 23 bits)")
            self.gpu.vga = vg[0].name
            self.gpu.vbase = self.sram_top >> 2
            vg[0].layer = True
        au = [d for d in self.devs if isinstance(d, Audio)]
        self.audio = au[0] if au else None
        if au:
            if len(au) > 1:
                raise SocError("there can only be one audio")
            if not self.gpu:
                raise SocError("audio: needs the GPU (its samples are in the VRAM)")
            self.audio.vbase = self.gpu.vbase
            sq = [d for d in self.devs if isinstance(d, Sound) and d.level()]
            self.audio.square = sq[0].name if sq else None
        self.assign()
        self.emulator()

    # What the board connects to the devices (only for the emulator)
    ATTACH = {"spi": ("sd", "flash", "none"), "gpio": ("led", "button", "none")}

    def emulator(self):
        e = dict(self.t.get("emulator", {}))
        self.emu_rom = e.pop("rom", None)
        self.emu_fw = e.pop("firmware", None)
        for k, v in (("rom", self.emu_rom), ("firmware", self.emu_fw)):
            if v is not None and (not isinstance(v, str) or " " in v):
                raise SocError(f"[emulator]: {k} is a path without spaces")
        self.emu_attach = {}
        devs = {d.name: d for d in self.devs}
        for name, v in e.items():
            d = devs.get(name)
            if d is None:
                raise SocError(f"[emulator]: {name!r} is neither rom, firmware nor a device")
            ok = self.ATTACH.get(d.kind)
            if ok is None:
                raise SocError(f"[emulator]: nothing can be connected to {name} ({d.kind})")
            n = d.ncs() if d.kind == "spi" else d.width()
            if not isinstance(v, list) or len(v) != n or any(x not in ok for x in v):
                raise SocError(f"[emulator]: {name} = a list of {n} of {', '.join(ok)}")
            self.emu_attach[name] = v

    def sec(self, name, keys):
        s = self.t.get(name, {})
        extra = set(s) - keys
        if extra:
            raise SocError(f"[{name}]: unknown keys: {', '.join(sorted(extra))}")
        return s

    # Addresses, vectors and priorities
    def assign(self):
        nxt = self.io_block
        vec = self.vec_free
        used_vec = set()
        for d in [self.con] + self.devs:
            if d.base is None:
                nxt = (nxt + d.window - 1) & ~(d.window - 1)
                d.base, nxt = nxt, nxt + d.window
            if d.base & (d.window - 1):
                raise SocError(f"{d.name}: address {oh(d.base)} is not aligned to "
                               f"{d.window} bytes")
        self.con.irqs = [("con_rx_irq", "irq_acks[0]", 0o60, 4, "VEC_RX"),
                         ("con_tx_irq", "irq_acks[1]", 0o64, 4, "VEC_TX")]
        used_vec |= {0o60, 0o64}
        n = 2
        for d in self.devs:
            if isinstance(d, KW11L):
                v = d.vec if d.vec is not None else 0o100
                d.irqs = [(f"{d.name}_irq", f"irq_acks[{n}]", v,
                           d.prio if d.prio is not None else 6, "VEC_CLOCK")]
            elif isinstance(d, NewDevice):
                if d.vec is not None:
                    v = d.vec
                else:
                    while vec in used_vec:
                        vec += 4
                    v = vec
                d.irqs = [(f"{d.name}_irq", f"irq_acks[{n}]", v,
                           d.prio if d.prio is not None else d.vectors[0][2], f"VEC_{d.up}")]
            else:
                continue
            v = d.irqs[0][2]
            if v in used_vec or v & 3 or not 0 < v < 0o1000:
                raise SocError(f"{d.name}: vector {oh(v)} duplicate or invalid")
            if not 1 <= d.irqs[0][3] <= 7:
                raise SocError(f"{d.name}: priority {d.irqs[0][3]} (1 to 7)")
            used_vec.add(v)
            n += 1
        self.nirq = n

        # Windows: no overlap with each other nor with the ROM, the PSW or the RAM
        wins = [(self.rom_base, self.rom_kb * 1024, "ROM"), (0o177776, 2, "PSW")]
        if self.mapping:
            wins += [(MAP_PAR, 16, "KISAR"), (MAP_SR0, 2, "SR0")]
        if self.mapx:
            wins.append((MAP_X, 16, "MAPX"))
        # In the 16-bit space (with mapping off)
        ram_end = min(self.sram_top, 0o160000) if self.sram or self.mapping else self.ram_kb * 1024
        wins.append((0, ram_end, "RAM"))
        if self.sram and self.ram_kb * 1024 > min(self.sram_top, 0o160000):
            raise SocError("the block RAM does not fit below sram_top")
        for d in [self.con] + self.devs:
            wins.append((d.base, d.window, d.name))
            for suf, b, w, _ in d.extra():
                if b & (w - 1):
                    raise SocError(f"{d.name}: {oh(b)} is not aligned to {w} bytes")
                wins.append((b, w, d.name + suf.lower()))
        wins.sort()
        for (a0, l0, n0), (a1, l1, n1) in zip(wins, wins[1:]):
            if a1 < a0 + l0:
                raise SocError(f"{n0} ({oh(a0)}) and {n1} ({oh(a1)}) overlap")
        if self.reset_pc < self.rom_base or self.reset_pc >= self.rom_base + self.rom_kb * 1024:
            raise SocError("reset_pc outside the ROM")

    def out(self, key, default):
        p = self.out_paths.get(key)
        if p is None:
            return os.path.join(os.path.dirname(self.path), default)
        return os.path.join(ROOT, p)

    def outputs(self):
        return {"verilog": self.out("verilog", self.module + ".v"),
                "c": self.out("c", "updp11_soc.h"),
                "asm11": self.out("asm11", "updp11_soc.mac"),
                "gnu": self.out("gnu", "updp11_soc.inc"),
                "doc": self.out("doc", self.module + ".md"),
                "emu": self.out("emu", self.module + ".emu")}

    def rtl_files(self):
        f = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
             "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v",
             "rtl/core/updp11_core.v", "rtl/core/updp11_wb_arb2.v",
             "rtl/core/updp11_core_unified.v", "rtl/soc/updp11_wb_dec.v",
             "rtl/soc/updp11_wb_ram.v", "rtl/soc/updp11_intc.v"]
        f += list(DL11.rtl)
        for d in self.devs:
            f += [x for x in d.rtl if x not in f]
        f += ["rtl/soc/updp11_dbg.v", "rtl/soc/updp11_cache.v",
              {"sqi": "rtl/periph/updp11_sqi.v", "psram": "rtl/periph/updp11_psram.v",
               "sdram": "rtl/periph/updp11_sdram.v",
               "ddr3": "rtl/ddr3/ddr3_updp11.v"}[self.sram_type]]
        if self.mapping:
            f.append("rtl/soc/updp11_map.v")
        f.append(os.path.relpath(self.outputs()["verilog"], ROOT).replace("\\", "/"))
        return f

    def src(self):
        return os.path.relpath(self.path, ROOT).replace("\\", "/")

    # Map (for the comments and the documentation)
    def map_rows(self):
        rows = []
        rk = self.ram_kb * 1024
        rows.append((0, rk - 1, f"RAM, {self.ram_kb} KB of block RAM (HAS_SRAM = 0)"))
        top16 = min(self.sram_top, 0o160000)
        if self.mapping:
            rows.append((0, top16 - 1,
                         f"RAM in the {self.ext}, with cache (HAS_SRAM = 1): {self.sram_top // 1024} KB "
                         f"physical, 56 KB at a time through the mapping registers"))
        else:
            rows.append((0, top16 - 1,
                         f"RAM, {top16 // 1024} KB in the {self.ext}, with cache (HAS_SRAM = 1)"))
        rows.append((self.rom_base, self.rom_base + self.rom_kb * 1024 - 1,
                     f"ROM ({self.rom_file}), {self.rom_kb} KB"))
        if self.mapping:
            rows.append((MAP_PAR, MAP_PAR + 15, "mapping registers KISAR0-7"))
            rows.append((MAP_SR0, MAP_SR0 + 1, "SR0: enable mapping"))
        if self.mapx:
            rows.append((MAP_X, MAP_X + 15, "MAPX0-7: physical bits 22 and up of each page"))
        for d in [self.con] + self.devs:
            v = ", ".join(f"vector {o6(i[2])[3:]} ({i[2]:02X})" for i in d.irqs)
            pr = sorted({i[3] for i in d.irqs})
            extra = (f"  {v}, BR{pr[0]}" if d.irqs else "")
            rows.append((d.base, d.base + d.window - 1, f"{d.descr} '{d.name}'{extra}"))
            for suf, b, w, what in d.extra():
                rows.append((b, b + w - 1, f"{d.descr} '{d.name}': {what}"))
        rows.append((0o177776, 0o177777, "PSW (inside the core)"))
        return rows


# ---------------------------------------------------------------------------
# Verilog
# ---------------------------------------------------------------------------
def _decl(items):
    """Parameters or ports: (code, comment); None = blank line;
    (comment, None) = comment line. Commas on all but the last."""
    real = [i for i, x in enumerate(items) if x and x[1] is not None]
    out = []
    for i, x in enumerate(items):
        if x is None:
            out.append("\n")
        elif x[1] is None:
            out.append(f"    {x[0]}\n")
        else:
            code = x[0] + ("" if i == real[-1] else ",")
            out.append(f"    {code}" + (f"{' ' * max(1, 38 - len(code))}// {x[1]}" if x[1] else "")
                       + "\n")
    return "".join(out)


SQI_CTRL = """        updp11_sqi #(.HALF(SQI_HALF), .INIT_CYC(SQI_INIT), .WORDS(8)) sqi (
            .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid),
            .cs_n(sram_cs_n), .sck(sram_sck), .sio_o(sram_sio_o), .sio_oe(sram_sio_oe),
            .sio_i(sram_sio_i)
        );"""
SQI_IDLE = """        assign sram_cs_n = 1'b1, sram_sck = 1'b0, sram_sio_o = 4'b1111, sram_sio_oe = 4'b0000;"""
PSRAM_CTRL = """        updp11_psram #(.AW(@QAW@), .DIES(@DIES@), .INIT_CYC(PSRAM_INIT), .WORDS(8)) psram (
            .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid), .cal_info(psram_cal),
            .clkp(psram_clk), .reset_n(psram_reset_n), .ck_en(psram_ck_en), .cs_n(psram_cs_n),
            .dq_a(psram_dq_a), .dq_b(psram_dq_b), .dq_oe(psram_dq_oe), .rwds_oe(psram_rwds_oe),
            .q_r(psram_q_r), .q_f(psram_q_f), .rwds_r(psram_rwds_r), .rwds_f(psram_rwds_f),
            .dly_set(psram_dly_set), .dly_up(psram_dly_up), .dly_tick(psram_dly_tick)
        );"""
SDRAM_CTRL = """        updp11_sdram #(.AW(@QAW@), .INIT_CYC(SDRAM_INIT), .REF_CYC(SDRAM_REF), .WORDS(8)) sdram (
            .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid),
@VPORT@
            .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n), .sd_ras_n(sdram_ras_n),
            .sd_cas_n(sdram_cas_n), .sd_we_n(sdram_we_n), .sd_dqm(sdram_dqm),
            .sd_addr(sdram_addr), .sd_ba(sdram_ba), .sd_dq_o(sdram_dq_o), .sd_dq_oe(sdram_dq_oe),
            .sd_dq_i(sdram_dq_i)
        );"""
DDR3_CTRL = """        ddr3_updp11 #(.AW(@QAW@), .RAW(21), .ADDR_W(28)) ddr3 (
            .clk(clk), .rst(rst), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid),
@VPORT@
            .m_cmd_valid(ddr_cmd_valid), .m_cmd_ready(ddr_cmd_ready), .m_cmd_we(ddr_cmd_we),
            .m_cmd_addr(ddr_cmd_addr), .m_cmd_len(ddr_cmd_len), .m_wr_valid(ddr_wr_valid),
            .m_wr_ready(ddr_wr_ready), .m_wr_data(ddr_wr_data), .m_wr_mask(ddr_wr_mask),
            .m_rd_valid(ddr_rd_valid), .m_rd_data(ddr_rd_data)
        );
        assign q_ready = ddr_ready;"""
DDR3_IDLE = """        assign ddr_cmd_valid = 1'b0, ddr_cmd_we = 1'b0, ddr_cmd_addr = 28'd0, ddr_cmd_len = 8'd0,
               ddr_wr_valid = 1'b0, ddr_wr_data = 32'd0, ddr_wr_mask = 4'd0;"""
SDRAM_IDLE = """        assign sdram_cke = 1'b0, sdram_cs_n = 1'b1, sdram_ras_n = 1'b1, sdram_cas_n = 1'b1,
               sdram_we_n = 1'b1, sdram_dqm = 4'hF, sdram_addr = 11'd0, sdram_ba = 2'd0,
               sdram_dq_o = 32'd0, sdram_dq_oe = 1'b0;"""
PSRAM_IDLE = """        assign psram_reset_n = 1'b0, psram_ck_en = 0, psram_cs_n = ~0, psram_dq_a = 8'd0,
               psram_dq_b = 8'd0, psram_dq_oe = 0, psram_rwds_oe = 0, psram_dly_set = ~0,
               psram_dly_up = 1'b0, psram_dly_tick = 0, psram_cal = 0;"""


def gen_verilog(s):
    devs = s.devs
    # Decoder slaves: 0 RAM, 1 ROM, 2 console, then the devices
    slaves = [("RAM", None), ("ROM", None), ("CON", s.con)]
    first = {}                          # device -> index of its first window
    for d in devs:
        first[id(d)] = len(slaves)
        slaves.append((d.up, d))
        slaves += [(d.up + suf, (b, w)) for suf, b, w, _ in d.extra()]
    if s.mapping:                         # mapping registers: the last two (three with MAPX)
        slaves += [("KISAR", None), ("SR0", None)]
        if s.mapx:
            slaves.append(("MAPX", None))
    ns = len(slaves)
    has_lclk = any(isinstance(d, KW11L) for d in devs)
    has_swr = any(isinstance(d, SWR) for d in devs)
    L = []
    a = L.append

    # Header
    a(f"// {s.module}.v - {s.description}\n")
    a("//\n")
    a(f"// GENERATED by tools/socgen.py from {s.src()}: do not edit by hand.\n")
    a("// See docs/socgen.md and docs/soc.md. Map:\n")
    a("//\n")
    for lo, hi, txt in s.map_rows():
        rng = f"{lo:06o}-{hi:06o} ({lo:04X}-{hi:04X})" if hi > lo + 1 else \
              f"{lo:06o}        ({lo:04X})     "
        a(f"//   {rng}  {txt}\n")
    a("//\n")
    a("// CPU: updp11_core_unified (single bus).")
    if s.dbg:
        a(" Debugging (updp11_dbg): shares the console UART\n"
          "// (BREAK + signature) and is a second bus master, ahead of the CPU\n"
          "// in an updp11_wb_arb2 arbiter.\n")
    else:
        a(" No debugger.\n")
    if s.sram_type == "sqi":
        a("//\n"
          "// With HAS_SRAM the cache (updp11_cache) sits between the arbiter and the decoder:\n"
          "// it serves the RAM itself and passes the rest (ROM, I/O) to the decoder. The SRAM\n"
          "// pins are always in the interface; with HAS_SRAM = 0 they stay inactive.\n\n")
    elif s.sram_type == "sdram":
        a("//\n"
          "// With HAS_SRAM the cache (updp11_cache) sits between the arbiter and the decoder:\n"
          "// it serves the RAM itself and passes the rest (ROM, I/O) to the decoder. The SDRAM\n"
          "// controller (updp11_sdram) runs on clk; the board gives the SDRAM clk inverted as\n"
          "// its clock and the DQ buffers. With HAS_SRAM = 0 the pins stay inactive.\n\n")
    elif s.sram_type == "ddr3":
        a("//\n"
          "// With HAS_SRAM the cache (updp11_cache) sits between the arbiter and the decoder:\n"
          "// it serves the RAM itself and passes the rest (ROM, I/O) to the decoder. Its line\n"
          "// requests and the GPU's and the sound's runs go to ddr3_updp11 (rtl/ddr3), whose\n"
          "// user's side (ddr_*, on clk) the board gives to ddr3_gw2a, with the DDR3's clocks\n"
          "// and pins. With HAS_SRAM = 0 the ddr_* outputs stay inactive.\n\n")
    else:
        a("//\n"
          "// With HAS_SRAM the cache (updp11_cache) sits between the arbiter and the decoder:\n"
          "// it serves the RAM itself and passes the rest (ROM, I/O) to the decoder. The PSRAM\n"
          "// controller (updp11_psram) runs its bus on psram_clk (63 MHz) and gives its pins\n"
          "// through updp11_psram_phy, which the board instantiates (the I/O primitives of the\n"
          "// FPGA, with psram_clk 90 degrees later for CK); with HAS_SRAM = 0 they stay inactive.\n\n")

    # Parameters and ports
    a(f"module {s.module} #(\n")
    params = [(f"parameter CLK_HZ   = {s.clk_hz}", ""),
              (f"parameter BAUD     = {s.baud}", "")]
    if has_lclk:
        lc = next(d for d in devs if isinstance(d, KW11L))
        params.append((f"parameter LINE_HZ  = {lc.d.get('hz', 50)}", ""))
    params += [(f'parameter ROM_LO   = "{s.rom_file}_lo.hex"', ""),
               (f'parameter ROM_HI   = "{s.rom_file}_hi.hex"', ""),
               (f"parameter HAS_SRAM = {int(s.sram)}", f"1: RAM in the {s.ext}, with cache"),
               (f"parameter CACHE_KB = {s.cache_kb}", "cache size: 1, 2, 4, 8, 16 or 32 KB")]
    if s.sram_type == "sqi":
        params += [(f"parameter SQI_HALF = {s.sqi_half}", "SCK = clk / (2 SQI_HALF)"),
                   ("parameter SQI_INIT = CLK_HZ / 5000", "initial SRAM wait (200 us)")]
    elif s.sram_type == "psram":
        params += [("parameter PSRAM_INIT = 10000", "initial PSRAM wait, psram_clk cycles (159 us at 63 MHz)")]
    elif s.sram_type == "sdram":
        params += [("parameter SDRAM_INIT = CLK_HZ / 4900 + 1", "initial SDRAM wait, cycles (204 us)"),
                   ("parameter SDRAM_REF = CLK_HZ / 66000", "cycles between refreshes (15.2 us)")]
    a(_decl(params))
    a(") (\n")
    ports = [("input  wire       clk", ""), ("input  wire       rst", ""),
             ("input  wire       uart_rxd", ""), ("output wire       uart_txd", ""),
             ("output wire       halted", ""), ("output wire       waiting", ""),
             ("output wire       bus_init", ""),
             ("output wire       dbg_active", "the UART is in debug mode"),
             None]
    if s.sram_type == "sqi":
        ports += [("// 23AA02M serial SRAM (SQI)", None),
                  ("output wire       sram_cs_n", ""), ("output wire       sram_sck", ""),
                  ("output wire [3:0] sram_sio_o", ""), ("output wire [3:0] sram_sio_oe", ""),
                  ("input  wire [3:0] sram_sio_i", "")]
    elif s.sram_type == "sdram":
        ports += [("// SDR SDRAM, 32 bits (its clock: clk inverted, from the board)", None),
                  ("output wire        sdram_cke", ""), ("output wire        sdram_cs_n", ""),
                  ("output wire        sdram_ras_n", ""), ("output wire        sdram_cas_n", ""),
                  ("output wire        sdram_we_n", ""), ("output wire [3:0]  sdram_dqm", ""),
                  ("output wire [10:0] sdram_addr", ""), ("output wire [1:0]  sdram_ba", ""),
                  ("output wire [31:0] sdram_dq_o", ""), ("output wire        sdram_dq_oe", ""),
                  ("input  wire [31:0] sdram_dq_i", "")]
    elif s.sram_type == "ddr3":
        ports += [("// DDR3: ddr3_gw2a's user's side (UW 32, LEN_W 8), on clk (rtl/ddr3/README.md)", None),
                  ("input  wire        ddr_ready", "calibrated"),
                  ("output wire        ddr_cmd_valid", ""), ("input  wire        ddr_cmd_ready", ""),
                  ("output wire        ddr_cmd_we", ""), ("output wire [27:0] ddr_cmd_addr", ""),
                  ("output wire [7:0]  ddr_cmd_len", ""), ("output wire        ddr_wr_valid", ""),
                  ("input  wire        ddr_wr_ready", ""), ("output wire [31:0] ddr_wr_data", ""),
                  ("output wire [3:0]  ddr_wr_mask", ""), ("input  wire        ddr_rd_valid", ""),
                  ("input  wire [31:0] ddr_rd_data", "")]
    else:
        nd = s.dies

        def w(n):                       # a width per die
            return f"[{n * nd - 1}:0]".ljust(7) if n * nd > 1 else " " * 7
        ports += [(f"// HyperBus PSRAM (to updp11_psram_phy, on psram_clk)"
                   + (f": {nd} dies, one bit (or byte) each" if nd > 1 else ""), None),
                  ("input  wire        psram_clk", "63 MHz"),
                  ("output wire        psram_reset_n", ""),
                  (f"output wire {w(1)}psram_ck_en", ""), (f"output wire {w(1)}psram_cs_n", ""),
                  ("output wire [7:0]  psram_dq_a", ""), ("output wire [7:0]  psram_dq_b", ""),
                  (f"output wire {w(1)}psram_dq_oe", ""), (f"output wire {w(1)}psram_rwds_oe", ""),
                  (f"input  wire {w(8)}psram_q_r", ""), (f"input  wire {w(8)}psram_q_f", ""),
                  (f"input  wire {w(1)}psram_rwds_r", ""), (f"input  wire {w(1)}psram_rwds_f", ""),
                  (f"output wire {w(1)}psram_dly_set", ""), ("output wire        psram_dly_up", ""),
                  (f"output wire {w(1)}psram_dly_tick", ""),
                  (f"output wire {w(32)}psram_cal",
                   "calibration: {B, A}" + (" per die" if nd > 1 else "") + " (updp11_psram)")]
    for d in devs:
        if d.ports():
            ports += [None, (f"// {d.descr} '{d.name}'", None)] + [(x, "") for x in d.ports()]
    a(_decl(ports))
    a(");\n\n")

    # Windows, in PAW-bit physical addresses
    P = s.paw
    full = (1 << P) - 1

    def lp(name, base, mask, com):
        a(f"    localparam [{P - 1}:0] {name}_BASE = {P}'o{base:0{(P + 2) // 3}o}, "
          f"{name}_MASK = {P}'o{mask:0{(P + 2) // 3}o};   // {com}\n")

    if s.mapping:
        a(f"    // {P}-bit physical addresses (mapping registers): the I/O page is\n"
          f"    // at {s.io_base:o}-{(1 << P) - 1:o}\n")
    lp("RAM", 0, full & ~(s.ram_kb * 1024 - 1), f"{s.ram_kb} KB (without SRAM)")
    a(f"    localparam [{P - 1}:0] RAM_TOP  = {P}'o{s.sram_top:0{(P + 2) // 3}o};"
      f"   // end of RAM with SRAM\n")
    lp("ROM", phys(s.rom_base, P), physmask(0xFFFF & ~(s.rom_kb * 1024 - 1), P), f"{s.rom_kb} KB")
    for nm, d in slaves[2:]:
        if d is None:
            continue
        if isinstance(d, tuple):            # extra window of a device
            b, w = d
            lp(nm, phys(b, P), physmask(0xFFFF & ~(w - 1), P), f"{w} bytes")
        else:
            lp(nm, phys(d.base, P), physmask(d.mask(), P), f"{d.window} bytes")
    if s.mapping:
        lp("KISAR", phys(MAP_PAR, P), physmask(0o177760, P), "mapping registers, 16 bytes")
        lp("SR0", phys(MAP_SR0, P), physmask(0o177776, P), "mapping enable, 2 bytes")
    if s.mapx:
        lp("MAPX", phys(MAP_X, P), physmask(0o177760, P), "physical bits 22 and up of each page, 16 bytes")
    a("\n    // System reset: external or RESET instruction (Unibus INIT)\n"
      "    wire init = rst | bus_init;\n\n")

    # CPU, arbiter and debugger
    a("""    // ------------------------------------------------------------------ CPU
    wire        cyc, stb, we, ack, err, stall;          // CPU
    wire        b_cyc, b_stb, b_we, b_ack, b_err, b_stall;  // to the cache or the decoder
    wire [@BAW@:1] b_adr;@BADR@
    wire [1:0]  b_sel;
    wire [15:0] b_wdat, b_rdat;
    wire        c_cyc, c_stb, c_we, c_ack, c_err, c_stall;  // to the decoder
    wire [@PAW1@:1] c_adr;               // physical
    wire [1:0]  c_sel;
    wire [15:0] c_wdat, c_rdat;
    // Debugging
    wire        d_halt, d_run, d_step, d_we;
    wire [1:0]  d_cause, d_bpen;
    wire [15:0] d_bp0, d_bp1, d_rdat, d_wdat;
    wire [3:0]  d_reg;
    wire [15:0] swr_sw, swr_disp;           // switches and display
    wire [15:1] adr;
    wire [1:0]  sel;
    wire [15:0] wdat, rdat;
    wire        irq_req, irq_ack;
    wire [2:0]  irq_pri;
    wire [8:2]  irq_vec;

""")
    a(f"    updp11_core_unified #(.RESET_PC(16'o{s.reset_pc:06o}), .HAS_EIS({int(s.eis)})) cpu (\n")
    a("""        .clk(clk), .rst(rst),
        .bus_cyc_o(cyc), .bus_stb_o(stb), .bus_we_o(we), .bus_adr_o(adr),
        .bus_sel_o(sel), .bus_dat_o(wdat), .bus_dat_i(rdat),
        .bus_ack_i(ack), .bus_err_i(err), .bus_stall_i(stall),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .halted(halted), .waiting(waiting), .bus_init_o(bus_init),
        .dbg_halt_i(d_halt), .dbg_run_i(d_run), .dbg_step_i(d_step), .dbg_cause_o(d_cause),
        .dbg_bp_en_i(d_bpen), .dbg_bp0_i(d_bp0), .dbg_bp1_i(d_bp1),
        .dbg_reg_i(d_reg), .dbg_rdat_o(d_rdat), .dbg_we_i(d_we), .dbg_wdat_i(d_wdat)
    );

""")
    if s.gpu:
        # The GPU's DMA, with physical addresses: bit 23 of the arbiters' address
        # says so (the mapping registers let it through); before the CPU on the bus
        a("""    // ------------------------- The GPU's DMA: a master with physical addresses
    wire        gd_cyc, gd_stb, gd_we, gd_ack, gd_err, gd_stall;
    wire [22:1] gd_adr;
    wire [1:0]  gd_sel;
    wire [15:0] gd_wdat, gd_rdat;

""")
        if s.dbg:
            a("""    // ------------------- Arbiter: debugging (m0) and the GPU's DMA (m1), 24 bits
    wire        dm_cyc, dm_stb, dm_we, dm_ack, dm_err, dm_stall;
    wire [15:1] dm_adr;
    wire [1:0]  dm_sel;
    wire [15:0] dm_wdat, dm_rdat;
    wire        xa_cyc, xa_stb, xa_we, xa_ack, xa_err, xa_stall;
    wire [23:1] xa_adr;
    wire [1:0]  xa_sel;
    wire [15:0] xa_wdat, xa_rdat;

    updp11_wb_arb2 #(.AW(24), .MAX_OUT(2)) arbd (
        .clk(clk), .rst(rst),
        .m0_cyc_i(dm_cyc), .m0_stb_i(dm_stb), .m0_we_i(dm_we), .m0_adr_i({8'd0, dm_adr}),
        .m0_sel_i(dm_sel), .m0_dat_i(dm_wdat), .m0_dat_o(dm_rdat),
        .m0_ack_o(dm_ack), .m0_err_o(dm_err), .m0_stall_o(dm_stall),
        .m1_cyc_i(gd_cyc), .m1_stb_i(gd_stb), .m1_we_i(gd_we), .m1_adr_i({1'b1, gd_adr}),
        .m1_sel_i(gd_sel), .m1_dat_i(gd_wdat), .m1_dat_o(gd_rdat),
        .m1_ack_o(gd_ack), .m1_err_o(gd_err), .m1_stall_o(gd_stall),
        .s_cyc_o(xa_cyc), .s_stb_o(xa_stb), .s_we_o(xa_we), .s_adr_o(xa_adr),
        .s_sel_o(xa_sel), .s_dat_o(xa_wdat), .s_dat_i(xa_rdat),
        .s_ack_i(xa_ack), .s_err_i(xa_err), .s_stall_i(xa_stall)
    );

""")
            m0 = "xa"
            title = "debugging and the DMA (m0), CPU (m1)"
        else:
            m0 = "gd"
            title = "the GPU's DMA (m0) and CPU (m1)"
        m0adr = "xa_adr" if s.dbg else "{1'b1, gd_adr}"
        a(f"""    // ------------------------------------- Arbiter: {title}
    updp11_wb_arb2 #(.AW(24), .MAX_OUT(2)) arb (
        .clk(clk), .rst(rst),
        .m0_cyc_i({m0}_cyc), .m0_stb_i({m0}_stb), .m0_we_i({m0}_we), .m0_adr_i({m0adr}),
        .m0_sel_i({m0}_sel), .m0_dat_i({m0}_wdat), .m0_dat_o({m0}_rdat),
        .m0_ack_o({m0}_ack), .m0_err_o({m0}_err), .m0_stall_o({m0}_stall),
        .m1_cyc_i(cyc), .m1_stb_i(stb), .m1_we_i(we), .m1_adr_i({{8'd0, adr}}),
        .m1_sel_i(sel), .m1_dat_i(wdat), .m1_dat_o(rdat),
        .m1_ack_o(ack), .m1_err_o(err), .m1_stall_o(stall),
        .s_cyc_o(b_cyc), .s_stb_o(b_stb), .s_we_o(b_we), .s_adr_o(b_adr),
        .s_sel_o(b_sel), .s_dat_o(b_wdat), .s_dat_i(b_rdat),
        .s_ack_i(b_ack), .s_err_i(b_err), .s_stall_i(b_stall)
    );

""")
        if not s.dbg:
            a("""    assign d_halt = 1'b0, d_run = 1'b0, d_step = 1'b0, d_we = 1'b0, d_bpen = 2'b00;
    assign d_bp0 = 16'd0, d_bp1 = 16'd0, d_wdat = 16'd0, d_reg = 4'd0;
    assign swr_sw = 16'd0;
    assign dbg_active = 1'b0;

""")
    elif s.dbg:
        a("""    // ------------------------------------- Arbiter: debugging (m0) and CPU (m1)
    wire        dm_cyc, dm_stb, dm_we, dm_ack, dm_err, dm_stall;
    wire [15:1] dm_adr;
    wire [1:0]  dm_sel;
    wire [15:0] dm_wdat, dm_rdat;

    updp11_wb_arb2 #(.AW(16), .MAX_OUT(2)) arb (
        .clk(clk), .rst(rst),
        .m0_cyc_i(dm_cyc), .m0_stb_i(dm_stb), .m0_we_i(dm_we), .m0_adr_i(dm_adr),
        .m0_sel_i(dm_sel), .m0_dat_i(dm_wdat), .m0_dat_o(dm_rdat),
        .m0_ack_o(dm_ack), .m0_err_o(dm_err), .m0_stall_o(dm_stall),
        .m1_cyc_i(cyc), .m1_stb_i(stb), .m1_we_i(we), .m1_adr_i(adr),
        .m1_sel_i(sel), .m1_dat_i(wdat), .m1_dat_o(rdat),
        .m1_ack_o(ack), .m1_err_o(err), .m1_stall_o(stall),
        .s_cyc_o(b_cyc), .s_stb_o(b_stb), .s_we_o(b_we), .s_adr_o(b_adr),
        .s_sel_o(b_sel), .s_dat_o(b_wdat), .s_dat_i(b_rdat),
        .s_ack_i(b_ack), .s_err_i(b_err), .s_stall_i(b_stall)
    );

""")
    else:
        a("""    // ----------------------------------------------------------- No debugger
    assign b_cyc = cyc, b_stb = stb, b_we = we, b_adr = adr, b_sel = sel, b_wdat = wdat;
    assign rdat = b_rdat, ack = b_ack, err = b_err, stall = b_stall;
    assign d_halt = 1'b0, d_run = 1'b0, d_step = 1'b0, d_we = 1'b0, d_bpen = 2'b00;
    assign d_bp0 = 16'd0, d_bp1 = 16'd0, d_wdat = 16'd0, d_reg = 4'd0;
    assign swr_sw = 16'd0;
    assign dbg_active = 1'b0;

""")

    # Physical address: from the mapping registers, or the same
    if s.mapping:
        a(f"    wire [{P - 1}:1] p_adr;                      // physical, from the mapping registers (updp11_map)\n"
          "    wire        p_io;                       // ... and whether it is in the I/O page\n\n")
    else:
        a("    wire [15:1] p_adr = b_adr;              // physical: without mapping, the same\n"
          "    wire        p_io = 1'b0;                // (only with mapping)\n\n")

    # The GPU's links: to the SDRAM controller's video port and to the vga's text layer
    if s.gpu:
        v = s.gpu.vga
        a(f"""    // The GPU ({s.gpu.name}): the SDRAM controller's video port, the text layer of {v}
    wire        gv_req, gv_busy, gv_rvalid;
    wire [20:0] gv_addr;
    wire [9:0]  gv_len;
    wire [31:0] gv_rdata;
    wire        gb_req, gb_we, gb_busy, gb_wnext, gb_rvalid;
    wire [20:0] gb_addr;
    wire [9:0]  gb_len;
    wire [31:0] gb_wdata, gb_rdata;
    wire [3:0]  gb_wmask;
    wire [9:0]  {v}_pix_x, {v}_pix_y;
    wire [3:0]  {v}_t_idx;
    wire        {v}_t_ink, {v}_t_vis;

""")
    if s.audio:
        a(f"""    // The sound by samples ({s.audio.name}): the SDRAM controller's sound port
    wire        ga_req, ga_busy, ga_rvalid;
    wire [20:0] ga_addr;
    wire [9:0]  ga_len;
    wire [31:0] ga_rdata;

""")
    vport = ("""            .v_req(gv_req), .v_addr(gv_addr), .v_len(gv_len), .v_busy(gv_busy),
            .v_rdata(gv_rdata), .v_rvalid(gv_rvalid),
            .b_req(gb_req), .b_we(gb_we), .b_addr(gb_addr), .b_len(gb_len), .b_busy(gb_busy),
            .b_wdata(gb_wdata), .b_wmask(gb_wmask), .b_wnext(gb_wnext), .b_rdata(gb_rdata),
            .b_rvalid(gb_rvalid),""" if s.gpu else
             """            .v_req(1'b0), .v_addr(21'd0), .v_len(10'd0), .v_busy(), .v_rdata(), .v_rvalid(),
            .b_req(1'b0), .b_we(1'b0), .b_addr(21'd0), .b_len(10'd0), .b_busy(), .b_wdata(32'd0),
            .b_wmask(4'd0), .b_wnext(), .b_rdata(), .b_rvalid(),""")
    vport += ("""
            .a_req(ga_req), .a_addr(ga_addr), .a_len(ga_len), .a_busy(ga_busy),
            .a_rdata(ga_rdata), .a_rvalid(ga_rvalid),""" if s.audio else """
            .a_req(1'b0), .a_addr(21'd0), .a_len(10'd0), .a_busy(), .a_rdata(), .a_rvalid(),""")
    idle_gpu = ("\n        assign gv_busy = 1'b0, gv_rdata = 32'd0, gv_rvalid = 1'b0,"
                "\n               gb_busy = 1'b0, gb_wnext = 1'b0, gb_rdata = 32'd0, gb_rvalid = 1'b0;"
                if s.gpu else "")
    if s.audio:
        idle_gpu += "\n        assign ga_busy = 1'b0, ga_rdata = 32'd0, ga_rvalid = 1'b0;"

    # Cache and SRAM
    a("""    // ------------------------------------------------- @EXT@ cache
    generate if (HAS_SRAM) begin : g_sram
        wire        q_ready, q_busy, q_start, q_we, q_wnext, q_rvalid;
        wire [@QAW1@:0] q_addr;
        wire [15:0] q_wdata, q_rdata;
        wire        cm_cyc, cm_stb, cm_we;
        wire [@PAW1@:1] cm_adr;
        wire [1:0]  cm_sel;
        wire [15:0] cm_dat;

        updp11_cache #(.PAW(@PAW@), .TOP(RAM_TOP), .KB(CACHE_KB)) cache (
            .clk(clk), .rst(rst),
            .s_cyc_i(b_cyc), .s_stb_i(b_stb), .s_we_i(b_we), .s_adr_i(p_adr), .s_io_i(p_io),
            .s_sel_i(b_sel),
            .s_dat_i(b_wdat), .s_dat_o(b_rdat), .s_ack_o(b_ack), .s_err_o(b_err),
            .s_stall_o(b_stall),
            .m_cyc_o(cm_cyc), .m_stb_o(cm_stb), .m_we_o(cm_we), .m_adr_o(cm_adr),
            .m_sel_o(cm_sel), .m_dat_o(cm_dat), .m_dat_i(c_rdat), .m_ack_i(c_ack),
            .m_err_i(c_err), .m_stall_i(c_stall),
            .q_ready(q_ready), .q_busy(q_busy), .q_start(q_start), .q_we(q_we),
            .q_addr(q_addr), .q_wdata(q_wdata), .q_wnext(q_wnext), .q_rdata(q_rdata),
            .q_rvalid(q_rvalid)
        );
        assign c_cyc = cm_cyc, c_stb = cm_stb, c_we = cm_we, c_adr = cm_adr,
               c_sel = cm_sel, c_wdat = cm_dat;

@CTRL@
    end else begin : g_nosram
        assign c_cyc = b_cyc, c_stb = b_stb, c_we = b_we, c_adr = p_adr,
               c_sel = b_sel, c_wdat = b_wdat;
        assign b_rdat = c_rdat, b_ack = c_ack, b_err = c_err, b_stall = c_stall;
@IDLE@
    end endgenerate

""".replace("@EXT@", {"sqi": "Serial SRAM", "psram": "PSRAM", "sdram": "SDRAM",
                     "ddr3": "DDR3"}[s.sram_type]).replace(
        "@CTRL@", {"sqi": SQI_CTRL, "psram": PSRAM_CTRL, "sdram": SDRAM_CTRL,
                   "ddr3": DDR3_CTRL}[s.sram_type]).replace(
        "@IDLE@", {"sqi": SQI_IDLE, "psram": PSRAM_IDLE, "sdram": SDRAM_IDLE,
                   "ddr3": DDR3_IDLE}[s.sram_type]
        + idle_gpu).replace("@VPORT@", vport))

    # Decoder
    names = [n for n, _ in slaves]
    a("    // ------------------------------------------------------------- Decoder\n")
    a("    // Slaves: " + ", ".join(f"{i} {n}" for i, n in enumerate(names)) + "\n")
    a(f"    localparam NS = {ns};\n")
    a("""    wire          s_cyc, s_we;
    wire [NS-1:0] s_stb, s_ack, s_err, s_stall;
    wire [@PAW1@:1]   s_adr;
    wire [1:0]    s_sel;
    wire [15:0]   s_wdat;
    wire [NS*16-1:0] s_rdat;

    updp11_wb_dec #(
        .N(NS), .PAW(@PAW@),
""")
    a("        .BASES({" + ", ".join(f"{n}_BASE" for n in reversed(names)) + "}),\n")
    a("        .MASKS({" + ", ".join(f"{n}_MASK" for n in reversed(names)) + "}),\n")
    # Variable latency: the GPU's registers (a CMD write waits while its FIFO is full)
    var = [i for i, (_, d) in enumerate(slaves) if isinstance(d, GPU)]
    bits = "".join("1" if i in var else "0" for i in reversed(range(ns)))
    if var:
        a(f"        .VAR_LAT({ns}'b{bits})" +
          "         // fixed latency but the GPU's: its CMD writes may wait\n")
    else:
        a(f"        .VAR_LAT({ns}'b{bits})" +
          "         // all fixed latency: ack on the next cycle, no stall\n")
    a("""    ) dec (
        .clk(clk), .rst(rst),
        .m_cyc_i(c_cyc), .m_stb_i(c_stb), .m_we_i(c_we), .m_adr_i(c_adr), .m_sel_i(c_sel),
        .m_dat_i(c_wdat), .m_dat_o(c_rdat), .m_ack_o(c_ack), .m_err_o(c_err), .m_stall_o(c_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err),
        .s_stall_i(s_stall)
    );

""")

    # Memories
    rw = s.ram_kb * 512
    raw = log2(rw)
    ow = s.rom_kb * 512
    oaw = log2(ow)
    a(f"""    // ------------------------------------------------------------- Memories
    // With HAS_SRAM the cache never passes RAM addresses on: slot 0 stays empty
    generate if (!HAS_SRAM) begin : g_ram
        updp11_wb_ram #(.WORDS({rw}), .AW({raw})) ram (
            .clk(clk), .rst(rst),
            .cyc_i(s_cyc), .stb_i(s_stb[0]), .we_i(s_we), .adr_i(s_adr[{raw}:1]), .sel_i(s_sel),
            .dat_i(s_wdat), .dat_o(s_rdat[0*16 +: 16]), .ack_o(s_ack[0]), .err_o(s_err[0]),
            .stall_o(s_stall[0])
        );
    end else begin : g_noram
        assign s_rdat[0*16 +: 16] = 16'd0;
        assign s_ack[0] = 1'b0, s_err[0] = 1'b0, s_stall[0] = 1'b0;
    end endgenerate

    updp11_wb_ram #(.WORDS({ow}), .AW({oaw}), .ROM(1), .INIT_LO(ROM_LO), .INIT_HI(ROM_HI)) rom (
        .clk(clk), .rst(rst),
        .cyc_i(s_cyc), .stb_i(s_stb[1]), .we_i(s_we), .adr_i(s_adr[{oaw}:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[1*16 +: 16]), .ack_o(s_ack[1]), .err_o(s_err[1]),
        .stall_o(s_stall[1])
    );

""")

    # Console
    a("    // ---------------------------------------------------------- Peripherals\n")
    reqs = [i[0] for d in [s.con] + devs for i in d.irqs]
    a(f"    wire {', '.join(reqs)};\n")
    a(f"    wire [{s.nirq - 1}:0] irq_acks;\n\n")
    a("""    // Console UART""" + (", shared with debugging" if s.dbg else "") + """
    localparam DIV = (CLK_HZ + BAUD / 2) / BAUD;
""" + ('''    localparam DIV1 = (CLK_HZ + 230400) / 460800;      // the faster speeds (SERVE)
    localparam DIV2 = (CLK_HZ + 460800) / 921600;
''' if s.fast else '''    localparam DIV1 = DIV, DIV2 = DIV;           // one speed only
''') + """    wire       u_rxv, u_ferr, u_txs, u_txb, c_rxv, c_ferr, c_txs, c_txb;
    wire [7:0] u_rxd, u_txd, c_rxd, c_txd;
    wire [1:0] con_spd;                 // the line's speed (the DL11's XCSR)

    updp11_uart #(.DIV(DIV), .DIV1(DIV1), .DIV2(DIV2)) uart (
        .clk(clk), .rst(rst), .spd(con_spd),
        .tx_start(u_txs), .tx_data(u_txd), .tx_busy(u_txb), .txd(uart_txd),
        .rxd(uart_rxd), .rx_valid(u_rxv), .rx_data(u_rxd), .rx_ferr(u_ferr)
    );

""")
    if s.dbg:
        a("""    updp11_dbg #(.DIV(DIV)) dbg (
        .clk(clk), .rst(rst), .active(dbg_active),
        .rxd(uart_rxd), .u_rx_valid(u_rxv), .u_rx_data(u_rxd), .u_rx_ferr(u_ferr),
        .u_tx_start(u_txs), .u_tx_data(u_txd), .u_tx_busy(u_txb),
        .c_rx_valid(c_rxv), .c_rx_data(c_rxd), .c_rx_ferr(c_ferr),
        .c_tx_start(c_txs), .c_tx_data(c_txd), .c_tx_busy(c_txb),
        .dbg_halt(d_halt), .dbg_run(d_run), .dbg_step(d_step),
        .cpu_halted(halted), .cpu_cause(d_cause),
        .dbg_bp_en(d_bpen), .dbg_bp0(d_bp0), .dbg_bp1(d_bp1),
        .dbg_reg(d_reg), .dbg_rdat(d_rdat), .dbg_we(d_we), .dbg_wdat(d_wdat),
        .m_cyc(dm_cyc), .m_stb(dm_stb), .m_we(dm_we), .m_adr(dm_adr), .m_sel(dm_sel),
        .m_dat_o(dm_wdat), .m_dat_i(dm_rdat), .m_ack(dm_ack), .m_err(dm_err), .m_stall(dm_stall),
        .swr_sw(swr_sw), .swr_disp(swr_disp)
    );

""")
    else:
        a("""    assign c_rxv = u_rxv, c_rxd = u_rxd, c_ferr = u_ferr;
    assign u_txs = c_txs, u_txd = c_txd, c_txb = u_txb;

""")
    a("""    updp11_dl11 con (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[2]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[2*16 +: 16]), .ack_o(s_ack[2]), .err_o(s_err[2]),
        .stall_o(s_stall[2]),
        .rx_irq(con_rx_irq), .rx_irq_ack(irq_acks[0]),
        .tx_irq(con_tx_irq), .tx_irq_ack(irq_acks[1]),
        .rx_valid(c_rxv), .rx_data(c_rxd), .rx_ferr(c_ferr),
        .tx_start(c_txs), .tx_data(c_txd), .tx_busy(c_txb), .spd(con_spd)
    );

""")
    if not has_swr and s.dbg:
        a("    assign swr_disp = 16'd0;            // no switch register\n\n")
    for d in devs:
        a(d.instance(first[id(d)]))
        a("\n")

    # Mapping registers: the last two slaves (three with MAPX)
    if s.mapping:
        maps = (".va(b_adr[15:1]), .phys(b_adr[23]), .ppa(b_adr[22:1]), .pa(p_adr), .io(p_io),"
                if s.gpu else
                f".va(b_adr), .phys(1'b0), .ppa({P - 1}'d0), .pa(p_adr), .io(p_io),")
        k = ns - (3 if s.mapx else 2)
        x = k + 2
        mx = (f".mapx_stb(s_stb[{x}]), .mapx_dat_o(s_rdat[{x}*16 +: 16]), .mapx_ack(s_ack[{x}])"
              if s.mapx else ".mapx_stb(1'b0), .mapx_dat_o(), .mapx_ack()")
        a(f"""    // --------------------------------------------------- Mapping registers
    updp11_map #(.PAW({P}), .NFR({s.sram_top >> 13})) map (
        .clk(clk), .rst(rst), .init(init),
        {"" if not s.gpu else ""}{maps}
        .cyc_i(s_cyc), .par_stb(s_stb[{k}]), .sr0_stb(s_stb[{k + 1}]), .we_i(s_we),
        .adr_i(s_adr[3:1]), .sel_i(s_sel), .dat_i(s_wdat),
        .par_dat_o(s_rdat[{k}*16 +: 16]), .par_ack(s_ack[{k}]),
        .sr0_dat_o(s_rdat[{k + 1}*16 +: 16]), .sr0_ack(s_ack[{k + 1}]),
        {mx}
    );
    assign s_err[{k}] = 1'b0, s_err[{k + 1}] = 1'b0, s_stall[{k}] = 1'b0, s_stall[{k + 1}] = 1'b0;
""")
        if s.mapx:
            a(f"    assign s_err[{x}] = 1'b0, s_stall[{x}] = 1'b0;\n")
        a("\n")

    # Interrupts
    irqs = [i for d in [s.con] + devs for i in d.irqs]
    a("    // ---------------------------------------------------------- Interrupts\n")
    a("    // Sources: " + "; ".join(f"{n} {i[0]} ({o6(i[2])[3:]}, BR{i[3]})"
                                    for n, i in enumerate(irqs)) + "\n")
    a("    updp11_intc #(\n")
    a(f"        .N({len(irqs)}),\n")
    a("        .PRIS({" + ", ".join(f"3'd{i[3]}" for i in reversed(irqs)) + "}),\n")
    a("        .VECS({" + ", ".join(f"9'o{i[2]:03o}" for i in reversed(irqs)) + "})\n")
    a("    ) intc (\n")
    a("        .req({" + ", ".join(i[0] for i in reversed(irqs)) + "}), .ack(irq_acks),\n")
    a("        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack)\n")
    a("    );\n\nendmodule\n")
    return "".join(L).replace("@BAW@", "23" if s.gpu else "15").replace(
        "@BADR@", "                  // bit 23: physical (the GPU's DMA)" if s.gpu else "").replace(
        "@PAW1@", str(P - 1)).replace("@PAW@", str(P)).replace(
        "@DIES@", str(s.dies)).replace(
        "@QAW1@", str(max(P, 18) - 1)).replace("@QAW@", str(max(P, 18)))


# ---------------------------------------------------------------------------
# Symbols (C, asm11, GNU as) and documentation
# ---------------------------------------------------------------------------
def symbols(s):
    """[(symbol, value, comment)] in groups [(title, rows)]."""
    groups = []
    for d in [s.con] + s.devs:
        rows = list(d.header_regs())
        rows += [(i[4], i[2], f"vector, BR{i[3]}") for i in d.irqs]
        groups.append((f"{d.descr} '{d.name}' at {oh(d.base)}", rows, "reg"))
    seen = set()
    for d in s.devs:
        if d.bits and d.kind not in seen:
            seen.add(d.kind)
            groups.append((f"Bits and values: {d.descr}", list(d.bits), "bit"))
    if s.mapping:
        fb = "15-7" if s.paw >= 22 else "11-7"
        rows = [(f"KISAR{n}", MAP_PAR + 2 * n,
                 f"page {n} ({n * 0o20000:06o}): 8 KB frame in bits {fb}")
                for n in range(8)]
        rows.append(("SR0", MAP_SR0, "bit 0: enable mapping"))
        if s.mapx:
            rows.append(("MAPX", MAP_X, "MAPX0: the base of the eight"))
            rows += [(f"MAPX{n}", MAP_X + 2 * n, f"physical address bits 22 and up of page {n}")
                     for n in range(8)]
        groups.append((f"mapping registers at {oh(MAP_PAR)} and {oh(MAP_SR0)}"
                       + (f", {oh(MAP_X)}" if s.mapx else ""), rows, "reg"))
        bits = [("MAP_EN", 1, "SR0: mapping enabled"),
                ("MAP_IO", (s.io_base >> 6) & 0o177777, f"KISAR of the I/O page ({s.io_base:o})"
                 + (", with its MAPX at 0" if s.mapx else "")),
                ("MAP_NFR", s.sram_top >> 13,
                 f"RAM frames: 0 to {(s.sram_top >> 13) - 1} ({s.sram_top // 1024} KB)")]
        groups.append(("Mapping bits and values", bits, "bit"))
    groups.append(("Console line speeds (XCSR bits 4-3, not DEC)",
                   [("CON_SPDM", 0o30, "XCSR: the speed's bits"),
                    ("CON_SPD", 7 if s.fast else 1,
                     "the speeds there are: bit n speed n (0 the console's, 1 460800, 2 921600)")],
                   "bit"))
    if s.flash:
        groups.append(("Flash on CS1 of the SPI (address bits 23-16: 64 KB units)",
                       [("FLASH_FW", s.fl_fw >> 16, f"the firmware (0x{s.fl_fw:06X})"),
                        ("FLASH_SLOTS", s.fl_slots >> 16,
                         f"the first file slot (0x{s.fl_slots:06X})"),
                        ("FLASH_NSLOTS", s.fl_nslots, f"file slots ({s.fl_nslots}), of 64 KB")],
                       "bit"))
    names = [nm for _, rows, _ in groups for nm, _, _ in rows]
    dup = sorted({nm for nm in names if names.count(nm) > 1})
    if dup:
        raise SocError(f"symbols defined twice: {', '.join(dup)}")
    return groups


def gen_c(s):
    L = [f"/* updp11_soc.h - Registers and vectors of the {s.module} SoC\n",
         f" *\n * GENERATED by tools/socgen.py from {s.src()}: do not edit by hand.\n",
         " * Included by updp11.h; addresses in octal, as at DEC.\n */\n",
         "#ifndef UPDP11_SOC_H\n#define UPDP11_SOC_H\n\n#include <stdint.h>\n\n",
         "#ifndef UPDP11_REG\n#define UPDP11_REG(a) (*(volatile uint16_t *)(a))\n#endif\n\n",
         f'#define UPDP11_SOC "{s.module}"\n',
         f"#define UPDP11_CLK_HZ {s.clk_hz}UL   /* the one in the description (default CLK_HZ) */\n\n"]
    for title, rows, kind in symbols(s):
        L.append(f"/* {title} */\n")
        for nm, v, c in rows:
            val = f"UPDP11_REG(0{v:o})" if kind == "reg" and not nm.startswith("VEC_") else f"0{v:o}"
            if v == 0:
                val = "0"
            L.append(f"#define {nm:<14} {val:<22} /* {c} */\n")
        L.append("\n")
    L.append("#endif\n")
    return "".join(L)


def gen_asm11(s):
    L = [f"; updp11_soc.mac - Registers and vectors of the {s.module} SoC (asm11)\n",
         f";\n; GENERATED by tools/socgen.py from {s.src()}: do not edit by hand.\n",
         "; Usage: .include \"updp11_soc.mac\". Numbers in octal.\n\n"]
    for title, rows, _ in symbols(s):
        L.append(f"; {title}\n")
        for nm, v, c in rows:
            L.append(f"{nm:<14} = {v:o}".ljust(32) + f"; {c}\n")
        L.append("\n")
    return "".join(L)


def gen_gnu(s):
    L = [f"/ updp11_soc.inc - Registers and vectors of the {s.module} SoC (GNU as)\n",
         f"/\n/ GENERATED by tools/socgen.py from {s.src()}: do not edit by hand.\n",
         "/ Usage: .include \"updp11_soc.inc\". With a leading 0, in octal.\n\n"]
    for title, rows, _ in symbols(s):
        L.append(f"/ {title}\n")
        for nm, v, c in rows:
            L.append(f"{nm} = 0{v:o}".ljust(32) + f"/ {c}\n")
        L.append("\n")
    return "".join(L)


def gen_doc(s):
    here = os.path.dirname(s.outputs()["doc"])

    def rel(p):
        return os.path.relpath(os.path.join(ROOT, p), here).replace("\\", "/")

    L = [f"# SoC `{s.module}`\n\n",
         f"{s.description}. **Generated** by `tools/socgen.py` from "
         f"[{s.src()}]({rel(s.src())}); see [socgen.md]({rel('docs/socgen.md')}).\n\n",
         "| | |\n|---|---|\n",
         f"| Clock | {s.clk_hz} Hz (parameter `CLK_HZ`) |\n",
         f"| CPU | updp11_core_unified, {'with' if s.eis else 'without'} EIS, starts at "
         f"`{oh(s.reset_pc)}` |\n",
         f"| Memory | {s.ext + ' with a ' + str(s.cache_kb) + ' KB cache' if s.sram else str(s.ram_kb) + ' KB of block RAM'}"
         f" by default (`HAS_SRAM = {int(s.sram)}`) |\n",
         f"| Console | DL11 at {s.baud} baud{', with the debugger' if s.dbg else ', no debugger'} |\n\n",
         "## Map\n\n| Addresses | | |\n|---|---|---|\n"]
    for lo, hi, txt in s.map_rows():
        L.append(f"| `{lo:06o}`–`{hi:06o}` | `{lo:04X}`–`{hi:04X}` | {txt} |\n")
    L.append("\n## Interrupts\n\n| Request | Vector | Priority |\n|---|---|---|\n")
    for d in [s.con] + s.devs:
        for i in d.irqs:
            L.append(f"| {i[0]} | `{oh(i[2])}` | BR{i[3]} |\n")
    L.append("\nAt equal priority, the one earlier in the table wins.\n\n## Registers\n\n")
    for title, rows, kind in symbols(s):
        L.append(f"**{title}**\n\n| Symbol | Value | |\n|---|---|---|\n")
        for nm, v, c in rows:
            L.append(f"| `{nm}` | `{oh(v)}` | {c} |\n")
        L.append("\n")
    pins = [(d, p) for d in s.devs for p in d.ports()]
    if pins:
        L.append("## Peripheral pins\n\n| Device | Port |\n|---|---|\n")
        for d, p in pins:
            L.append(f"| {d.name} | `{p}` |\n")
        L.append("\n")
    return "".join(L)


def gen_emu(s):
    """Machine file of the emulator: '<type> <name> key=value...' per line.
    Addresses and vectors in octal with a leading 0 (strtol base 0)."""
    def o(v):
        return f"0{v:o}" if v else "0"

    def irq(d):
        if not d.irqs:
            return ""
        i = d.irqs[0]
        return f" vector={o(i[2])} priority={i[3]} irq={i[1].split('[')[1][:-1]}"

    prof = os.path.splitext(os.path.basename(s.path))[0]
    # the compiled images (tools/images.py), relative to the machine file
    img = os.path.relpath(os.path.join(ROOT, "build", prof),
                          os.path.dirname(s.outputs()["emu"])).replace("\\", "/")
    L = [f"# {os.path.basename(s.outputs()['emu'])} - uPDP-11 emulator machine\n",
         f"# GENERATED by tools/socgen.py from {s.src()}: do not edit by hand.\n",
         "# '<type> <name> key=value...'; numbers with a leading 0 are octal.\n",
         f"# The images: python tools/images.py {prof} (paths relative to this file).\n",
         f"soc {s.module} clock_hz={s.clk_hz} profile={prof} toml={s.src()}\n",
         f"cpu cpu eis={int(s.eis)} reset_pc={o(s.reset_pc)}\n",
         f"memory ram sram={int(s.sram)} ram_kb={s.ram_kb} cache_kb={s.cache_kb} "
         f"sram_top={o(s.sram_top)} sqi_half={s.sqi_half} mapping={int(s.mapping)}"
         + (f" phys_bits={s.paw}" if s.paw > 18 else "") + "\n",
         f"rom rom base={o(s.rom_base)} kb={s.rom_kb} file={s.rom_file}"
         + (f" image={img}/rom.bin sym={img}/rom.sym" if s.emu_rom else "") + "\n"]
    if s.emu_fw:
        fl = f" address=0x{s.fl_fw:06X} flash_size=0x{s.fl_size:06X}" if s.flash else ""
        L.append(f"firmware fw image={img}/firmware.img sym={img}/fw.sym{fl}\n")
    if s.mapping:
        L.append(f"map map par={o(MAP_PAR)} sr0={o(MAP_SR0)}"
                 + (f" mapx={o(MAP_X)}" if s.mapx else "") + "\n")
    c = s.con
    L.append(f"dl11 {c.name} base={o(c.base)} vector={o(c.irqs[0][2])} priority={c.irqs[0][3]} "
             f"irq=0 tx_vector={o(c.irqs[1][2])} tx_irq=1 baud={s.baud} debugger={int(s.dbg)} "
             f"fast={int(s.fast)}\n")
    for d in s.devs:
        extra = ""
        if isinstance(d, KW11L):
            extra = f" hz={d.d.get('hz', 50)}"
        elif isinstance(d, GPIO):
            extra = f" bits={d.width()}"
        elif isinstance(d, SPI):
            extra = f" cs={d.ncs()}"
        elif isinstance(d, VGA):
            extra = (f" screen={o(d.screen)} font={d.d.get('font', 'font.hex')}"
                     f" font_image={img}/font.bin")
            if d.pixel_hz:
                extra += f" pixel_hz={d.pixel_hz}"
        elif isinstance(d, Sound):
            extra = f" pre={sound_pre(s.clk_hz)}"
        elif isinstance(d, PSCal):
            extra = f" dies={d.dies}"
        elif isinstance(d, Audio):
            extra = f" vbase={o(d.vbase)}" + (f" square={d.square}" if d.square else "")
        if d.name in s.emu_attach:
            extra += f" attach={','.join(s.emu_attach[d.name])}"
        L.append(f"{d.kind} {d.name} base={o(d.base)}{irq(d)}{extra}\n")
    return "".join(L)


GENS = {"verilog": gen_verilog, "c": gen_c, "asm11": gen_asm11, "gnu": gen_gnu, "doc": gen_doc,
        "emu": gen_emu}


def main(argv=None):
    ap = argparse.ArgumentParser(description="uPDP-11 SoC generator")
    ap.add_argument("description", help=".toml file")
    ap.add_argument("--check", action="store_true",
                    help="do not write: fail if the generated output differs from the existing files")
    ap.add_argument("--sources", action="store_true", help="RTL files of the SoC")
    o = ap.parse_args(argv)
    try:
        s = Soc(o.description)
    except (SocError, tomllib.TOMLDecodeError) as e:
        sys.exit(f"{o.description}: {e}")
    if o.sources:
        print("\n".join(s.rtl_files()))
        return 0
    bad = 0
    for key, path in s.outputs().items():
        txt = GENS[key](s)
        rel = os.path.relpath(path, ROOT)
        if o.check:
            cur = open(path, encoding="utf-8").read() if os.path.isfile(path) else None
            if cur != txt:
                print(f"out of date: {rel}")
                bad += 1
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = f"{path}.{os.getpid()}.tmp"      # atomic: another test may be reading it
            with open(tmp, "w", encoding="utf-8", newline="\n") as f:
                f.write(txt)
            os.replace(tmp, path)
            print(f"written: {rel}")
    if o.check:
        print("up to date" if not bad else f"{bad} files out of date: python tools/socgen.py "
              f"{o.description}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
