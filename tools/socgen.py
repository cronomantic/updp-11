"""Generador de SoCs uPDP-11 a partir de una descripción en TOML.

Uso:
  python tools/socgen.py socs/pdp11_classic.toml            # genera todo
  python tools/socgen.py socs/pdp11_classic.toml --comprobar  # ¿está al día lo generado?
  python tools/socgen.py socs/pdp11_classic.toml --fuentes    # ficheros RTL que necesita

De una descripción salen (ver docs/socgen.md):
  - el Verilog del SoC entero (CPU, depurador, memoria, decodificador,
    periféricos e interrupciones);
  - updp11_soc.h, con los registros y vectores para C (lo incluye updp11.h);
  - updp11_soc.mac (asm11) y updp11_soc.inc (GNU as), con los mismos símbolos;
  - una página Markdown con el mapa de memoria y los registros.

Las rutas de salida se dan en la sección [salida], relativas a la raíz del
repositorio; si faltan, van junto a la descripción.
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
    """Octal con el hexadecimal entre paréntesis."""
    return f"{v:06o} ({v:04X})"


def log2(n):
    k = n.bit_length() - 1
    if n <= 0 or (1 << k) != n:
        raise SocError(f"{n} no es potencia de 2")
    return k


# ---------------------------------------------------------------------------
# Dispositivos
# ---------------------------------------------------------------------------
class Device:
    """Un esclavo del decodificador con registros, interrupciones y pines."""
    tipo = ""
    window = 8
    fixed_base = None           # dirección de DEC (si la hay)
    vectors = ()                # (sufijo de la petición, vector fijo o None, prioridad por defecto)
    regs = ()                   # (nombre, desplazamiento, descripción)
    bits = ()                   # (símbolo, valor, descripción), comunes al tipo
    rtl = ()                    # ficheros RTL
    descr = ""

    def __init__(self, d, idx):
        self.d = d
        self.nombre = d.get("name", self.default_name(idx))
        if not self.nombre.isidentifier():
            raise SocError(f"nombre de dispositivo no válido: {self.nombre!r}")
        self.base = d.get("base", self.fixed_base)
        self.prio = d.get("priority")
        self.vec = d.get("vector")
        self.irqs = []          # (señal de petición, señal de ack, vector, prioridad, símbolo)
        known = {"type", "name", "base", "priority", "vector"} | set(self.params())
        extra = set(d) - known
        if extra:
            raise SocError(f"{self.nombre}: claves desconocidas: {', '.join(sorted(extra))}")

    def default_name(self, idx):
        return f"{self.tipo}{idx}"

    def params(self):
        return {}

    @property
    def up(self):
        return self.nombre.upper()

    def sym(self, reg):
        return f"{self.up}_{reg}"

    def mask(self):
        return 0xFFFF & ~(self.window - 1)

    def ports(self):
        return []

    def extra(self):
        """Ventanas de más, después de la de los registros: [(sufijo, base, tamaño, qué)]."""
        return []

    def instance(self, k):
        """k: índice en el decodificador de la ventana de los registros (las de
        extra() van a continuación)."""
        raise NotImplementedError

    def header_regs(self):
        """(símbolo, dirección, comentario)."""
        return [(self.sym(r), self.base + off, c) for r, off, c in self.regs]


class DL11(Device):
    tipo = "dl11"
    fixed_base = 0o177560
    regs = (("RCSR", 0, "7 DONE, 6 IE"), ("RBUF", 2, "7-0 carácter; leerlo borra DONE"),
            ("XCSR", 4, "7 READY, 6 IE"), ("XBUF", 6, "escribir envía el carácter"))
    rtl = ("rtl/periph/updp11_uart.v", "rtl/periph/updp11_dl11.v")
    descr = "consola DL11"

    def default_name(self, idx):
        return "con"

    def header_regs(self):          # nombres de DEC, sin prefijo
        return [(r, self.base + off, c) for r, off, c in self.regs]


class KW11L(Device):
    tipo = "kw11l"
    window = 2
    fixed_base = 0o177546
    regs = (("LKS", 0, "7 MONITOR (escribir 0 lo borra), 6 IE"),)
    rtl = ("rtl/periph/updp11_kw11l.v",)
    descr = "reloj de línea KW11-L"

    def default_name(self, idx):
        return "lclk"

    def params(self):
        return {"hz": 50}

    def header_regs(self):
        return [("LKS", self.base, self.regs[0][2])]

    def instance(self, k):
        req, ack = self.irqs[0][0], self.irqs[0][1]
        return f"""    updp11_kw11l #(.CLK_HZ(CLK_HZ), .LINE_HZ(LINE_HZ)) {self.nombre} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .irq({req}), .irq_ack({ack})
    );
"""


class SWR(Device):
    tipo = "swr"
    window = 2
    fixed_base = 0o177570
    rtl = ("rtl/periph/updp11_swr.v",)
    descr = "interruptores / visualización de la consola"

    def default_name(self, idx):
        return "swr"

    def header_regs(self):
        return [("SWR", self.base, "interruptores (al leer)"),
                ("DISP", self.base, "visualización (al escribir)")]

    def instance(self, k):
        return f"""    updp11_swr {self.nombre} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .sw(swr_sw), .disp(swr_disp)
    );
"""


class NewDevice(Device):
    """Periféricos propios: ventana de 8 bytes, un vector flotante."""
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
    tipo = "gpio"
    regs = (("CSR", 0, "7 CHG, 6 IE"), ("DIR", 2, "1 = salida"), ("OUT", 4, "salidas"),
            ("IN", 6, "pines (solo lectura)"))
    bits = (("GPIO_CHG", 0o200, "alguna entrada ha cambiado (escribir 0 lo borra)"),
            ("GPIO_IE", 0o100, "interrupción por cambio"))
    rtl = ("rtl/periph/updp11_gpio.v",)
    descr = "GPIO"

    def params(self):
        return {"bits": 8}

    def width(self):
        w = self.d.get("bits", 8)
        if not 1 <= w <= 16:
            raise SocError(f"{self.nombre}: bits = {w} (1 a 16)")
        return w

    def ports(self):
        w = self.width()
        r = f"[{w - 1}:0] " if w > 1 else ""
        n = self.nombre
        return [f"input  wire {r}{n}_i", f"output wire {r}{n}_o", f"output wire {r}{n}_oe"]

    def instance(self, k):
        n = self.nombre
        return (f"    updp11_gpio #(.W({self.width()})) {n} (\n" + self.wb(k) +
                f"        .gpio_i({n}_i), .gpio_o({n}_o), .gpio_oe({n}_oe)\n    );\n")


class Timer(NewDevice):
    tipo = "timer"
    vectors = (("irq", None, 6),)
    regs = (("CSR", 0, "0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF"),
            ("CSB", 2, "recarga"), ("CTR", 4, "cuenta (solo lectura)"))
    bits = (("TIM_RUN", 0o1, "contando"), ("TIM_REP", 0o2, "repetir"),
            ("TIM_PS1", 0o0, "prescaler 1"), ("TIM_PS8", 0o4, "prescaler 8"),
            ("TIM_PS64", 0o10, "prescaler 64"), ("TIM_PS1024", 0o14, "prescaler 1024"),
            ("TIM_OUT", 0o40, "nivel de la salida de onda"), ("TIM_IE", 0o100, "interrupción"),
            ("TIM_DONE", 0o200, "fin de cuenta (escribir 0 lo borra)"),
            ("TIM_OVF", 0o100000, "fin de cuenta con DONE a 1"))
    rtl = ("rtl/periph/updp11_timer.v",)
    descr = "temporizador"

    def default_name(self, idx):
        return f"tim{idx}"

    def ports(self):
        return [f"output wire {self.nombre}_out"]

    def instance(self, k):
        n = self.nombre
        return f"    updp11_timer {n} (\n" + self.wb(k) + f"        .tout({n}_out)\n    );\n"


class SPI(NewDevice):
    tipo = "spi"
    regs = (("CSR", 0, "0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS"),
            ("DATA", 2, "escribir envía; leer da lo recibido"),
            ("DIV", 4, "SCK = reloj / (2 (DIV + 1))"))
    bits = (("SPI_CPHA", 0o1, "muestrear en el segundo flanco"), ("SPI_CPOL", 0o2, "SCK a 1 en reposo"),
            ("SPI_LSB", 0o4, "primero el bit bajo"), ("SPI_IE", 0o100, "interrupción"),
            ("SPI_DONE", 0o200, "listo"), ("SPI_CS0", 0o400, "CS0 activa"),
            ("SPI_CS1", 0o1000, "CS1 activa"), ("SPI_CS2", 0o2000, "CS2 activa"),
            ("SPI_CS3", 0o4000, "CS3 activa"))
    rtl = ("rtl/periph/updp11_spi.v",)
    descr = "SPI"

    def params(self):
        return {"cs": 1}

    def ncs(self):
        c = self.d.get("cs", 1)
        if not 1 <= c <= 4:
            raise SocError(f"{self.nombre}: cs = {c} (1 a 4)")
        return c

    def ports(self):
        n, c = self.nombre, self.ncs()
        r = f"[{c - 1}:0] " if c > 1 else ""
        return [f"output wire {n}_sck", f"output wire {n}_mosi", f"input  wire {n}_miso",
                f"output wire {r}{n}_cs_n"]

    def instance(self, k):
        n = self.nombre
        return (f"    updp11_spi #(.NCS({self.ncs()})) {n} (\n" + self.wb(k) +
                f"        .sck({n}_sck), .mosi({n}_mosi), .miso({n}_miso), .cs_n({n}_cs_n)\n    );\n")


class I2C(NewDevice):
    tipo = "i2c"
    regs = (("CSR", 0, "0 START, 1 STOP, 2 WRITE, 3 READ, 4 NAK, 5 RXNAK, 6 IE, 7 DONE"),
            ("DATA", 2, "byte enviado / recibido"),
            ("DIV", 4, "SCL = reloj / (4 (DIV + 1))"))
    bits = (("I2C_START", 0o1, "condición de inicio"), ("I2C_STOP", 0o2, "condición de parada"),
            ("I2C_WRITE", 0o4, "enviar DATA"), ("I2C_READ", 0o10, "recibir en DATA"),
            ("I2C_NAK", 0o20, "responder NACK al leer"),
            ("I2C_RXNAK", 0o40, "el esclavo no respondió ACK"),
            ("I2C_IE", 0o100, "interrupción"), ("I2C_DONE", 0o200, "listo"))
    rtl = ("rtl/periph/updp11_i2c.v",)
    descr = "I²C"

    def ports(self):
        n = self.nombre
        return [f"input  wire {n}_scl_i", f"output wire {n}_scl_oe",
                f"input  wire {n}_sda_i", f"output wire {n}_sda_oe"]

    def instance(self, k):
        n = self.nombre
        return (f"    updp11_i2c {n} (\n" + self.wb(k) +
                f"        .scl_i({n}_scl_i), .scl_oe({n}_scl_oe), .sda_i({n}_sda_i),"
                f" .sda_oe({n}_sda_oe)\n    );\n")


COLORES = ("BLACK", "BLUE", "GREEN", "CYAN", "RED", "MAGENTA", "BROWN", "LIGHT_GRAY",
           "DARK_GRAY", "LIGHT_BLUE", "LIGHT_GREEN", "LIGHT_CYAN", "LIGHT_RED",
           "LIGHT_MAGENTA", "YELLOW", "WHITE")


class VGA(NewDevice):
    tipo = "vga"
    regs = (("CSR", 0, "7 VBL (escribir 0 lo borra), 6 IE, 0 UCH"),
            ("FRM", 2, "cuadros desde el reset (solo lectura)"),
            ("UADR", 4, "caracteres de usuario: (código - C0) x 8 + fila; avanza con UDAT"),
            ("UDAT", 6, "fila de UADR (8 bits)"))
    bits = (("VGA_VBL", 0o200, "empezó el retrazo vertical (60 por segundo)"),
            ("VGA_IE", 0o100, "interrupción en cada retrazo"),
            ("VGA_UCH", 0o1, "códigos C0-FF de los caracteres de usuario"),
            ("VGA_USER", 0o300, "primer código de los caracteres de usuario"),
            ("VGA_COLS", 40, "caracteres por fila"),
            ("VGA_ROWS", 30, "filas")) + tuple(
        (f"COLOR_{c}", i, f"color {i}") for i, c in enumerate(COLORES))
    rtl = ("rtl/periph/updp11_vga.v",)
    descr = "pantalla de texto VGA"

    def default_name(self, idx):
        return "vga" if idx == 0 else f"vga{idx}"

    def params(self):
        return {"screen": 0o160000, "font": "font.hex"}

    def __init__(self, d, idx):
        super().__init__(d, idx)
        self.screen = d.get("screen", 0o160000)
        if self.screen & 0o7777 or not 0o160000 <= self.screen < 0o170000:
            raise SocError(f"{self.nombre}: la pantalla va en 160000 (4 KB alineados, página de E/S)")

    def extra(self):
        return [("_SCREEN", self.screen, 4096, "pantalla (40 x 30 palabras: carácter y color)")]

    def header_regs(self):
        return super().header_regs() + [(self.sym("SCREEN"), self.screen,
                                         "pantalla: fila x 40 + columna; byte bajo carácter, alto color")]

    def ports(self):
        n = self.nombre
        return [f"output wire [1:0] {n}_r", f"output wire [1:0] {n}_g",
                f"output wire [1:0] {n}_b", f"output wire {n}_hs", f"output wire {n}_vs"]

    def instance(self, k):
        n = self.nombre
        font = self.d.get("font", "font.hex")
        return f"""    updp11_vga #(.FONT("{font}")) {n} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .scr_stb(s_stb[{k + 1}]), .we_i(s_we), .adr_i(s_adr[11:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .scr_dat_o(s_rdat[{k + 1}*16 +: 16]), .scr_ack(s_ack[{k + 1}]),
        .reg_stb(s_stb[{k}]), .reg_dat_o(s_rdat[{k}*16 +: 16]), .reg_ack(s_ack[{k}]),
        .irq({self.irqs[0][0]}), .irq_ack({self.irqs[0][1]}),
        .vga_r({n}_r), .vga_g({n}_g), .vga_b({n}_b),
        .vga_hs({n}_hs), .vga_vs({n}_vs)
    );
    assign s_err[{k}] = 1'b0, s_err[{k + 1}] = 1'b0, s_stall[{k}] = 1'b0, s_stall[{k + 1}] = 1'b0;
"""


class PS2(NewDevice):
    tipo = "ps2"
    regs = (("CSR", 0, "7 DONE (leer BUF lo borra), 6 IE"),
            ("BUF", 2, "7-0 byte del teclado; 15 ERROR, 14 OVERRUN, 13 FRAMING"))
    bits = (("PS2_DONE", 0o200, "hay un byte en BUF"), ("PS2_IE", 0o100, "interrupción"),
            ("PS2_ERROR", 0o100000, "OVERRUN o FRAMING"),
            ("PS2_OVERRUN", 0o40000, "se perdió el byte anterior"),
            ("PS2_FRAMING", 0o20000, "trama mal (inicio, paridad o parada)"))
    rtl = ("rtl/periph/updp11_ps2.v",)
    descr = "teclado PS/2"

    def default_name(self, idx):
        return "kbd" if idx == 0 else f"kbd{idx}"

    def ports(self):
        n = self.nombre
        return [f"input  wire {n}_clk", f"input  wire {n}_dat"]

    def instance(self, k):
        n = self.nombre
        return (f"    updp11_ps2 #(.CLK_HZ(CLK_HZ)) {n} (\n" + self.wb(k) +
                f"        .ps2_clk({n}_clk), .ps2_dat({n}_dat)\n    );\n")


class Sonido(Device):
    """Una voz de onda cuadrada con volumen; sin interrupciones."""
    tipo = "sound"
    regs = (("FRQ", 0, "nota: f = reloj / (16 x (FRQ + 1))"),
            ("VOL", 2, "volumen: 0 (silencio) a 15"))
    rtl = ("rtl/periph/updp11_sound.v",)
    descr = "sonido"

    def default_name(self, idx):
        return "sound" if idx == 0 else f"sound{idx}"

    def ports(self):
        return [f"output wire {self.nombre}_out"]

    def instance(self, k):
        n = self.nombre
        return f"""    updp11_sound {n} (
        .clk(clk), .rst(init),
        .cyc_i(s_cyc), .stb_i(s_stb[{k}]), .we_i(s_we), .adr_i(s_adr[2:1]), .sel_i(s_sel),
        .dat_i(s_wdat), .dat_o(s_rdat[{k}*16 +: 16]), .ack_o(s_ack[{k}]), .err_o(s_err[{k}]),
        .stall_o(s_stall[{k}]),
        .snd({n}_out)
    );
"""


TYPES = {c.tipo: c for c in (KW11L, SWR, GPIO, Timer, SPI, I2C, VGA, PS2, Sonido)}

# Registros de mapeo (updp11_map), en las direcciones de la KT11
MAP_PAR = 0o172340              # KISAR0-7
MAP_SR0 = 0o177572              # SR0


def phys(a, paw):
    """Dirección de 16 bits con el mapeo apagado -> física: la página 7 es la de E/S."""
    return a | 0o600000 if paw == 18 and a >= 0o160000 else a


def physmask(mask, paw):
    """Máscara de una ventana de la página de E/S, con los bits físicos de más."""
    return mask | 0o600000 if paw == 18 else mask


# ---------------------------------------------------------------------------
# Descripción
# ---------------------------------------------------------------------------
class Soc:
    def __init__(self, path):
        self.path = os.path.abspath(path)
        with open(path, "rb") as f:
            t = tomllib.load(f)
        self.t = t
        s = self.sec("soc", {"module", "description", "clock_hz", "io_block", "free_vector"})
        self.modulo = s.get("module", os.path.splitext(os.path.basename(path))[0])
        self.descripcion = s.get("description", "SoC uPDP-11")
        self.clk_hz = s.get("clock_hz", 33333333)
        self.io_block = s.get("io_block", 0o176000)
        self.vec_free = s.get("free_vector", 0o300)

        c = self.sec("cpu", {"eis", "reset_pc"})
        self.eis = c.get("eis", True)
        self.reset_pc = c.get("reset_pc", 0o174000)

        m = self.sec("memory", {"sram", "ram_kb", "cache_kb", "sram_top", "sqi_half", "mapping"})
        self.sram = m.get("sram", False)
        self.ram_kb = m.get("ram_kb", 8)
        self.cache_kb = m.get("cache_kb", 8)
        # Registros de mapeo (updp11_map): direcciones físicas de 18 bits
        self.mapeo = m.get("mapping", False)
        self.paw = 18 if self.mapeo else 16
        # Fin de la RAM con SRAM, en direcciones físicas: con mapeo, toda la SRAM
        # salvo la página de E/S (248 KB)
        self.sram_top = m.get("sram_top", 0o760000 if self.mapeo else 0o160000)
        self.sqi_half = m.get("sqi_half", 1)
        log2(self.ram_kb)
        if self.sram_top > (0o760000 if self.mapeo else 0o160000):
            raise SocError("sram_hasta pasa de la página de E/S")
        if self.mapeo and self.sram_top != 0o760000:
            raise SocError("con mapeo, la SRAM llega siempre hasta la página de E/S (760000)")

        r = self.sec("rom", {"base", "kb", "file"})
        self.rom_base = r.get("base", 0o174000)
        self.rom_kb = r.get("kb", 1)
        self.rom_file = r.get("file", "monitor")
        log2(self.rom_kb)
        if self.rom_base & (self.rom_kb * 1024 - 1):
            raise SocError("la ROM no está alineada a su tamaño")

        k = self.sec("console", {"baud", "debugger"})
        self.baud = k.get("baud", 115200)
        self.dbg = k.get("debugger", True)

        self.salida = self.sec("output", {"verilog", "c", "asm11", "gnu", "doc"})

        # Dispositivos: la consola primero (sus interrupciones también)
        self.con = DL11({}, 0)
        self.devs = []
        count = {}
        for d in t.get("device", []):
            tp = d.get("type")
            if tp not in TYPES:
                raise SocError(f"tipo de dispositivo desconocido: {tp!r} "
                               f"(hay {', '.join(TYPES)})")
            idx = count.get(tp, 0)
            count[tp] = idx + 1
            self.devs.append(TYPES[tp](d, idx))
        names = [self.con.nombre] + [d.nombre for d in self.devs]
        dup = {n for n in names if names.count(n) > 1}
        if dup:
            raise SocError(f"nombres repetidos: {', '.join(sorted(dup))}")
        if sum(isinstance(d, KW11L) for d in self.devs) > 1:
            raise SocError("solo puede haber un KW11-L")
        if sum(isinstance(d, SWR) for d in self.devs) > 1:
            raise SocError("solo puede haber un registro de interruptores")
        self.assign()

    def sec(self, name, keys):
        s = self.t.get(name, {})
        extra = set(s) - keys
        if extra:
            raise SocError(f"[{name}]: claves desconocidas: {', '.join(sorted(extra))}")
        return s

    # Direcciones, vectores y prioridades
    def assign(self):
        nxt = self.io_block
        vec = self.vec_free
        used_vec = set()
        for d in [self.con] + self.devs:
            if d.base is None:
                nxt = (nxt + d.window - 1) & ~(d.window - 1)
                d.base, nxt = nxt, nxt + d.window
            if d.base & (d.window - 1):
                raise SocError(f"{d.nombre}: la dirección {oh(d.base)} no está alineada a "
                               f"{d.window} bytes")
        self.con.irqs = [("con_rx_irq", "irq_acks[0]", 0o60, 4, "VEC_RX"),
                         ("con_tx_irq", "irq_acks[1]", 0o64, 4, "VEC_TX")]
        used_vec |= {0o60, 0o64}
        n = 2
        for d in self.devs:
            if isinstance(d, KW11L):
                v = d.vec if d.vec is not None else 0o100
                d.irqs = [(f"{d.nombre}_irq", f"irq_acks[{n}]", v,
                           d.prio if d.prio is not None else 6, "VEC_CLOCK")]
            elif isinstance(d, NewDevice):
                if d.vec is not None:
                    v = d.vec
                else:
                    while vec in used_vec:
                        vec += 4
                    v = vec
                d.irqs = [(f"{d.nombre}_irq", f"irq_acks[{n}]", v,
                           d.prio if d.prio is not None else d.vectors[0][2], f"VEC_{d.up}")]
            else:
                continue
            v = d.irqs[0][2]
            if v in used_vec or v & 3 or not 0 < v < 0o1000:
                raise SocError(f"{d.nombre}: vector {oh(v)} repetido o no válido")
            if not 1 <= d.irqs[0][3] <= 7:
                raise SocError(f"{d.nombre}: prioridad {d.irqs[0][3]} (1 a 7)")
            used_vec.add(v)
            n += 1
        self.nirq = n

        # Ventanas: sin solapes entre sí ni con la ROM, el PSW o la RAM
        wins = [(self.rom_base, self.rom_kb * 1024, "ROM"), (0o177776, 2, "PSW")]
        if self.mapeo:
            wins += [(MAP_PAR, 16, "KISAR"), (MAP_SR0, 2, "SR0")]
        # En el espacio de 16 bits (con el mapeo apagado)
        ram_end = min(self.sram_top, 0o160000) if self.sram else self.ram_kb * 1024
        wins.append((0, ram_end, "RAM"))
        if self.sram and self.ram_kb * 1024 > min(self.sram_top, 0o160000):
            raise SocError("la RAM de bloques no cabe por debajo de sram_hasta")
        for d in [self.con] + self.devs:
            wins.append((d.base, d.window, d.nombre))
            for suf, b, w, _ in d.extra():
                if b & (w - 1):
                    raise SocError(f"{d.nombre}: {oh(b)} no está alineada a {w} bytes")
                wins.append((b, w, d.nombre + suf.lower()))
        wins.sort()
        for (a0, l0, n0), (a1, l1, n1) in zip(wins, wins[1:]):
            if a1 < a0 + l0:
                raise SocError(f"se solapan {n0} ({oh(a0)}) y {n1} ({oh(a1)})")
        if self.reset_pc < self.rom_base or self.reset_pc >= self.rom_base + self.rom_kb * 1024:
            raise SocError("reset_pc fuera de la ROM")

    def out(self, key, default):
        p = self.salida.get(key)
        if p is None:
            return os.path.join(os.path.dirname(self.path), default)
        return os.path.join(ROOT, p)

    def outputs(self):
        return {"verilog": self.out("verilog", self.modulo + ".v"),
                "c": self.out("c", "updp11_soc.h"),
                "asm11": self.out("asm11", "updp11_soc.mac"),
                "gnu": self.out("gnu", "updp11_soc.inc"),
                "doc": self.out("doc", self.modulo + ".md")}

    def rtl_files(self):
        f = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
             "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v",
             "rtl/core/updp11_core.v", "rtl/core/updp11_wb_arb2.v",
             "rtl/core/updp11_core_unified.v", "rtl/soc/updp11_wb_dec.v",
             "rtl/soc/updp11_wb_ram.v", "rtl/soc/updp11_intc.v"]
        f += list(DL11.rtl)
        for d in self.devs:
            f += [x for x in d.rtl if x not in f]
        f += ["rtl/soc/updp11_dbg.v", "rtl/soc/updp11_cache.v", "rtl/periph/updp11_sqi.v"]
        if self.mapeo:
            f.append("rtl/soc/updp11_map.v")
        f.append(os.path.relpath(self.outputs()["verilog"], ROOT).replace("\\", "/"))
        return f

    def src(self):
        return os.path.relpath(self.path, ROOT).replace("\\", "/")

    # Mapa (para los comentarios y la documentación)
    def map_rows(self):
        rows = []
        rk = self.ram_kb * 1024
        rows.append((0, rk - 1, f"RAM, {self.ram_kb} KB de bloques (HAS_SRAM = 0)"))
        top16 = min(self.sram_top, 0o160000)
        if self.mapeo:
            rows.append((0, top16 - 1,
                         f"RAM en la SRAM serie, con caché (HAS_SRAM = 1): {self.sram_top // 1024} KB "
                         f"físicos, 56 KB a la vez por los registros de mapeo"))
        else:
            rows.append((0, top16 - 1,
                         f"RAM, {top16 // 1024} KB en la SRAM serie, con caché (HAS_SRAM = 1)"))
        rows.append((self.rom_base, self.rom_base + self.rom_kb * 1024 - 1,
                     f"ROM ({self.rom_file}), {self.rom_kb} KB"))
        if self.mapeo:
            rows.append((MAP_PAR, MAP_PAR + 15, "registros de mapeo KISAR0-7"))
            rows.append((MAP_SR0, MAP_SR0 + 1, "SR0: habilitar el mapeo"))
        for d in [self.con] + self.devs:
            v = ", ".join(f"vector {o6(i[2])[3:]} ({i[2]:02X})" for i in d.irqs)
            pr = sorted({i[3] for i in d.irqs})
            extra = (f"  {v}, BR{pr[0]}" if d.irqs else "")
            rows.append((d.base, d.base + d.window - 1, f"{d.descr} «{d.nombre}»{extra}"))
            for suf, b, w, what in d.extra():
                rows.append((b, b + w - 1, f"{d.descr} «{d.nombre}»: {what}"))
        rows.append((0o177776, 0o177777, "PSW (dentro del core)"))
        return rows


# ---------------------------------------------------------------------------
# Verilog
# ---------------------------------------------------------------------------
def _decl(items):
    """Parámetros o puertos: (código, comentario); None = línea en blanco;
    (comentario, None) = línea de comentario. Comas en todos menos el último."""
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


def gen_verilog(s):
    devs = s.devs
    # Esclavos del decodificador: 0 RAM, 1 ROM, 2 consola, luego los dispositivos
    slaves = [("RAM", None), ("ROM", None), ("CON", s.con)]
    first = {}                          # dispositivo -> índice de su primera ventana
    for d in devs:
        first[id(d)] = len(slaves)
        slaves.append((d.up, d))
        slaves += [(d.up + suf, (b, w)) for suf, b, w, _ in d.extra()]
    if s.mapeo:                         # registros de mapeo: los dos últimos
        slaves += [("KISAR", None), ("SR0", None)]
    ns = len(slaves)
    has_lclk = any(isinstance(d, KW11L) for d in devs)
    has_swr = any(isinstance(d, SWR) for d in devs)
    L = []
    a = L.append

    # Cabecera
    a(f"// {s.modulo}.v - {s.descripcion}\n")
    a("//\n")
    a(f"// GENERADO por tools/socgen.py desde {s.src()}: no editar a mano.\n")
    a("// Ver docs/socgen.md y docs/soc.md. Mapa:\n")
    a("//\n")
    for lo, hi, txt in s.map_rows():
        rng = f"{lo:06o}-{hi:06o} ({lo:04X}-{hi:04X})" if hi > lo + 1 else \
              f"{lo:06o}        ({lo:04X})     "
        a(f"//   {rng}  {txt}\n")
    a("//\n")
    a("// CPU: updp11_core_unified (un solo bus).")
    if s.dbg:
        a(" Depuración (updp11_dbg): comparte la UART de la\n"
          "// consola (BREAK + firma) y es un segundo maestro del bus, delante de la CPU\n"
          "// en un árbitro updp11_wb_arb2.\n")
    else:
        a(" Sin depurador.\n")
    a("//\n"
      "// Con HAS_SRAM la caché (updp11_cache) va entre el árbitro y el decodificador:\n"
      "// atiende ella la RAM y pasa el resto (ROM, E/S) al decodificador. Los pines de\n"
      "// la SRAM están siempre en la interfaz; con HAS_SRAM = 0 quedan inactivos.\n\n")

    # Parámetros y puertos
    a(f"module {s.modulo} #(\n")
    params = [(f"parameter CLK_HZ   = {s.clk_hz}", ""),
              (f"parameter BAUD     = {s.baud}", "")]
    if has_lclk:
        lc = next(d for d in devs if isinstance(d, KW11L))
        params.append((f"parameter LINE_HZ  = {lc.d.get('hz', 50)}", ""))
    params += [(f'parameter ROM_LO   = "{s.rom_file}_lo.hex"', ""),
               (f'parameter ROM_HI   = "{s.rom_file}_hi.hex"', ""),
               (f"parameter HAS_SRAM = {int(s.sram)}", "1: RAM en la SRAM serie, con caché"),
               (f"parameter CACHE_KB = {s.cache_kb}", "tamaño de la caché: 1, 2, 4, 8, 16 o 32 KB"),
               (f"parameter SQI_HALF = {s.sqi_half}", "SCK = clk / (2 SQI_HALF)"),
               ("parameter SQI_INIT = CLK_HZ / 5000", "espera inicial de la SRAM (200 us)")]
    a(_decl(params))
    a(") (\n")
    ports = [("input  wire       clk", ""), ("input  wire       rst", ""),
             ("input  wire       uart_rxd", ""), ("output wire       uart_txd", ""),
             ("output wire       halted", ""), ("output wire       waiting", ""),
             ("output wire       bus_init", ""),
             ("output wire       dbg_active", "la UART está en modo depuración"),
             None, ("// SRAM serie 23AA02M (SQI)", None),
             ("output wire       sram_cs_n", ""), ("output wire       sram_sck", ""),
             ("output wire [3:0] sram_sio_o", ""), ("output wire [3:0] sram_sio_oe", ""),
             ("input  wire [3:0] sram_sio_i", "")]
    for d in devs:
        if d.ports():
            ports += [None, (f"// {d.descr} «{d.nombre}»", None)] + [(x, "") for x in d.ports()]
    a(_decl(ports))
    a(");\n\n")

    # Ventanas, en direcciones físicas de PAW bits
    P = s.paw
    full = (1 << P) - 1

    def lp(name, base, mask, com):
        a(f"    localparam [{P - 1}:0] {name}_BASE = {P}'o{base:0{(P + 2) // 3}o}, "
          f"{name}_MASK = {P}'o{mask:0{(P + 2) // 3}o};   // {com}\n")

    if s.mapeo:
        a("    // Direcciones físicas de 18 bits (registros de mapeo): la página de E/S está\n"
          "    // en 760000-777777\n")
    lp("RAM", 0, full & ~(s.ram_kb * 1024 - 1), f"{s.ram_kb} KB (sin SRAM)")
    a(f"    localparam [{P - 1}:0] RAM_TOP  = {P}'o{s.sram_top:0{(P + 2) // 3}o};"
      f"   // fin de la RAM con SRAM\n")
    lp("ROM", phys(s.rom_base, P), physmask(0xFFFF & ~(s.rom_kb * 1024 - 1), P), f"{s.rom_kb} KB")
    for nm, d in slaves[2:]:
        if d is None:
            continue
        if isinstance(d, tuple):            # ventana de más de un dispositivo
            b, w = d
            lp(nm, phys(b, P), physmask(0xFFFF & ~(w - 1), P), f"{w} bytes")
        else:
            lp(nm, phys(d.base, P), physmask(d.mask(), P), f"{d.window} bytes")
    if s.mapeo:
        lp("KISAR", phys(MAP_PAR, P), physmask(0o177760, P), "registros de mapeo, 16 bytes")
        lp("SR0", phys(MAP_SR0, P), physmask(0o177776, P), "habilitar el mapeo, 2 bytes")
    a("\n    // Reset del sistema: externo o instrucción RESET (INIT del Unibus)\n"
      "    wire init = rst | bus_init;\n\n")

    # CPU, árbitro y depurador
    a("""    // ------------------------------------------------------------------ CPU
    wire        cyc, stb, we, ack, err, stall;          // CPU
    wire        b_cyc, b_stb, b_we, b_ack, b_err, b_stall;  // hacia la caché o el decodificador
    wire [15:1] b_adr;
    wire [1:0]  b_sel;
    wire [15:0] b_wdat, b_rdat;
    wire        c_cyc, c_stb, c_we, c_ack, c_err, c_stall;  // hacia el decodificador
    wire [@PAW1@:1] c_adr;               // física
    wire [1:0]  c_sel;
    wire [15:0] c_wdat, c_rdat;
    // Depuración
    wire        d_halt, d_run, d_step, d_we;
    wire [1:0]  d_cause, d_bpen;
    wire [15:0] d_bp0, d_bp1, d_rdat, d_wdat;
    wire [3:0]  d_reg;
    wire [15:0] swr_sw, swr_disp;           // interruptores y visualización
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
    if s.dbg:
        a("""    // ------------------------------------- Árbitro: depuración (m0) y CPU (m1)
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
        a("""    // ------------------------------------------------------ Sin depurador
    assign b_cyc = cyc, b_stb = stb, b_we = we, b_adr = adr, b_sel = sel, b_wdat = wdat;
    assign rdat = b_rdat, ack = b_ack, err = b_err, stall = b_stall;
    assign d_halt = 1'b0, d_run = 1'b0, d_step = 1'b0, d_we = 1'b0, d_bpen = 2'b00;
    assign d_bp0 = 16'd0, d_bp1 = 16'd0, d_wdat = 16'd0, d_reg = 4'd0;
    assign swr_sw = 16'd0;
    assign dbg_active = 1'b0;

""")

    # Dirección física: de los registros de mapeo, o la misma
    if s.mapeo:
        a("    wire [17:1] p_adr;                      // física, de los registros de mapeo (updp11_map)\n"
          "    wire        p_io;                       // ... y si es de la página de E/S\n\n")
    else:
        a("    wire [15:1] p_adr = b_adr;              // física: sin mapeo, la misma\n"
          "    wire        p_io = 1'b0;                // (solo con mapeo)\n\n")

    # Caché y SRAM
    a("""    // ------------------------------------------------ Caché de la SRAM serie
    generate if (HAS_SRAM) begin : g_sram
        wire        q_ready, q_busy, q_start, q_we, q_wnext, q_rvalid;
        wire [17:0] q_addr;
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

        updp11_sqi #(.HALF(SQI_HALF), .INIT_CYC(SQI_INIT), .WORDS(8)) sqi (
            .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
            .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
            .rdata(q_rdata), .rvalid(q_rvalid),
            .cs_n(sram_cs_n), .sck(sram_sck), .sio_o(sram_sio_o), .sio_oe(sram_sio_oe),
            .sio_i(sram_sio_i)
        );
    end else begin : g_nosram
        assign c_cyc = b_cyc, c_stb = b_stb, c_we = b_we, c_adr = p_adr,
               c_sel = b_sel, c_wdat = b_wdat;
        assign b_rdat = c_rdat, b_ack = c_ack, b_err = c_err, b_stall = c_stall;
        assign sram_cs_n = 1'b1, sram_sck = 1'b0, sram_sio_o = 4'b1111, sram_sio_oe = 4'b0000;
    end endgenerate

""")

    # Decodificador
    names = [n for n, _ in slaves]
    a("    // ------------------------------------------------------- Decodificador\n")
    a("    // Esclavos: " + ", ".join(f"{i} {n}" for i, n in enumerate(names)) + "\n")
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
    a(f"        .VAR_LAT({ns}'b{'0' * ns})" +
      "         // todos de latencia fija: ack al ciclo siguiente, sin stall\n")
    a("""    ) dec (
        .clk(clk), .rst(rst),
        .m_cyc_i(c_cyc), .m_stb_i(c_stb), .m_we_i(c_we), .m_adr_i(c_adr), .m_sel_i(c_sel),
        .m_dat_i(c_wdat), .m_dat_o(c_rdat), .m_ack_o(c_ack), .m_err_o(c_err), .m_stall_o(c_stall),
        .s_cyc_o(s_cyc), .s_stb_o(s_stb), .s_we_o(s_we), .s_adr_o(s_adr), .s_sel_o(s_sel),
        .s_dat_o(s_wdat), .s_dat_i(s_rdat), .s_ack_i(s_ack), .s_err_i(s_err),
        .s_stall_i(s_stall)
    );

""")

    # Memorias
    rw = s.ram_kb * 512
    raw = log2(rw)
    ow = s.rom_kb * 512
    oaw = log2(ow)
    a(f"""    // ------------------------------------------------------------- Memorias
    // Con HAS_SRAM la caché no pasa nunca direcciones de RAM: el hueco 0 queda vacío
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

    # Consola
    a("    // ---------------------------------------------------------- Periféricos\n")
    reqs = [i[0] for d in [s.con] + devs for i in d.irqs]
    a(f"    wire {', '.join(reqs)};\n")
    a(f"    wire [{s.nirq - 1}:0] irq_acks;\n\n")
    a("""    // UART de la consola""" + (", compartida con la depuración" if s.dbg else "") + """
    localparam DIV = (CLK_HZ + BAUD / 2) / BAUD;
    wire       u_rxv, u_ferr, u_txs, u_txb, c_rxv, c_ferr, c_txs, c_txb;
    wire [7:0] u_rxd, u_txd, c_rxd, c_txd;

    updp11_uart #(.DIV(DIV)) uart (
        .clk(clk), .rst(rst),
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
        .tx_start(c_txs), .tx_data(c_txd), .tx_busy(c_txb)
    );

""")
    if not has_swr and s.dbg:
        a("    assign swr_disp = 16'd0;            // sin registro de interruptores\n\n")
    for d in devs:
        a(d.instance(first[id(d)]))
        a("\n")

    # Registros de mapeo: los dos últimos esclavos
    if s.mapeo:
        k = ns - 2
        a(f"""    // ------------------------------------------------- Registros de mapeo
    updp11_map map (
        .clk(clk), .rst(rst), .init(init),
        .va(b_adr), .pa(p_adr), .io(p_io),
        .cyc_i(s_cyc), .par_stb(s_stb[{k}]), .sr0_stb(s_stb[{k + 1}]), .we_i(s_we),
        .adr_i(s_adr[3:1]), .sel_i(s_sel), .dat_i(s_wdat),
        .par_dat_o(s_rdat[{k}*16 +: 16]), .par_ack(s_ack[{k}]),
        .sr0_dat_o(s_rdat[{k + 1}*16 +: 16]), .sr0_ack(s_ack[{k + 1}])
    );
    assign s_err[{k}] = 1'b0, s_err[{k + 1}] = 1'b0, s_stall[{k}] = 1'b0, s_stall[{k + 1}] = 1'b0;

""")

    # Interrupciones
    irqs = [i for d in [s.con] + devs for i in d.irqs]
    a("    // ------------------------------------------------------- Interrupciones\n")
    a("    // Fuentes: " + "; ".join(f"{n} {i[0]} ({o6(i[2])[3:]}, BR{i[3]})"
                                    for n, i in enumerate(irqs)) + "\n")
    a("    updp11_intc #(\n")
    a(f"        .N({len(irqs)}),\n")
    a("        .PRIS({" + ", ".join(f"3'd{i[3]}" for i in reversed(irqs)) + "}),\n")
    a("        .VECS({" + ", ".join(f"9'o{i[2]:03o}" for i in reversed(irqs)) + "})\n")
    a("    ) intc (\n")
    a("        .req({" + ", ".join(i[0] for i in reversed(irqs)) + "}), .ack(irq_acks),\n")
    a("        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack)\n")
    a("    );\n\nendmodule\n")
    return "".join(L).replace("@PAW1@", str(P - 1)).replace("@PAW@", str(P))


# ---------------------------------------------------------------------------
# Símbolos (C, asm11, GNU as) y documentación
# ---------------------------------------------------------------------------
def symbols(s):
    """[(símbolo, valor, comentario)] en grupos [(título, filas)]."""
    groups = []
    for d in [s.con] + s.devs:
        rows = list(d.header_regs())
        rows += [(i[4], i[2], f"vector, BR{i[3]}") for i in d.irqs]
        groups.append((f"{d.descr} «{d.nombre}» en {oh(d.base)}", rows, "reg"))
    seen = set()
    for d in s.devs:
        if d.bits and d.tipo not in seen:
            seen.add(d.tipo)
            groups.append((f"Bits y valores: {d.descr}", list(d.bits), "bit"))
    if s.mapeo:
        rows = [(f"KISAR{n}", MAP_PAR + 2 * n,
                 f"página {n} ({n * 0o20000:06o}): marco de 8 KB en los bits 11-7")
                for n in range(8)]
        rows.append(("SR0", MAP_SR0, "bit 0: habilitar el mapeo"))
        groups.append((f"registros de mapeo en {oh(MAP_PAR)} y {oh(MAP_SR0)}", rows, "reg"))
        groups.append(("Bits y valores del mapeo",
                       [("MAP_EN", 1, "SR0: mapeo habilitado"),
                        ("MAP_IO", 0o7600, "KISAR de la página de E/S (760000)")], "bit"))
    return groups


def gen_c(s):
    L = [f"/* updp11_soc.h - Registros y vectores del SoC {s.modulo}\n",
         f" *\n * GENERADO por tools/socgen.py desde {s.src()}: no editar a mano.\n",
         " * Lo incluye updp11.h; direcciones en octal, como en DEC.\n */\n",
         "#ifndef UPDP11_SOC_H\n#define UPDP11_SOC_H\n\n#include <stdint.h>\n\n",
         "#ifndef UPDP11_REG\n#define UPDP11_REG(a) (*(volatile uint16_t *)(a))\n#endif\n\n",
         f'#define UPDP11_SOC "{s.modulo}"\n',
         f"#define UPDP11_CLK_HZ {s.clk_hz}UL   /* el de la descripción (CLK_HZ por defecto) */\n\n"]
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
    L = [f"; updp11_soc.mac - Registros y vectores del SoC {s.modulo} (asm11)\n",
         f";\n; GENERADO por tools/socgen.py desde {s.src()}: no editar a mano.\n",
         "; Uso: .include \"updp11_soc.mac\". Números en octal.\n\n"]
    for title, rows, _ in symbols(s):
        L.append(f"; {title}\n")
        for nm, v, c in rows:
            L.append(f"{nm:<14} = {v:o}".ljust(32) + f"; {c}\n")
        L.append("\n")
    return "".join(L)


def gen_gnu(s):
    L = [f"/ updp11_soc.inc - Registros y vectores del SoC {s.modulo} (GNU as)\n",
         f"/\n/ GENERADO por tools/socgen.py desde {s.src()}: no editar a mano.\n",
         "/ Uso: .include \"updp11_soc.inc\". Con 0 delante, en octal.\n\n"]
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

    L = [f"# SoC `{s.modulo}`\n\n",
         f"{s.descripcion}. **Generado** por `tools/socgen.py` desde "
         f"[{s.src()}]({rel(s.src())}); ver [socgen.md]({rel('docs/socgen.md')}).\n\n",
         "| | |\n|---|---|\n",
         f"| Reloj | {s.clk_hz} Hz (parámetro `CLK_HZ`) |\n",
         f"| CPU | updp11_core_unified, {'con' if s.eis else 'sin'} EIS, arranque en "
         f"`{oh(s.reset_pc)}` |\n",
         f"| Memoria | {'SRAM serie con caché de ' + str(s.cache_kb) + ' KB' if s.sram else str(s.ram_kb) + ' KB de RAM de bloques'}"
         f" por defecto (`HAS_SRAM = {int(s.sram)}`) |\n",
         f"| Consola | DL11 a {s.baud} baudios{', con el depurador' if s.dbg else ', sin depurador'} |\n\n",
         "## Mapa\n\n| Direcciones | | |\n|---|---|---|\n"]
    for lo, hi, txt in s.map_rows():
        L.append(f"| `{lo:06o}`–`{hi:06o}` | `{lo:04X}`–`{hi:04X}` | {txt} |\n")
    L.append("\n## Interrupciones\n\n| Petición | Vector | Prioridad |\n|---|---|---|\n")
    for d in [s.con] + s.devs:
        for i in d.irqs:
            L.append(f"| {i[0]} | `{oh(i[2])}` | BR{i[3]} |\n")
    L.append("\nA igual prioridad gana la que está antes en la tabla.\n\n## Registros\n\n")
    for title, rows, kind in symbols(s):
        L.append(f"**{title}**\n\n| Símbolo | Valor | |\n|---|---|---|\n")
        for nm, v, c in rows:
            L.append(f"| `{nm}` | `{oh(v)}` | {c} |\n")
        L.append("\n")
    pins = [(d, p) for d in s.devs for p in d.ports()]
    if pins:
        L.append("## Pines de los periféricos\n\n| Dispositivo | Puerto |\n|---|---|\n")
        for d, p in pins:
            L.append(f"| {d.nombre} | `{p}` |\n")
        L.append("\n")
    return "".join(L)


GENS = {"verilog": gen_verilog, "c": gen_c, "asm11": gen_asm11, "gnu": gen_gnu, "doc": gen_doc}


def main(argv=None):
    ap = argparse.ArgumentParser(description="Generador de SoCs uPDP-11")
    ap.add_argument("description", help="fichero .toml")
    ap.add_argument("--check", action="store_true",
                    help="no escribir: fallar si lo generado no coincide con lo que hay")
    ap.add_argument("--sources", action="store_true", help="ficheros RTL del SoC")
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
                print(f"desfasado: {rel}")
                bad += 1
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = f"{path}.{os.getpid()}.tmp"      # atómico: otra prueba puede estar leyéndolo
            with open(tmp, "w", encoding="utf-8", newline="\n") as f:
                f.write(txt)
            os.replace(tmp, path)
            print(f"escrito: {rel}")
    if o.check:
        print("al día" if not bad else f"{bad} ficheros desfasados: python tools/socgen.py "
              f"{o.description}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
