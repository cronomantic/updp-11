"""uPDP-11 virtual front panel (Tkinter), with a built-in console.

  python tools/panel.py [-p COMn]

It uses the debug interface over the console UART (tools/updp11dbg.py).
The panel opens the port and also acts as a terminal: what the CPU writes
shows in the console window and what is typed there reaches it. For each panel
operation the board enters debug mode; if the CPU is still running afterwards,
the line returns to the console. With the CPU halted it stays in debug mode
(the console does not work until continuing).

Lights and buttons, in the style of the DEC panels:
  ADDRESS  panel address (or the PC with the CPU halted)
  DATA     the last data examined or deposited; with the CPU running, the
           display register (what the program writes to 177570)
  SWITCHES switch register (click each one to toggle it); the program reads
           it at 177570
  LOAD ADRS address <- switches              EXAM  data <- memory; advances +2
  DEP       memory <- switches; advances      START PC <- address and continue
  CONT      continue   HALT  halt   STEP  one instruction
  BP0/BP1   breakpoint at the switches address (again: remove it)
  "Load..." assembles a .s, deposits it and sets the PC to its entry.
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
SW_COLORS = ["#c94f3d", "#e8d9b0"]          # alternating 3-bit groups
TEXT = "#f0e6d0"


class Link:
    """Serial port shared between the console (reader thread) and debugging."""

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
        """Run fn(dbg) in debug mode (enter it if needed; if the board had gone
        back to the console on its own, enter again and retry)."""
        with self.lock:
            for attempt in range(2):
                if not self.dbg.active:
                    data = self.ser.read(self.ser.in_waiting)   # pending console data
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
        """Return to the console if in debug mode."""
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
        # (6 px more after bit 15 and between each 3-bit group: up to 36)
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
        self.last = None                        # 'E' or 'D': consecutive EXAM/DEP advance
        self.bp = [None, None]
        self.last_key = 0.0
        root.title("uPDP-11 - front panel")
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
        self.sw_ready = False                   # the first set(0) is not sent to the board
        self.sw.set(0)
        self.sw_ready = True

        btns = tk.Frame(root, bg=PANEL, padx=10, pady=6)
        btns.pack(fill="x")
        for i, (txt, fn) in enumerate([
                ("LOAD ADRS", self.load_adrs), ("EXAM", self.exam), ("DEP", self.dep),
                ("START", self.start), ("CONT", self.cont), ("HALT", self.halt),
                ("STEP", self.step), ("BP0", lambda: self.toggle_bp(0)),
                ("BP1", lambda: self.toggle_bp(1)), ("Load...", self.load_file)]):
            tk.Button(btns, text=txt, command=fn, width=9).grid(row=0, column=i, padx=2)

        mid = tk.Frame(root, bg=BG, padx=10, pady=6)
        mid.pack(fill="x")
        self.t_regs = tk.Label(mid, fg=TEXT, bg=BG, font=("Courier", 10), justify="left")
        self.t_regs.pack(anchor="w")

        con = tk.Frame(root, bg=BG, padx=10, pady=6)
        con.pack(fill="both", expand=True)
        tk.Label(con, text="Console (type here)", fg=TEXT, bg=BG).pack(anchor="w")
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

    # ------------------------------------------------------------ console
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

    # ------------------------------------------------------------ debugging
    def dbg(self, fn, release_if_running=True):
        """Panel operation: fn(dbg), then the CPU status."""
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
                           f"\nPSW {p:06o} ({p:04X})  priority {(p >> 5) & 7}  {flags}")

    def refresh_lights(self):
        self.l_addr.show(self.addr)
        self.l_data.show(self.data)
        self.t_addr.config(text=octhex(self.addr))
        self.t_data.config(text=octhex(self.data))
        self.st_run.config(fg=LIGHT_OFF if self.halted else LIGHT_ON)
        self.st_halt.config(fg=LIGHT_ON if self.halted else LIGHT_OFF)
        bps = ", ".join(f"BP{i}={a:06o}" for i, a in enumerate(self.bp) if a is not None)
        self.st_dbg.config(text=(f"halted: {D.CAUSES[self.cause]}" if self.halted else "running") +
                           (f"   {bps}" if bps else ""))
        if not self.halted:
            self.t_regs.config(text="(registers: with the CPU halted)")

    def poll_status(self):
        # Running: check whether the CPU halted on its own (HALT, breakpoint),
        # without disturbing typing. Halted: keep debug mode alive (the board
        # returns to the console on its own after 3 s without commands).
        if self.halted:
            try:
                self.link.debug(lambda d: d.command(D.PING))
            except D.DebugError as e:
                self.st_dbg.config(text=f"error: {e}")
        elif time.time() - self.last_key > 2.0:
            v = self.dbg(lambda d: d.getdisp())
            if v is not None and not self.halted:
                self.data = v                   # running: display register (177570)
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
        path = filedialog.askopenfilename(title="Program", filetypes=[("Assembler", "*.s")])
        if not path:
            return
        import asm11
        asm = asm11.Assembler()
        try:
            asm.run(open(path, encoding="utf-8").read(), path)
        except Exception as e:                  # noqa: BLE001
            messagebox.showerror("Assembler", str(e))
            return
        entry = asm.entry if asm.entry is not None else min(asm.words)

        def do(d):
            d.halt()
            d.load(asm.words)
            d.wreg(7, entry)
            d.wreg(8, 0o340)            # priority 7 until the program lowers it
        self.dbg(do, release_if_running=False)
        self.st_dbg.config(text=f"{len(asm.words)} words loaded; PC = {entry:06o}: CONT to run")

    def close(self):
        try:
            self.link.close()
        finally:
            self.root.destroy()


def main():
    ap = argparse.ArgumentParser(description="uPDP-11 virtual front panel")
    ap.add_argument("-p", "--port", help="serial port (otherwise the Xyloni is looked for)")
    o = ap.parse_args()
    port = o.port
    if not port:
        import load
        port = load.find_port()
    root = tk.Tk()
    Panel(root, Link(port))
    root.mainloop()


if __name__ == "__main__":
    main()
