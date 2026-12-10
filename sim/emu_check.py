"""The emulator CPU (emu/src/cpu.c) in lockstep with the ISA model.

Builds emu/src/trace_main.c (emu-trace, a headless run on a flat 64 KB
memory) with the host C compiler and runs on it:
  - the random programs of core_check.py (from the same seed),
  - the directed programs (sim/tests/*.s) with the testbench devices
    (non-existent memory and the interrupt generator), EXPECT included,
  - the machine files (tools/socgen.py) read by emu/src/config.c,
  - the peripherals: sim/tests_soc/peripherals.s on sim/socs/full.toml with
    the emulator's test bench (--bench perif, the world of tb_soc_perif.v),
  - the Xyloni: the ROM boots the firmware from the emulated flash, BASIC is
    typed on the PS/2 keyboard, and SAVE/LOAD/DIR go to the flash and the SD
    card, also after restarting the emulator,
  - the classic monitor on the whole emulator (tools/emu.py, pdp11_classic),
    with the conversation of soc_check.py (polling, line clock with WAIT and
    transmit interrupts),
  - the diagnostics groups (tools/diag.py),
  - fuzz: programs from the same generator with another seed, neither
    trimmed nor protected (they run over random memory, trap, overwrite the
    vectors...), up to FUZZ_STEPS steps, with and without EIS. A fault while
    taking a trap halts the emulator; the model raises an exception there.
Each step of the trace must match the model exactly (PC, R0-R6, PSW); the
interrupts are taken where the emulator took them. At the end the same HALT,
the same RESET count and the same memory.

Without a host C compiler the test is skipped (prints "SKIP emu").
Usage: python sim/emu_check.py [build directory]
"""
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402

EMU = os.path.join(ROOT, "emu")
TRACE_SRC = [os.path.join(EMU, "src", f) for f in ("cpu.c", "trace_main.c")]
CFG_SRC = [os.path.join(EMU, "src", "config.c"), os.path.join(EMU, "test", "cfg_dump.c")]
MSYS_GCC = r"C:\msys64\ucrt64\bin\gcc.exe"
FUZZ_PROGS = 200
FUZZ_STEPS = 3000
FUZZ_K0 = 100000                        # program numbers of the fuzz set


def compiler():
    """Host C compiler: $CC, MSYS2 ucrt64 gcc, or gcc/cc/clang in the PATH."""
    for c in (os.environ.get("CC"), MSYS_GCC if os.path.isfile(MSYS_GCC) else None,
              shutil.which("gcc"), shutil.which("cc"), shutil.which("clang")):
        if c:
            return c
    return None


def build(d, name, src):
    """Compiles a host program into d; returns its path, or None without a compiler."""
    cc = compiler()
    if cc is None:
        return None
    os.makedirs(d, exist_ok=True)
    exe = os.path.join(d, name + (".exe" if os.name == "nt" else ""))
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(cc) + os.pathsep + env.get("PATH", "")
    r = subprocess.run([cc, "-O2", "-std=c11", "-D_DEFAULT_SOURCE", "-Wall", "-Wextra", "-Werror",
                        "-I", os.path.join(EMU, "src"), "-o", exe] + src,
                       capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise RuntimeError(f"{name} does not build:\n" + r.stdout + r.stderr)
    return exe


def write_prog(d, name, mem, regs, psw):
    hexp = os.path.join(d, name + ".hex")
    with open(hexp, "w") as f:
        f.write("".join(f"{mem[a] | (mem[a + 1] << 8):04x}\n" for a in range(0, 65536, 2)))
    initp = os.path.join(d, name + ".init")
    with open(initp, "w") as f:
        f.write(" ".join(f"{v:04x}" for v in list(regs) + [psw]) + "\n")
    return hexp, initp


def fmt(pc, regs, psw):
    return f"PC={pc:04X} " + " ".join(f"R{j}={r:04X}" for j, r in enumerate(regs)) + f" PSW={psw:04X}"


def compare(cpu, trace, mem_out):
    """Strict lockstep; returns None or an error message."""
    lines = open(trace).read().split("\n")
    pend = None                         # (vec, pri) of the last I
    status = {}
    for i, line in enumerate(lines):
        p = line.split()
        if not p:
            continue
        if p[0] == "S":
            status = dict(kv.split("=") for kv in p[1:])
            continue
        if p[0] == "I":
            pend = (int(p[1], 16), int(p[2], 16))
            continue
        v = [int(x, 16) for x in p[1:]]
        pc = v[0]
        if cpu.r[7] != pc:
            return f"line {i + 1}: the emulator is at {pc:04X}, the model at {cpu.r[7]:04X}"
        if pend:
            vec, pri = pend
            pend = None
            prio = (cpu.psw >> 5) & 7
            if pri <= prio:
                return f"line {i}: interrupt of priority {pri} with PSW priority {prio}"
            cpu.interrupt(vec)
            what = f"entry to interrupt {vec:03o}"
        else:
            if cpu.halted or cpu.waiting:
                return f"line {i + 1}: the model is in {'HALT' if cpu.halted else 'WAIT'}"
            ir = cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
            try:
                cpu.step()
            except (pdp11_isa.OddAddress, pdp11_isa.NXM):
                # double fault: the emulator must stop here
                rest = [x for x in lines[i + 1:] if x.startswith(("T", "I"))]
                if rest or not any(x.startswith("S halted=1") for x in lines[i + 1:]):
                    return f"line {i + 1}: double fault in the model, the emulator goes on"
                return None
            what = f"instruction {ir:06o}o ({ir:04X}h)"
        exp = (tuple(cpu.r[:7]), cpu.psw)
        got = (tuple(v[1:8]), v[8])
        if got != exp:
            return (f"line {i + 1} ({what} at {pc:04X}):\n"
                    f"   model    {fmt(pc, *exp)}\n   emulator {fmt(pc, *got)}")
    if int(status.get("halted", 0)) != int(cpu.halted):
        return f"HALT: emulator {status.get('halted')}, model {int(cpu.halted)}"
    if int(status.get("waiting", 0)) != int(cpu.waiting):
        return f"WAIT: emulator {status.get('waiting')}, model {int(cpu.waiting)}"
    if int(status.get("resets", 0)) != cpu.resets:
        return f"RESET: emulator {status.get('resets')}, model {cpu.resets}"
    words = [int(x, 16) for x in open(mem_out).read().split()]
    for a in range(0, 65536, 2):
        ref = cpu.mem[a] | (cpu.mem[a + 1] << 8)
        if words[a >> 1] != ref:
            return f"memory [{a:04X}] = {words[a >> 1]:04X}, expected {ref:04X}"
    return None


def run_one(exe, d, name, mem, regs, psw, start, cpu, args=()):
    hexp, initp = write_prog(d, name, mem, regs, psw)
    trace = os.path.join(d, name + ".trace")
    mem_out = os.path.join(d, name + ".mem")
    r = subprocess.run([exe, "--start", f"{start:o}"] + list(args) + [hexp, initp, trace, mem_out],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return f"emu-trace failed: {r.stderr.strip()}", 0
    cpu.mem[:] = mem
    cpu.r[:7] = regs
    cpu.r[7] = start
    cpu.psw = psw
    msg = compare(cpu, trace, mem_out)
    steps = sum(1 for line in open(trace) if line.startswith("T"))
    return msg, steps


def set_core(exe, d):
    import core_check
    bad = steps = 0
    for k in range(core_check.N_PROGS):
        mem, regs, psw, _, _ = core_check.prepare(k)
        cpu = pdp11_isa.CPU(odd_trap=True)
        msg, n = run_one(exe, d, f"core_{k}", mem, regs, psw, core_check.RESET_PC, cpu)
        steps += n
        if msg:
            bad += 1
            if bad <= 5:
                print(f"ERROR core program {k}: {msg}")
    print(f"{'ok' if not bad else 'FAIL'}  core: {core_check.N_PROGS} random programs, "
          f"{steps} steps" + (f", {bad} wrong" if bad else ""))
    return bad == 0


def set_fuzz(exe, d, eis):
    import core_check
    bad = steps = 0
    tag = "fuzz" if eis else "fuzz_noeis"
    for k in range(FUZZ_PROGS):
        mem, regs, psw = core_check.build(FUZZ_K0 + k)
        cpu = pdp11_isa.CPU(odd_trap=True, eis=eis)
        args = ["--max", str(FUZZ_STEPS)] + ([] if eis else ["--noeis"])
        msg, n = run_one(exe, d, f"{tag}_{k}", mem, regs, psw, core_check.RESET_PC, cpu, args)
        steps += n
        if msg:
            bad += 1
            if bad <= 5:
                print(f"ERROR {tag} program {k}: {msg}")
    print(f"{'ok' if not bad else 'FAIL'}  {tag}: {FUZZ_PROGS} programs, {steps} steps"
          + (f", {bad} wrong" if bad else ""))
    return bad == 0


def set_directed(exe, d):
    import directed_check
    bad = steps = 0
    tests = directed_check.tests()
    for path in tests:
        name = os.path.basename(path)
        mem, expects = directed_check.load(path)
        cpu = directed_check.model(mem)
        msg, n = run_one(exe, d, "dir_" + name[:-2], mem, [0] * 7, 0, directed_check.START, cpu,
                         ["--devices"])
        steps += n
        if msg is None:
            for label, addr, value in expects:
                got = cpu.mem[addr] | (cpu.mem[addr + 1] << 8)
                if got != value:
                    msg = f"EXPECT {label} ({addr:04X}): {got:04X}, expected {value:04X}"
                    break
        if msg:
            bad += 1
            print(f"ERROR {name}: {msg}")
    print(f"{'ok' if not bad else 'FAIL'}  directed: {len(tests)} programs, {steps} steps")
    return bad == 0


def set_diag(exe, d):
    import diag
    import diag_check
    bad = steps = 0
    for name in diag.GROUPS:
        mem, _ = diag_check.image(name)
        cpu = pdp11_isa.CPU(psw_mmio=True, odd_trap=True, nxm=diag.NXM, eis=True)
        regs = [0] * 6 + [0o3000]
        msg, n = run_one(exe, d, "diag_" + name, mem, regs, 0o340, diag_check.START, cpu,
                         ["--nxm", f"{diag.NXM[0]:o}", f"{diag.NXM[1]:o}"])
        steps += n
        if msg is None and cpu.r[0] != 0:
            msg = f"case {cpu.r[0]} fails"
        if msg:
            bad += 1
            print(f"ERROR diag {name}: {msg}")
    print(f"{'ok' if not bad else 'FAIL'}  diag: {len(diag.GROUPS)} groups, {steps} steps")
    return bad == 0


# ---------------------------------------------------------------- machine files
DUMP_KEYS = ("clock_hz", "eis", "reset_pc", "sram", "ram_kb", "cache_kb", "sram_top", "sqi_half",
             "mapping", "base", "kb", "par", "sr0", "vector", "priority", "irq", "tx_vector",
             "tx_irq", "baud", "debugger", "hz", "bits", "cs", "screen")


def expected_dump(s):
    """What cfg_dump must print for the socgen.Soc s."""
    import socgen

    def line(tp, name, attach=None, **kv):
        t = f"{tp} {name}" + "".join(f" {k}={int(kv[k])}" for k in DUMP_KEYS if k in kv)
        return t + (" attach=" + ",".join(attach) if attach else "")

    L = [line("soc", s.module, clock_hz=s.clk_hz),
         line("cpu", "cpu", eis=s.eis, reset_pc=s.reset_pc),
         line("memory", "ram", sram=s.sram, ram_kb=s.ram_kb, cache_kb=s.cache_kb,
              sram_top=s.sram_top, sqi_half=s.sqi_half, mapping=s.mapping),
         line("rom", "rom", base=s.rom_base, kb=s.rom_kb)]
    if s.emu_fw:
        L.append(line("firmware", "fw"))
    if s.mapping:
        L.append(line("map", "map", par=socgen.MAP_PAR, sr0=socgen.MAP_SR0))
    c = s.con
    L.append(line("dl11", c.name, base=c.base, vector=c.irqs[0][2], priority=c.irqs[0][3], irq=0,
                  tx_vector=c.irqs[1][2], tx_irq=1, baud=s.baud, debugger=s.dbg))
    for d in s.devs:
        kv = {"base": d.base}
        if d.irqs:
            i = d.irqs[0]
            kv.update(vector=i[2], priority=i[3], irq=int(i[1].split("[")[1][:-1]))
        if d.kind == "kw11l":
            kv["hz"] = d.d.get("hz", 50)
        elif d.kind == "gpio":
            kv["bits"] = d.width()
        elif d.kind == "spi":
            kv["cs"] = d.ncs()
        elif d.kind == "vga":
            kv["screen"] = d.screen
        L.append(line(d.kind, d.name, s.emu_attach.get(d.name), **kv))
    return L


BAD_FILES = [
    ("soc x\nfoo y\n", ":2: unknown type 'foo'"),
    ("soc x\ncpu\n", ":2: '<type> <name> key=value...' expected"),
    ("soc x\ncpu cpu eis\n", ":2: bad 'key=value': eis"),
    ("soc x\ncpu cpu a=1 a=2\n", ":2: 'a' twice"),
    ("soc x\ngpio g base=1\ngpio g base=2\n", ":3: duplicate name 'g'"),
    ("soc x\ncpu cpu\nrom rom\n", "soc, cpu, memory and rom are required"),
]


def set_config(d):
    """The machine files of socs/*.toml and sim/socs/*.toml through config.c."""
    import glob
    import socgen
    exe = build(d, "cfg_dump", CFG_SRC)
    bad = n = 0
    tomls = sorted(glob.glob(os.path.join(ROOT, "socs", "*.toml")) +
                   glob.glob(os.path.join(ROOT, "sim", "socs", "*.toml")))
    for t in tomls:
        s = socgen.Soc(t)
        path = os.path.join(d, os.path.basename(t)[:-5] + ".emu")
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(socgen.gen_emu(s))
        got = subprocess.run([exe, path], capture_output=True, text=True).stdout.splitlines()
        exp = expected_dump(s)
        n += 1
        if got != exp:
            bad += 1
            diff = next((f"{g!r} != {e!r}" for g, e in zip(got + [""] * 99, exp + [""] * 99)
                         if g != e), "")
            print(f"ERROR {os.path.relpath(t, ROOT)}: {diff}")
    for k, (text, msg) in enumerate(BAD_FILES):
        path = os.path.join(d, f"bad_{k}.emu")
        with open(path, "w") as f:
            f.write(text)
        got = subprocess.run([exe, path], capture_output=True, text=True).stdout
        n += 1
        if not got.startswith("ERROR") or msg not in got:
            bad += 1
            print(f"ERROR bad file {k}: {got.strip()!r}, expected {msg!r}")
    print(f"{'ok' if not bad else 'FAIL'}  config: {len(tomls)} machines and "
          f"{len(BAD_FILES)} bad files")
    return bad == 0


def emulator(d):
    """The whole emulator, without SDL (headless), built into d."""
    import emu
    return emu.build(quiet=True, exe=os.path.join(d, "updp11emu" + (".exe" if os.name == "nt" else "")),
                     sdl=False)


def set_dis(d):
    """The disassembler (emu/src/dis.c): every opcode, with extension words,
    and random memory, assembled back with asm11 must give the same words."""
    import random
    from asm11 import Assembler, AsmError
    exe = build(d, "dis_dump", [os.path.join(EMU, "src", "dis.c"),
                                os.path.join(EMU, "test", "dis_dump.c")])
    hp = os.path.join(d, "dis_mem.hex")
    rnd = random.Random(5)
    bad = total = 0
    chunks = [(k, min(k + 8000, 65536)) for k in range(0, 65536, 8000)]
    for lo, hi in chunks + [(None, None)]:
        if lo is None:                      # random memory, disassembled in sequence
            mem = [rnd.randrange(65536) for _ in range(32768)]
            args = ["1000", "160000"]
        else:                               # opcodes lo..hi-1, 3 words apart
            mem = [0] * 32768
            for i, ir in enumerate(range(lo, hi)):
                a = 0o1000 // 2 + 3 * i
                mem[a:a + 3] = [ir, rnd.randrange(65536), rnd.randrange(65536)]
            args = ["1000", f"{0o1000 + 6 * (hi - lo):o}", "6"]
        with open(hp, "w") as f:
            f.write("".join(f"{w:04x}\n" for w in mem))
        out = subprocess.run([exe, hp] + args, capture_output=True, text=True).stdout.splitlines()
        src, exp = [], {}
        for line in out:
            a, k, text = line.split(" ", 2)
            a, k = int(a, 8), int(k)
            src.append(f". = {a:o}\n        {text}")
            for i in range(k):
                exp[a + 2 * i] = mem[(a >> 1) + i]
        total += len(out)
        try:
            got, _ = Assembler().run("\n".join(src) + "\n")
        except AsmError as e:
            print(f"ERROR dis: asm11 does not take it: {e}")
            return False
        for a in sorted(exp):
            if got.get(a) != exp[a]:
                bad += 1
                if bad <= 5:
                    line = next(x for x in out if int(x.split()[0], 8) <= a <= int(x.split()[0], 8) + 4)
                    print(f"ERROR dis: [{a:06o}] {exp[a]:06o} -> {line!r} -> {got.get(a, 0):06o}")
    print(f"{'ok' if not bad else 'FAIL'}  dis: every opcode and random memory, {total} "
          f"instructions assembled back with asm11")
    return bad == 0


def set_debugger(d):
    """The debugger console (emu/src/debug.c) on pdp11_classic, with a script
    on stdin: breakpoint on a symbol of the ROM, deposit and disassemble a
    program, watchpoint, HALT, registers, trace and profiler."""
    import emu
    exe = emulator(d)
    path = emu.machine_path("pdp11_classic")
    bd = os.path.join(d, "pdp11_classic")
    args = emu.prepare(path, bd)
    puts = next(int(v, 8) for n, v in (x.split() for x in open(os.path.join(bd, "rom.sym")))
                if n == "PUTS")
    tr = os.path.join(d, "dbg_trace.txt")
    script = "\n".join([
        "bp puts", "run", "bp del puts",
        "dep 1000 12737 123 2000 0",            # mov #123, @#2000 / halt
        "dis 1000 2", "wp 2000 w", "go 1000",
        "mem 2000 1", "wp clear", "run",
        f"set r0 5", "regs",
        f"trace on {tr}", "prof on", "go 1000", "trace off", "prof show 3",
        "bogus", "quit", ""])
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--debug", "--seconds", "5", path],
                       input=script, capture_output=True, text=True)
    out = r.stdout
    expect = [f"[breakpoint at {puts:06o} PUTS]",
              "001000 (0200) 012737 000123 002000  mov #123, @#2000",
              "001006 (0206) 000000                halt",
              "[watchpoint: write to 002000 (0400)]",
              "002000 (0400):  000123 (0053)",
              "[HALT at 001010 (0208)]",
              "R0=000005 (0005)",
              "By address:",
              "?bogus: unknown command (help)"]
    pos = 0
    for e in expect:
        k = out.find(e, pos)
        if k < 0:
            print(f"ERROR debugger: missing {e!r}\n---- output ----\n{out[-2500:]}{r.stderr}")
            return False
        pos = k + len(e)
    trace = open(tr).read().splitlines() if os.path.isfile(tr) else []
    if len(trace) != 2 or not trace[0].startswith("001000 mov #123, @#2000"):
        print(f"ERROR debugger: trace {trace!r}")
        return False
    print("ok  debugger: breakpoint, deposit, dis, watchpoint, HALT, set, trace, profiler")
    return True


def set_perif(d):
    import socgen
    from asm11 import Assembler
    soc = os.path.join(ROOT, "sim", "socs", "full.toml")
    if socgen.main([soc]) != 0:
        print("ERROR perif: socgen")
        return False
    s = socgen.Soc(soc)
    src = os.path.join(ROOT, "sim", "tests_soc", "peripherals.s")
    img, _ = Assembler([os.path.dirname(s.outputs()["asm11"])]).run(
        open(src, encoding="utf-8").read(), src)
    rom = bytearray(s.rom_kb * 1024)
    for a, w in img.items():
        rom[a - s.rom_base] = w & 0xFF
        rom[a - s.rom_base + 1] = w >> 8
    rp = os.path.join(d, "perif_rom.bin")
    with open(rp, "wb") as f:
        f.write(rom)
    r = subprocess.run([emulator(d), "--rom", rp, "--bench", "perif", "--headless", "--fast",
                        "--seconds", "2", s.outputs()["emu"]],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode != 0 or r.stdout.strip() != "ok" or "[bench: ok]" not in r.stderr:
        print(f"ERROR perif: {r.stdout.strip()!r} {r.stderr.strip()!r}")
        return False
    print("ok  perif: sim/tests_soc/peripherals.s with the test bench")
    return True


BASIC_SESSIONS = [
    ('10 PRINT "HELLO";2+3*4\nRUN\nSAVE "PROG"\nSAVE "SD:OTHER"\nNEW\nDIR\nDIR "SD:"\n',
     ["HELLO 14", '"PROG"              23', "207 SLOTS FREE", '"OTHER"             23',
      "127 SLOTS FREE"]),
    # after restarting the emulator: the images keep the files
    ('LOAD "PROG"\nLIST\nLOAD "SD:OTHER"\nRUN\nKILL "PROG"\nDIR\n',
     ['10 PRINT "HELLO";2+3*4', "HELLO 14", "208 SLOTS FREE"]),
]


def set_basic(d):
    import emu
    exe = emulator(d)
    path = emu.machine_path("xyloni")
    bd = os.path.join(d, "xyloni")
    for f in ("flash.img", "sd.img"):
        if os.path.isfile(os.path.join(bd, f)):
            os.remove(os.path.join(bd, f))
    args = emu.prepare(path, bd)
    for k, (keys, expect) in enumerate(BASIC_SESSIONS):
        r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "8", "--screen",
                                           "--ps2", emu.keys_to_ps2(keys), path],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        lines = [x.rstrip() for x in r.stdout.splitlines()]
        pos = 0
        for e in expect:
            k2 = next((i for i in range(pos, len(lines)) if lines[i] == e), None)
            if k2 is None:
                print(f"ERROR basic session {k}: missing {e!r}\n---- screen ----\n"
                      + "\n".join(lines) + r.stderr)
                return False
            pos = k2 + 1
    print(f"ok  basic: the Xyloni firmware, {len(BASIC_SESSIONS)} sessions (flash and SD)")
    return True


def set_sdcard(d):
    """tools/sdcard.py and the firmware share the card: a program put from the
    PC (with Spanish letters) is loaded and run by the BASIC, which saves
    another one that the tool gets back as it was typed."""
    import emu
    import sdcard
    exe = emulator(d)
    sd = os.path.join(d, "sdcard")
    os.makedirs(sd, exist_ok=True)
    img, src, dst = (os.path.join(sd, f) for f in ("card.img", "hola.bas", "otro.bas"))
    for f in (img, dst):
        if os.path.exists(f):
            os.remove(f)
    with open(src, "w", encoding="utf-8", newline="") as f:
        f.write('10 PRINT "AÑO";6*7\r\n20 PRINT "FIN"\r\n')
    if sdcard.main(["create", img, "8"]) or sdcard.main([img, "put", src]):
        print("ERROR sdcard: create / put")
        return False
    path = emu.machine_path("xyloni")
    args = emu.prepare(path, os.path.join(d, "xyloni_sd"), sd=False)
    keys = 'LOAD "SD:HOLA"\nRUN\n30 PRINT "OK"\nSAVE "SD:OTRO"\n'
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "8", "--screen", "--sd", img,
                                       "--ps2", emu.keys_to_ps2(keys), path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    lines = [x.rstrip() for x in r.stdout.splitlines()]
    if "A.O 42" not in lines:                       # (--screen shows Ñ as '.')
        print("ERROR sdcard: the BASIC does not run the program put from the PC\n" + "\n".join(lines))
        return False
    if sdcard.main([img, "get", "OTRO", dst]):
        print("ERROR sdcard: get")
        return False
    got = open(dst, encoding="utf-8").read()
    want = '10 PRINT "AÑO";6*7\n20 PRINT "FIN"\n30 PRINT "OK"\n'
    if got != want:
        print(f"ERROR sdcard: got back {got!r}, expected {want!r}")
        return False
    print("ok  sdcard: tools/sdcard.py <-> the firmware on the same card (put, LOAD, SAVE, get)")
    return sdcard_safety(sd)


class FakeServe:
    """SERVE in Python on a card image, as tools/sdcard.py sees the serial port: it
    keeps what the PC sends and what the board should answer. speeds: the SPEED
    codes the board has (bit n: code n; the Xyloni only 0)."""

    def __init__(self, img, speeds=1):
        import sdcard
        self.crc = sdcard.serve_crc
        self.img = bytearray(img)
        self.speeds = speeds
        self.sent, self.ans, self.rx = bytearray(), bytearray(), bytearray()

    def reset_input_buffer(self):
        self.rx.clear()

    def write(self, pkt):
        self.sent += pkt
        c, blk, data = chr(pkt[0]), int.from_bytes(pkt[1:3], "little"), pkt[3:-2]
        body, st = b"", 0
        if c == "I":
            body = b"uP\x02"
        elif c == "B":
            st = 0 if blk <= 2 and (self.speeds >> blk) & 1 else 3
        elif c == "R":
            body = bytes(self.img[blk * 512:blk * 512 + 512])
        elif c == "W":
            self.img[blk * 512:blk * 512 + 512] = data
        a = bytes([st]) + body
        a += self.crc(a).to_bytes(2, "little")
        self.ans += a
        self.rx += a

    def read(self, n):
        r = bytes(self.rx[:n])
        del self.rx[:n]
        return r

    def close(self):
        pass


def set_serve(d):
    """SERVE: tools/sdcard.py puts a program on a card through a model of SERVE (and
    QUITs); the same bytes go to the firmware's SERVE in the emulator, on the console,
    which must answer the same and leave the card the same. On the Xyloni (no faster
    speeds: SPEED answers 3) and on the Tang Nano 20K (the line goes to 921600)."""
    for machine, speeds in (("xyloni", 1), ("tang20k", 7)):
        if not serve_on(d, machine, speeds):
            return False
    return True


def serve_on(d, machine, speeds):
    import emu
    import sdcard
    exe = emulator(d)
    sd = os.path.join(d, "serve_" + machine)
    os.makedirs(sd, exist_ok=True)
    img, inp, out = (os.path.join(sd, f) for f in ("card.img", "in.bin", "out.bin"))
    if os.path.exists(img):
        os.remove(img)
    src = os.path.join(sd, "hola.bas")
    with open(src, "w", encoding="utf-8", newline="") as f:
        f.write('10 PRINT "HOLA"\n')
    if sdcard.main(["create", img, "8"]) or sdcard.main([img, "put", src]):
        print("ERROR serve: create / put")
        return False
    fake = FakeServe(open(img, "rb").read(), speeds)
    t = sdcard.SerialTarget("model", ser=fake)
    if t.code != (2 if speeds == 7 else 0):
        print(f"ERROR serve ({machine}): the speed agreed is {t.code}")
        return False
    s = sdcard.Store(t, sdcard.CARD, quick=True)
    s.save("SRV", sdcard.to_console("10 PRINT 6*7\n20 PRINT \"SERVED\"\n"))
    t.cmd("Q")
    with open(inp, "wb") as f:
        f.write(b"\0" + fake.sent)         # (the first byte waits in the UART: SERVE drops it)
    path = emu.machine_path(machine)
    args = emu.prepare(path, os.path.join(d, machine + "_serve"), sd=False)
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "14", "--screen",
                                       "--sd", img, "--serial-in", inp, "--serial-out", out,
                                       "--ps2", emu.keys_to_ps2("SERVE\n"), path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    lines = [x.rstrip() for x in r.stdout.splitlines()]
    got = open(out, "rb").read() if os.path.exists(out) else b""
    if got != bytes(fake.ans):
        k = next((i for i in range(min(len(got), len(fake.ans))) if got[i] != fake.ans[i]),
                 min(len(got), len(fake.ans)))
        print(f"ERROR serve ({machine}): the answers differ from byte {k} ({len(got)} bytes, "
              f"{len(fake.ans)} expected)\n" + "\n".join(lines))
        return False
    if open(img, "rb").read() != bytes(fake.img):
        print(f"ERROR serve ({machine}): the card is not as the model left it")
        return False
    if "SERVER DONE" not in lines:
        print(f"ERROR serve ({machine}): SERVE does not end with QUIT\n" + "\n".join(lines))
        return False
    print(f"ok  serve ({machine}): tools/sdcard.py put through SERVE ({len(fake.sent)} bytes "
          f"sent, {len(got)} answered, speed {sdcard.SERVE_SPEEDS[2 if speeds == 7 else 0]})")
    return True


def set_tcp(d):
    """--tcp: the emulated Xyloni runs SERVE with its console on a TCP port, and
    tools/sdcard.py serial:socket://... puts a program and gets it back, then QUIT."""
    import socket
    import time
    import emu
    import sdcard
    exe = emulator(d)
    sd = os.path.join(d, "tcp")
    os.makedirs(sd, exist_ok=True)
    img, src, dst = (os.path.join(sd, f) for f in ("card.img", "prog.bas", "back.bas"))
    for f in (img, dst):
        if os.path.exists(f):
            os.remove(f)
    text = '10 PRINT "BY TCP"\n20 PRINT 6*7\n'
    with open(src, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    if sdcard.main(["create", img, "8"]):
        print("ERROR tcp: create")
        return False
    s = socket.socket()                     # a free port
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    path = emu.machine_path("xyloni")
    args = emu.prepare(path, os.path.join(d, "xyloni_tcp"), sd=False)
    p = subprocess.Popen([exe] + args + ["--headless", "--seconds", "60", "--sd", img,
                                         "--tcp", str(port), "--ps2", emu.keys_to_ps2("SERVE\n"),
                                         path],
                         stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    url = f"serial:socket://localhost:{port}"
    try:
        time.sleep(4)                       # (the boot, and SERVE typed)
        ok = (sdcard.main([url, "put", src, "PROG"]) == 0 and
              sdcard.main([url, "get", "PROG", dst]) == 0 and
              sdcard.main([url, "quit"]) == 0)
    finally:
        p.kill()
        err = p.communicate()[1]
    if not ok:
        print("ERROR tcp: sdcard.py through --tcp failed\n" + err)
        return False
    got = open(dst, encoding="utf-8").read()
    if got != text:
        print(f"ERROR tcp: got back {got!r}, expected {text!r}")
        return False
    print(f"ok  tcp: tools/sdcard.py put, get and quit through --tcp (port {port}) and SERVE")
    return True


def sdcard_safety(sd):
    """tools/sdcard.py writes only on a card of ours: one with a program, or with every
    header empty. A foreign card (data in a header, no program) needs --force; a card
    the firmware saved to without formatting (programs, and old data elsewhere) does not."""
    import sdcard
    img, src = os.path.join(sd, "foreign.img"), os.path.join(sd, "hola.bas")
    if os.path.exists(img):
        os.remove(img)
    sdcard.main(["create", img, "8"])
    with open(img, "r+b") as f:                     # old data (a FAT...) in slot 5
        f.seek(5 * sdcard.SLOT)
        f.write(bytes([0xEB, 0x58, 0x90]) + b"MSDOS5.0")
    steps = (([img, "put", src, "A"], 1, "a foreign card"),
             ([img, "put", src, "A", "--force"], 0, "--force"),
             ([img, "put", src, "B"], 0, "a card with a program and old data"),
             ([img, "dir"], 0, "dir"))
    for argv, want, what in steps:
        got = sdcard.main(argv)
        if bool(got) != bool(want):
            print(f"ERROR sdcard: {what}: returned {got}, expected {want}")
            return False
    print("ok  sdcard: writes only on a card of ours (a foreign one needs --force)")
    return True


def set_boot(d):
    """BOOT: a program called BOOT on the card runs at power-up; Esc skips it."""
    import emu
    import sdcard
    exe = emulator(d)
    bd = os.path.join(d, "boot")
    os.makedirs(bd, exist_ok=True)
    img, src = os.path.join(bd, "card.img"), os.path.join(bd, "boot.bas")
    if os.path.exists(img):
        os.remove(img)
    with open(src, "w", encoding="utf-8") as f:
        f.write('10 PRINT "BOOTED";6*7\n')
    if sdcard.main(["create", img, "8"]) or sdcard.main([img, "put", src, "BOOT"]):
        print("ERROR boot: create / put")
        return False
    path = emu.machine_path("xyloni")
    args = emu.prepare(path, os.path.join(d, "xyloni_boot"), sd=False)
    out = []
    for extra in ([], ["--ps2", "76 F0 76 P 76 F0 76 P 76 F0 76"]):    # Esc, again and again
        r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", "3", "--screen",
                                           "--sd", img] + extra + [path],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        out.append([x.rstrip() for x in r.stdout.splitlines()])
    if "BOOTED 42" not in out[0] or "BOOTED 42" in out[1] or "READY." not in out[1]:
        print("ERROR boot:\n" + "\n".join(out[0]) + "\n----\n" + "\n".join(out[1]))
        return False
    print("ok  boot: BOOT on the card runs at power-up; Esc skips it")
    return True


def set_romcopy(d):
    """The boot image through the ROM: PRINT and a concatenation work (the code at
    017760-017777 survives the copy), with the ROM and with one whose stack while
    booting is the monitor's, 020000, as before 2026-12-04 (start.s puts back what
    it wrote over)."""
    import emu
    import asm11
    exe = emulator(d)
    path = emu.machine_path("xyloni")
    rd = os.path.join(d, "romcopy")
    args = emu.prepare(path, rd, sd=False)
    src = os.path.join(ROOT, "sw", "monitor", "xyloni.s")
    text = open(src, encoding="utf-8").read().replace("mov #BSTK, sp", "mov #MSTK, sp")
    words, _ = asm11.Assembler([os.path.join(ROOT, "sw", "socs", "xyloni")]).run(text, src)
    rom = bytearray(1024)
    for a, w in words.items():
        rom[a - 0o174000] = w & 0xFF
        rom[a - 0o174000 + 1] = w >> 8
    old = os.path.join(rd, "old_rom.bin")
    with open(old, "wb") as f:
        f.write(rom)
    keys = emu.keys_to_ps2('PRINT 1+2\nA$="AB":B$="CD":PRINT A$+B$;LEN(A$+B$)\n')
    for which, extra in (("the ROM", []), ("a ROM with its stack at 020000", ["--rom", old])):
        r = subprocess.run([exe] + args + extra + ["--headless", "--fast", "--seconds", "3", "--screen",
                                                   "--ps2", keys, path],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        lines = [x.strip() for x in r.stdout.splitlines()]
        if "3" not in lines or "ABCD 4" not in lines:
            print(f"ERROR romcopy ({which}):\n" + "\n".join(lines[:10]))
            return False
    print("ok  romcopy: the boot image through the ROM, also one with its stack at 020000")
    return True


def set_monitor(d):
    import emu
    import soc_check
    exe = emulator(d)
    path = emu.machine_path(os.path.join(ROOT, "emu", "socs", "pdp11_classic.emu"))
    args = emu.prepare(path, os.path.join(d, "pdp11_classic"))
    cmds, expect = soc_check.plan()
    inp = os.path.join(d, "monitor_input.txt")
    with open(inp, "w", newline="\n") as f:
        f.write("\n".join(cmds) + "\n")
    r = subprocess.run([exe] + args + ["--fast", "--seconds", "1", "--input", inp, path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    out, pos = r.stdout, 0
    for e in expect:
        k = out.find(e, pos)
        if k < 0:
            print(f"ERROR monitor: missing {e!r}\n---- console ----\n{out[-1500:]}{r.stderr}")
            return False
        pos = k + len(e)
    print(f"ok  monitor: {len(cmds)} commands on pdp11_classic, {len(expect)} answers")
    return True


def set_mapping(d):
    """sim/tests_soc/mapping.s (the ROM of sim/socs/mapping.toml) must say "ok"."""
    import emu
    import socgen
    soc = os.path.join(ROOT, "sim", "socs", "mapping.toml")
    s = socgen.Soc(soc)
    path = s.outputs()["emu"]
    if socgen.main([soc]) != 0:                 # the symbols for the ROM, and the .emu
        print("ERROR mapping: socgen")
        return False
    exe = emulator(d)
    args = emu.prepare(path, os.path.join(d, "mapping"))
    r = subprocess.run([exe] + args + ["--fast", "--seconds", "1", path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.stdout.strip() != "ok" or "HALT" not in r.stderr:
        print(f"ERROR mapping: {r.stdout.strip()!r} {r.stderr.strip()!r}")
        return False
    print("ok  mapping: sim/tests_soc/mapping.s")
    return True


def check(d):
    exe = build(d, "emu-trace", TRACE_SRC)
    if exe is None:
        print("SKIP emu: no host C compiler")
        return None
    ok = all([set_config(d), set_dis(d), set_debugger(d), set_monitor(d), set_mapping(d),
              set_sdcard(d), set_serve(d), set_tcp(d), set_boot(d), set_romcopy(d), set_perif(d), set_basic(d),
              set_directed(exe, d),
              set_diag(exe, d), set_core(exe, d), set_fuzz(exe, d, True), set_fuzz(exe, d, False)])
    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    d = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "build", "emu")
    r = check(d)
    sys.exit(0 if r or r is None else 1)
