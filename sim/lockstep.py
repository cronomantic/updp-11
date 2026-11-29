"""Lockstep comparison of a core trace with the ISA model.

The trace is written by tb_updp11_core.v:
  T pc r0..r6 psw   instruction (or trap sequence) retired
  R                 the interrupt request is raised
  I vec pri         the core takes an interrupt
  S key=value...    final state

The model advances guided by the trace: for each T it runs instructions up to
the next one that produces micro-ops and compares PC, R0..R6 and PSW; for each
I it checks that the interrupt is legal (priority higher than the PSW's),
takes it and compares the state after the entry (next T). Once a request (R)
has enough priority, the core must take it within at most IRQ_LATENCY
instructions. At the end the model must be in HALT with the same number of
RESETs.

Values in the messages are hexadecimal.
"""

HEX = set("0123456789abcdefABCDEF")
IRQ_LATENCY = 5


def zero_uop(ir):
    """Instructions the decoder resolves without micro-ops (they are not retired)."""
    if (ir & 0o177400) == 0o000400:                         # BR
        return True
    if ir in (0o000240, 0o000260, 0o000000, 0o000001):      # NOP, HALT, WAIT
        return True
    if (ir & 0o177700) == 0o000100:                         # JMP with known target
        return (ir & 7) == 7 and ((ir >> 3) & 7) in (1, 2, 3, 6)
    return False


def parse_trace(path):
    events, status = [], {}
    for line in open(path):
        p = line.split()
        if not p:
            continue
        if p[0] == "R":
            events.append(("R", []))
        elif p[0] in ("T", "I"):
            v = [int(x, 16) if set(x) <= HEX else -1 for x in p[1:]]
            events.append((p[0], v))
        elif p[0] == "S":
            for kv in p[1:]:
                k, _, val = kv.partition("=")
                status[k] = int(val) if val.lstrip("-").isdigit() else val
    return events, status


def h(v):
    return f"{v:04X}" if v >= 0 else "XXXX"


def fmt(pc, regs, psw):
    return f"PC={h(pc)} " + " ".join(f"R{j}={h(r)}" for j, r in enumerate(regs)) + f" PSW={h(psw)}"


def compare(cpu, trace_path, max_steps=500000, allow_running=False):
    """Returns (None, n) if everything matches, or (message, n), with n events compared.

    allow_running: the trace was cut off by time (programs that never end, such
    as the diagnostics): it is enough that what is there matches, no HALT required."""
    events, status = parse_trace(trace_path)
    steps = 0
    last_pc = None

    def is_fetch_trap(pc):
        return bool(pc & 1) or bool(cpu.nxm and cpu.nxm[0] <= pc < cpu.nxm[1])

    def advance():
        """Run up to an instruction with micro-ops. Returns its PC or an error."""
        nonlocal steps, last_pc
        while True:
            if cpu.halted:
                return None, "the model is in HALT and the core keeps retiring instructions"
            if cpu.waiting:
                return None, "the model is in WAIT and the core goes on without an interrupt"
            if steps >= max_steps:
                return None, "too many steps in the model"
            pc = cpu.r[7]
            ir = 0 if is_fetch_trap(pc) else cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
            cpu.step()
            steps += 1
            last_pc = pc
            if is_fetch_trap(pc) or not zero_uop(ir):
                return pc, None

    def check_state(i, pc_exp, v, what):
        got = (v[0], tuple(v[1:8]), v[8])
        exp = (pc_exp, tuple(cpu.r[:7]), cpu.psw)
        if got != exp:
            ir = cpu.mem[pc_exp] | (cpu.mem[(pc_exp + 1) & 0xFFFF] << 8)
            return (f"event {i} ({what}, instruction {ir:04X}h = {ir:06o}o):\n"
                    f"   expected {fmt(*exp)}\n   got      {fmt(*got)}")
        return None

    i = 0
    n = 0
    pending = False             # request raised and not taken yet
    pend_pri = 0
    late = 0                    # instructions with the request takeable
    # The request priority comes from the matching I
    while i < len(events):
        kind, v = events[i]
        if kind == "R":
            nxt = next((e for e in events[i + 1:] if e[0] == "I"), None)
            pending, late = True, 0
            pend_pri = nxt[1][1] if nxt else 0
            i += 1
            continue
        if kind == "I":
            pending = False
            vec, pri = v[0], v[1]
            prio = (cpu.psw >> 5) & 7
            if cpu.halted:
                return f"event {i}: interrupt with the model in HALT", n
            if pri <= prio:
                return (f"event {i}: interrupt of priority {pri} taken with "
                        f"PSW priority {prio}"), n
            if i + 1 >= len(events) or events[i + 1][0] != "T":
                return f"event {i}: interrupt without an entry sequence", n
            # The core may already have run instructions without micro-ops (BR,
            # NOP, WAIT...) that do not appear in the trace: the model runs them
            # until it reaches the return PC given by the core.
            ret = events[i + 1][1][0]
            while cpu.r[7] != ret and not cpu.waiting:
                pc = cpu.r[7]
                ir = 0 if is_fetch_trap(pc) else cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
                if is_fetch_trap(pc) or not zero_uop(ir) or cpu.halted or steps >= max_steps:
                    return (f"event {i}: interrupt returning to {ret:04X}, but the model "
                            f"is at {pc:04X} ({ir:06o}o)"), n
                cpu.step()
                steps += 1
            if cpu.r[7] != ret:
                return f"event {i}: interrupt returning to {ret:04X}, model in WAIT at {cpu.r[7]:04X}", n
            cpu.interrupt(vec)
            err = check_state(i + 1, ret, events[i + 1][1], f"entry to interrupt {vec:03o}")
            if err:
                return err, n
            i += 2
            n += 1
            continue
        pc, err = advance()
        if err:
            return f"event {i}: {err}", n
        err = check_state(i, pc, v, "instruction")
        if err:
            return err, n
        if pending and pend_pri > ((cpu.psw >> 5) & 7):
            late += 1
            if late > IRQ_LATENCY:
                return (f"event {i}: interrupt of priority {pend_pri} takeable for "
                        f"{late} instructions and the core does not take it"), n
        i += 1
        n += 1

    if allow_running:
        return None, n

    # The rest must be instructions without micro-ops up to HALT
    while not cpu.halted:
        if cpu.waiting:
            return "the model ends in WAIT", n
        if steps >= max_steps:
            return "the model does not reach HALT", n
        pc = cpu.r[7]
        ir = 0 if is_fetch_trap(pc) else cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
        if is_fetch_trap(pc) or not zero_uop(ir):
            return (f"the core did not retire the instruction at PC={pc:04X} ({ir:06o}o) "
                    f"({len(events)} events)"), n
        cpu.step()
        steps += 1
    if status.get("halted") != 1:
        return f"the core did not reach HALT ({status})", n
    if status.get("resets", 0) != cpu.resets:
        return f"RESET pulses: core {status.get('resets')}, model {cpu.resets}", n
    return None, n


def compare_memory(cpu, mem_path):
    words = [int(x, 16) if set(x.strip()) <= HEX else -1
             for x in open(mem_path) if x.strip() and not x.startswith(("@", "//"))]
    for a in range(0, 65536, 2):
        ref = cpu.mem[a] | (cpu.mem[a + 1] << 8)
        if words[a >> 1] != ref:
            return f"memory [{a:04X}] = {h(words[a >> 1])}, expected {ref:04X}"
    return None
