"""Comparación en lockstep de una traza del core con el modelo ISA.

La traza la escribe tb_updp11_core.v:
  T pc r0..r6 psw   instrucción (o secuencia de trap) retirada
  R                 sube la petición de interrupción
  I vec pri         el core acepta una interrupción
  S clave=valor...  estado final

El modelo avanza guiado por la traza: por cada T ejecuta instrucciones hasta
la siguiente que produce micro-ops y compara PC, R0..R6 y PSW; por cada I
comprueba que la interrupción es legal (prioridad mayor que la del PSW),
la acepta y compara el estado tras la entrada (siguiente T). Desde que una
petición (R) tiene prioridad suficiente, el core debe aceptarla en como mucho
IRQ_LATENCY instrucciones. Al final el modelo debe estar en HALT con el mismo
número de RESET.

Valores en hexadecimal en los mensajes.
"""

HEX = set("0123456789abcdefABCDEF")
IRQ_LATENCY = 5


def zero_uop(ir):
    """Instrucciones que el decodificador resuelve sin micro-ops (no se retiran)."""
    if (ir & 0o177400) == 0o000400:                         # BR
        return True
    if ir in (0o000240, 0o000260, 0o000000, 0o000001):      # NOP, HALT, WAIT
        return True
    if (ir & 0o177700) == 0o000100:                         # JMP destino conocido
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
    """Devuelve (None, n) si todo coincide, o (mensaje, n) con n eventos comparados.

    allow_running: la traza se cortó por tiempo (programas que no acaban, como
    los diagnósticos): basta con que coincida lo que hay, sin exigir HALT."""
    events, status = parse_trace(trace_path)
    steps = 0
    last_pc = None

    def is_fetch_trap(pc):
        return bool(pc & 1) or bool(cpu.nxm and cpu.nxm[0] <= pc < cpu.nxm[1])

    def advance():
        """Ejecuta hasta una instrucción con micro-ops. Devuelve su PC o un error."""
        nonlocal steps, last_pc
        while True:
            if cpu.halted:
                return None, "el modelo está en HALT y el core sigue retirando instrucciones"
            if cpu.waiting:
                return None, "el modelo está en WAIT y el core sigue sin interrupción"
            if steps >= max_steps:
                return None, "demasiados pasos en el modelo"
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
            return (f"evento {i} ({what}, instrucción {ir:04X}h = {ir:06o}o):\n"
                    f"   esperado {fmt(*exp)}\n   obtenido {fmt(*got)}")
        return None

    i = 0
    n = 0
    pending = False             # petición subida y aún no aceptada
    pend_pri = 0
    late = 0                    # instrucciones con la petición aceptable
    # La prioridad de la petición sale del I correspondiente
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
                return f"evento {i}: interrupción con el modelo en HALT", n
            if pri <= prio:
                return (f"evento {i}: interrupción de prioridad {pri} aceptada con "
                        f"PSW prioridad {prio}"), n
            if i + 1 >= len(events) or events[i + 1][0] != "T":
                return f"evento {i}: interrupción sin secuencia de entrada", n
            # El core puede haber ejecutado ya instrucciones sin micro-ops (BR,
            # NOP, WAIT...) que no salen en la traza: el modelo las ejecuta hasta
            # llegar al PC de retorno que indica el core.
            ret = events[i + 1][1][0]
            while cpu.r[7] != ret and not cpu.waiting:
                pc = cpu.r[7]
                ir = 0 if is_fetch_trap(pc) else cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
                if is_fetch_trap(pc) or not zero_uop(ir) or cpu.halted or steps >= max_steps:
                    return (f"evento {i}: interrupción con retorno a {ret:04X}, pero el modelo "
                            f"está en {pc:04X} ({ir:06o}o)"), n
                cpu.step()
                steps += 1
            if cpu.r[7] != ret:
                return f"evento {i}: interrupción con retorno a {ret:04X}, modelo en WAIT en {cpu.r[7]:04X}", n
            cpu.interrupt(vec)
            err = check_state(i + 1, ret, events[i + 1][1], f"entrada a la interrupción {vec:03o}")
            if err:
                return err, n
            i += 2
            n += 1
            continue
        pc, err = advance()
        if err:
            return f"evento {i}: {err}", n
        err = check_state(i, pc, v, "instrucción")
        if err:
            return err, n
        if pending and pend_pri > ((cpu.psw >> 5) & 7):
            late += 1
            if late > IRQ_LATENCY:
                return (f"evento {i}: interrupción de prioridad {pend_pri} aceptable desde hace "
                        f"{late} instrucciones y el core no la acepta"), n
        i += 1
        n += 1

    if allow_running:
        return None, n

    # El resto deben ser instrucciones sin micro-ops hasta HALT
    while not cpu.halted:
        if cpu.waiting:
            return "el modelo acaba en WAIT", n
        if steps >= max_steps:
            return "el modelo no llega a HALT", n
        pc = cpu.r[7]
        ir = 0 if is_fetch_trap(pc) else cpu.mem[pc] | (cpu.mem[(pc + 1) & 0xFFFF] << 8)
        if is_fetch_trap(pc) or not zero_uop(ir):
            return (f"el core no retiró la instrucción en PC={pc:04X} ({ir:06o}o) "
                    f"({len(events)} eventos)"), n
        cpu.step()
        steps += 1
    if status.get("halted") != 1:
        return f"el core no llegó a HALT ({status})", n
    if status.get("resets", 0) != cpu.resets:
        return f"pulsos de RESET: core {status.get('resets')}, modelo {cpu.resets}", n
    return None, n


def compare_memory(cpu, mem_path):
    words = [int(x, 16) if set(x.strip()) <= HEX else -1
             for x in open(mem_path) if x.strip() and not x.startswith(("@", "//"))]
    for a in range(0, 65536, 2):
        ref = cpu.mem[a] | (cpu.mem[a + 1] << 8)
        if words[a >> 1] != ref:
            return f"memoria [{a:04X}] = {h(words[a >> 1])}, esperado {ref:04X}"
    return None
