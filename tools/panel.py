"""Panel frontal virtual de uPDP-11 (Tkinter), con consola integrada.

  python tools/panel.py [-p COMn]

Usa la interfaz de depuración por la UART de la consola (tools/updp11dbg.py).
El panel abre el puerto y hace también de terminal: lo que escribe la CPU sale
en la ventana de consola y lo que se teclea en ella le llega. Para cada
operación del panel la placa entra en modo depuración; si la CPU sigue en
marcha al acabar, la línea vuelve a la consola. Con la CPU parada se queda en
modo depuración (la consola no funciona hasta continuar).

Luces y botones, al estilo de los paneles de DEC:
  ADDRESS  dirección del panel (o el PC con la CPU parada)
  DATA     el último dato examinado o depositado; con la CPU en marcha, el
           registro de visualización (lo que el programa escribe en 177570)
  SWITCHES registro de interruptores (pulsar cada uno para cambiarlo); el
           programa lo lee en 177570
  LOAD ADRS dirección <- interruptores      EXAM  dato <- memoria; avanza +2
  DEP       memoria <- interruptores; avanza  START PC <- dirección y continuar
  CONT      continuar   HALT  parar   STEP  una instrucción
  BP0/BP1   punto de ruptura en la dirección de los interruptores (otra vez: quitarlo)
  "Cargar..." ensambla un .s, lo deposita y deja el PC en su entrada.
"""
import argparse
import os
import queue
import sys
import threading
import time
import tkinter as tk
from tkinter import filedialog, messagebox

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import updp11dbg as D  # noqa: E402

BG = "#2b2b2b"
PANEL = "#5a1e1e"
LIGHT_ON = "#ff5a3c"
LIGHT_OFF = "#3a1a14"
SW_COLORS = ["#c94f3d", "#e8d9b0"]          # grupos de 3 bits alternos
TEXT = "#f0e6d0"


class Link:
    """Puerto serie compartido entre la consola (hilo lector) y la depuración."""

    def __init__(self, port):
        import serial
        self.ser = serial.Serial(port, 115200, timeout=0.2)
        self.lock = threading.Lock()
        self.dbg = D.Debugger(ser=self.ser)
        self.rx = queue.Queue()
        self.stop = False
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        while not self.stop:
            with self.lock:
                n = 0 if self.dbg.active else self.ser.in_waiting
                data = self.ser.read(n) if n else b""
            if data:
                self.rx.put(data)
            else:
                time.sleep(0.02)

    def send(self, data):
        with self.lock:
            if not self.dbg.active:
                self.ser.write(data)

    def debug(self, fn):
        """Ejecuta fn(dbg) en modo depuración (entra si hace falta; si la placa
        había vuelto sola a la consola, vuelve a entrar y repite)."""
        with self.lock:
            for attempt in range(2):
                if not self.dbg.active:
                    data = self.ser.read(self.ser.in_waiting)   # lo pendiente de la consola
                    if data:
                        self.rx.put(data)
                    self.dbg.enter()
                try:
                    return fn(self.dbg)
                except D.DebugError:
                    self.dbg.active = False
                    if attempt:
                        raise

    def release(self):
        """Vuelve a la consola si estaba en modo depuración."""
        with self.lock:
            if self.dbg.active:
                self.dbg.exit()

    def close(self):
        self.stop = True
        try:
            self.release()
        finally:
            self.ser.close()


class Lights(tk.Canvas):
    def __init__(self, master, n=16, r=7, gap=26):
        # (6 px más tras el bit 15 y entre cada grupo de 3 bits: hasta 36)
        super().__init__(master, width=n * gap + 30 + 40, height=2 * r + 10, bg=PANEL,
                         highlightthickness=0)
        self.items = []
        for i in range(n):
            bit = n - 1 - i
            x = 15 + i * gap + (6 if bit < 15 else 0) + 6 * ((15 - bit) // 3 if bit < 15 else 0)
            self.items.append(self.create_oval(x - r, 5, x + r, 5 + 2 * r, fill=LIGHT_OFF, outline=""))

    def show(self, v):
        for i, it in enumerate(self.items):
            self.itemconfig(it, fill=LIGHT_ON if (v >> (15 - i)) & 1 else LIGHT_OFF)


class Switches(tk.Canvas):
    def __init__(self, master, on_change, gap=26):
        super().__init__(master, width=16 * gap + 30 + 40, height=44, bg=PANEL, highlightthickness=0)
        self.value = 0
        self.on_change = on_change
        self.items = []
        for i in range(16):
            bit = 15 - i
            x = 15 + i * gap + (6 if bit < 15 else 0) + 6 * ((15 - bit) // 3 if bit < 15 else 0)
            color = SW_COLORS[((15 - bit + 2) // 3) % 2]
            it = self.create_rectangle(x - 8, 4, x + 8, 40, fill=color, outline="#111")
            knob = self.create_rectangle(x - 6, 6, x + 6, 20, fill="#222", outline="")
            self.items.append((it, knob, bit))
            for t in (it, knob):
                self.tag_bind(t, "<Button-1>", lambda e, b=bit: self.toggle(b))
        self.draw()

    def toggle(self, bit):
        self.set(self.value ^ (1 << bit))

    def set(self, v):
        self.value = v & 0xFFFF
        self.draw()
        self.on_change(self.value)

    def draw(self):
        for it, knob, bit in self.items:
            x0, _, x1, _ = self.coords(it)
            up = (self.value >> bit) & 1
            self.coords(knob, x0 + 2, 6 if up else 24, x1 - 2, 20 if up else 38)


def octhex(v):
    return f"{v:06o}  ({v:04X})"


class Panel:
    def __init__(self, root, link):
        self.root = root
        self.link = link
        self.addr = 0
        self.data = 0
        self.halted = False
        self.cause = 0
        self.last = None                        # 'E' o 'D': EXAM/DEP seguidos avanzan
        self.bp = [None, None]
        self.last_key = 0.0
        root.title("uPDP-11 - panel frontal")
        root.configure(bg=BG)

        top = tk.Frame(root, bg=PANEL, padx=10, pady=8)
        top.pack(fill="x")
        tk.Label(top, text="uPDP-11", fg=TEXT, bg=PANEL, font=("Helvetica", 16, "bold")).grid(
            row=0, column=0, sticky="w")
        self.st_run = tk.Label(top, text="RUN", fg=LIGHT_OFF, bg=PANEL, font=("Helvetica", 10, "bold"))
        self.st_halt = tk.Label(top, text="HALT", fg=LIGHT_OFF, bg=PANEL, font=("Helvetica", 10, "bold"))
        self.st_dbg = tk.Label(top, text="", fg=TEXT, bg=PANEL)
        self.st_run.grid(row=0, column=1, padx=8)
        self.st_halt.grid(row=0, column=2, padx=8)
        self.st_dbg.grid(row=0, column=3, padx=8, sticky="w")

        def row(r, name):
            tk.Label(top, text=name, fg=TEXT, bg=PANEL, width=9, anchor="w").grid(row=r, column=0, sticky="w")
        row(1, "ADDRESS")
        self.l_addr = Lights(top)
        self.l_addr.grid(row=1, column=1, columnspan=4, sticky="w")
        self.t_addr = tk.Label(top, fg=TEXT, bg=PANEL, font=("Courier", 11))
        self.t_addr.grid(row=1, column=5, sticky="w")
        row(2, "DATA")
        self.l_data = Lights(top)
        self.l_data.grid(row=2, column=1, columnspan=4, sticky="w")
        self.t_data = tk.Label(top, fg=TEXT, bg=PANEL, font=("Courier", 11))
        self.t_data.grid(row=2, column=5, sticky="w")
        row(3, "SWITCHES")
        self.t_sw = tk.Label(top, fg=TEXT, bg=PANEL, font=("Courier", 11))
        self.sw = Switches(top, self.switches_changed)
        self.sw.grid(row=3, column=1, columnspan=4, sticky="w")
        self.t_sw.grid(row=3, column=5, sticky="w")
        self.sw_ready = False                   # el primer set(0) no va a la placa
        self.sw.set(0)
        self.sw_ready = True

        btns = tk.Frame(root, bg=PANEL, padx=10, pady=6)
        btns.pack(fill="x")
        for i, (txt, fn) in enumerate([
                ("LOAD ADRS", self.load_adrs), ("EXAM", self.exam), ("DEP", self.dep),
                ("START", self.start), ("CONT", self.cont), ("HALT", self.halt),
                ("STEP", self.step), ("BP0", lambda: self.toggle_bp(0)),
                ("BP1", lambda: self.toggle_bp(1)), ("Cargar...", self.load_file)]):
            tk.Button(btns, text=txt, command=fn, width=9).grid(row=0, column=i, padx=2)

        mid = tk.Frame(root, bg=BG, padx=10, pady=6)
        mid.pack(fill="x")
        self.t_regs = tk.Label(mid, fg=TEXT, bg=BG, font=("Courier", 10), justify="left")
        self.t_regs.pack(anchor="w")

        con = tk.Frame(root, bg=BG, padx=10, pady=6)
        con.pack(fill="both", expand=True)
        tk.Label(con, text="Consola (teclear aquí)", fg=TEXT, bg=BG).pack(anchor="w")
        self.console = tk.Text(con, height=16, width=90, bg="black", fg="#9eff9e",
                               insertbackground="#9eff9e", font=("Courier", 10))
        self.console.pack(fill="both", expand=True)
        self.console.bind("<Key>", self.key)

        self.refresh_lights()
        self.root.after(50, self.poll_console)
        self.root.after(1000, self.poll_status)
        self.root.protocol("WM_DELETE_WINDOW", self.close)

    def switches_changed(self, v):
        self.t_sw.config(text=octhex(v))
        if self.sw_ready:
            self.dbg(lambda d: d.setsw(v))

    # ------------------------------------------------------------ consola
    def key(self, e):
        if e.char:
            ch = e.char.encode("latin-1", "replace")
            if ch == b"\n":
                ch = b"\r"
            self.link.send(ch)
            self.last_key = time.time()
        return "break"

    def poll_console(self):
        try:
            while True:
                data = self.link.rx.get_nowait()
                txt = data.decode("latin-1").replace("\r\n", "\n").replace("\r", "")
                self.console.insert("end", txt)
                self.console.see("end")
        except queue.Empty:
            pass
        self.root.after(50, self.poll_console)

    # ------------------------------------------------------------ depuración
    def dbg(self, fn, release_if_running=True):
        """Operación del panel: fn(dbg), y después el estado de la CPU."""
        try:
            r = self.link.debug(fn)
            st = self.link.debug(lambda d: d.status())
            self.halted, self.cause = st.halted, st.cause
            if self.halted:
                self.addr = st.value
                self.read_regs()
            elif release_if_running:
                self.link.release()
            self.refresh_lights()
            return r
        except D.DebugError as e:
            self.st_dbg.config(text=f"error: {e}")
            return None

    def read_regs(self):
        v = self.link.debug(lambda d: d.regs())
        names = D.REG_NAMES
        p = v[8]
        flags = "".join(c if p & m else "-" for c, m in zip("NZVC", (8, 4, 2, 1)))
        self.t_regs.config(text="   ".join(f"{names[i]} {v[i]:06o}" for i in range(8)) +
                           f"\nPSW {p:06o} ({p:04X})  prioridad {(p >> 5) & 7}  {flags}")

    def refresh_lights(self):
        self.l_addr.show(self.addr)
        self.l_data.show(self.data)
        self.t_addr.config(text=octhex(self.addr))
        self.t_data.config(text=octhex(self.data))
        self.st_run.config(fg=LIGHT_OFF if self.halted else LIGHT_ON)
        self.st_halt.config(fg=LIGHT_ON if self.halted else LIGHT_OFF)
        bps = ", ".join(f"BP{i}={a:06o}" for i, a in enumerate(self.bp) if a is not None)
        self.st_dbg.config(text=(f"parada: {D.CAUSES[self.cause]}" if self.halted else "en marcha") +
                           (f"   {bps}" if bps else ""))
        if not self.halted:
            self.t_regs.config(text="(registros: con la CPU parada)")

    def poll_status(self):
        # En marcha: mira si la CPU se ha parado sola (HALT, ruptura), sin
        # molestar mientras se teclea. Parada: mantiene vivo el modo depuración
        # (la placa vuelve sola a la consola tras 3 s sin órdenes).
        if self.halted:
            try:
                self.link.debug(lambda d: d.command(D.PING))
            except D.DebugError as e:
                self.st_dbg.config(text=f"error: {e}")
        elif time.time() - self.last_key > 2.0:
            v = self.dbg(lambda d: d.getdisp())
            if v is not None and not self.halted:
                self.data = v                   # en marcha: visualización (177570)
                self.refresh_lights()
        self.root.after(1000, self.poll_status)

    def load_adrs(self):
        self.addr = self.sw.value & 0xFFFE
        self.last = None
        self.refresh_lights()

    def exam(self):
        if self.last == "E":
            self.addr = (self.addr + 2) & 0xFFFF
        a = self.addr
        v = self.dbg(lambda d: d.rmem(a))
        if v is not None:
            self.data = v
            self.last = "E"
            self.refresh_lights()

    def dep(self):
        if self.last == "D":
            self.addr = (self.addr + 2) & 0xFFFF
        a, v = self.addr, self.sw.value
        self.dbg(lambda d: d.wmem(a, v))
        self.data = v
        self.last = "D"
        self.refresh_lights()

    def start(self):
        a = self.addr
        self.dbg(lambda d: (d.halt(), d.wreg(7, a), d.run()))

    def cont(self):
        self.dbg(lambda d: d.run())

    def halt(self):
        self.dbg(lambda d: d.halt(), release_if_running=False)

    def step(self):
        self.dbg(lambda d: d.step(), release_if_running=False)

    def toggle_bp(self, n):
        a = None if self.bp[n] is not None else (self.sw.value & 0xFFFE)
        self.dbg(lambda d: d.setbp(n, a))
        self.bp[n] = a
        self.refresh_lights()

    def load_file(self):
        path = filedialog.askopenfilename(title="Programa", filetypes=[("Ensamblador", "*.s")])
        if not path:
            return
        import asm11
        asm = asm11.Assembler()
        try:
            asm.run(open(path, encoding="utf-8").read(), path)
        except Exception as e:                  # noqa: BLE001
            messagebox.showerror("Ensamblador", str(e))
            return
        entry = asm.entry if asm.entry is not None else min(asm.words)

        def do(d):
            d.halt()
            d.load(asm.words)
            d.wreg(7, entry)
        self.dbg(do, release_if_running=False)
        self.st_dbg.config(text=f"{len(asm.words)} palabras cargadas; PC = {entry:06o}: CONT para ejecutar")

    def close(self):
        try:
            self.link.close()
        finally:
            self.root.destroy()


def main():
    ap = argparse.ArgumentParser(description="Panel frontal virtual de uPDP-11")
    ap.add_argument("-p", "--port", help="puerto serie (si no, se busca la Xyloni)")
    o = ap.parse_args()
    port = o.port
    if not port:
        import cargar
        port = cargar.find_port()
    root = tk.Tk()
    Panel(root, Link(port))
    root.mainloop()


if __name__ == "__main__":
    main()
