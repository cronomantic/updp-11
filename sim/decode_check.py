"""Verificación semántica del decodificador.

1. gen(): genera instrucciones aleatorias con un estado inicial aleatorio y
   escribe las palabras de cada instrucción para el testbench.
2. El testbench (tb_updp11_decode.v) pasa cada instrucción por updp11_decode y
   vuelca las micro-ops emitidas.
3. check(): ejecuta esas micro-ops con uop_interp y la instrucción con el
   modelo ISA, y compara registros, PC, PSW, memoria y HALT/WAIT.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
import pdp11_isa  # noqa: E402
import uop_interp  # noqa: E402

N_CASES = 20000
EIS = True          # False: core sin EIS (HAS_EIS = 0): MUL, DIV, ASH, ASHC reservadas
SEED = 1234


def rand_operand(rnd):
    m = rnd.randrange(8)
    r = rnd.choice([0, 1, 2, 3, 4, 5, 6, 7, 7, 6])
    if r == 7 and m in (4, 5):          # modos reservados: pocos
        if rnd.random() < 0.7:
            m = rnd.choice([0, 1, 2, 3, 6, 7])
    return (m << 3) | r


def rand_instr(rnd):
    k = rnd.random()
    if k < 0.32:      # doble operando
        op = rnd.choice([1, 2, 3, 4, 5, 6])
        return ((rnd.randrange(2) << 15) | (op << 12) |
                (rand_operand(rnd) << 6) | rand_operand(rnd))
    if k < 0.52:      # un operando (palabra y byte), SWAB, SXT
        op6 = rnd.choice(list(range(0o50, 0o64)) + [0o03, 0o67])
        b15 = 0 if op6 in (0o03, 0o67) else rnd.randrange(2)
        return (b15 << 15) | (op6 << 6) | rand_operand(rnd)
    if k < 0.55:      # XOR
        return 0o074000 | (rnd.randrange(8) << 6) | rand_operand(rnd)
    if k < 0.60:      # JMP
        return 0o000100 | rand_operand(rnd)
    if k < 0.65:      # JSR
        return 0o004000 | (rnd.randrange(8) << 6) | rand_operand(rnd)
    if k < 0.68:      # RTS
        return 0o000200 | rnd.randrange(8)
    if k < 0.76:      # saltos
        c = rnd.randrange(1, 16)
        return ((c >> 3) << 15) | ((c & 7) << 8) | rnd.randrange(256)
    if k < 0.79:      # SOB
        return 0o077000 | (rnd.randrange(8) << 6) | rnd.randrange(64)
    if k < 0.81:      # MARK
        return 0o006400 | rnd.randrange(64)
    if k < 0.84:      # EMT, TRAP, BPT, IOT
        return rnd.choice([0o104000 | rnd.randrange(256), 0o104400 | rnd.randrange(256),
                           0o000003, 0o000004])
    if k < 0.86:      # RTI, RTT
        return rnd.choice([0o000002, 0o000006])
    if k < 0.89:      # códigos de condición, SPL
        return rnd.choice([0o000240 | rnd.randrange(32), 0o000230 | rnd.randrange(8)])
    if k < 0.93:      # MTPS, MFPS
        return rnd.choice([0o106400, 0o106700]) | rand_operand(rnd)
    if k < 0.95:      # HALT, WAIT, RESET
        return rnd.choice([0, 1, 5])
    if k < 0.96:      # fuente inmediata y destino PC (MOV #n,PC, ADD #n,PC...)
        op = rnd.choice([1, 1, 2, 3, 4, 5, 6])
        return ((rnd.randrange(2) << 15) | (op << 12) | (0o27 << 6) |
                rnd.choice([0o07, 0o07, 0o27, 0o17, 0o37]))
    if k < 0.975:     # EIS: MUL, DIV, ASH, ASHC (registro par e impar)
        return 0o070000 | (rnd.randrange(4) << 9) | (rnd.randrange(8) << 6) | rand_operand(rnd)
    return rnd.randrange(65536)        # cualquier cosa (reservadas, FIS, FPU...)


def make_case(i):
    """Estado inicial e instrucción del caso i (reproducible). None si falla."""
    for attempt in range(50):
        rnd = random.Random(SEED * 1000003 + i * 101 + attempt)
        cpu = pdp11_isa.CPU(psw_mmio=False, eis=EIS)      # el intérprete de micro-ops no lo modela
        cpu.mem[:] = rnd.randbytes(65536)
        for k in range(7):
            v = rnd.randrange(65536)
            if rnd.random() < 0.75:
                v &= 0xFFFE
            cpu.r[k] = v
        cpu.r[6] &= 0xFFFE if rnd.random() < 0.95 else 0xFFFF
        ipc = rnd.randrange(65536) & (0xFFFF if rnd.random() < 0.01 else 0xFFFE)
        cpu.r[7] = ipc
        cpu.psw = rnd.randrange(256) & ~0o20          # sin bit T
        words = [rand_instr(rnd), rnd.randrange(65536), rnd.randrange(65536)]
        if not ipc & 1:
            for k, w in enumerate(words):
                a = (ipc + 2 * k) & 0xFFFF
                cpu.mem[a] = w & 0xFF
                cpu.mem[(a + 1) & 0xFFFF] = w >> 8
        ref = pdp11_isa.CPU(psw_mmio=False, eis=EIS)
        ref.r = list(cpu.r)
        ref.psw = cpu.psw
        ref.mem[:] = cpu.mem
        try:
            ref.step()
        except pdp11_isa.OddAddress:
            continue
        return cpu, ref, ipc, words
    return None


def gen(path):
    with open(path, "w") as f:
        for i in range(N_CASES):
            c = make_case(i)
            if c is None:
                f.write("ffffffffffffffff\n")      # caso descartado
                continue
            _, _, ipc, w = c
            f.write(f"{ipc:04x}{w[0]:04x}{w[1]:04x}{w[2]:04x}\n")
    print(f"{N_CASES} casos -> {path}")


def parse_dump(path):
    cases = {}
    cur = None
    with open(path) as f:
        for line in f:
            p = line.split()
            if not p:
                continue
            if p[0] == "C":
                cur = {"consume": int(p[2]), "redir": int(p[3]), "rpc": int(p[4], 16),
                       "uops": [], "err": None}
                cases[int(p[1])] = cur
            elif p[0] == "U":
                v = [int(x, 16) for x in p[1:]]
                cur["uops"].append(uop_interp.Uop(
                    kind=v[0], op=v[1], byte=v[2], rd=v[3], rs1=v[4], rs2=v[5],
                    a_imm=v[6], b_imm=v[7], imm=v[8], setcc=v[9], last=v[10], next_pc=v[11]))
            elif p[0] == "E":
                cur["halted"], cur["waiting"] = int(p[1]), int(p[2])
            elif p[0] == "X":
                cur["err"] = " ".join(p[1:])
    return cases


def check(dump_path, max_report=15):
    cases = parse_dump(dump_path)
    bad = 0
    n = 0
    hist = {}
    for i in range(N_CASES):
        c = make_case(i)
        if c is None:
            continue
        n += 1
        cpu, ref, ipc, words = c
        d = cases.get(i)
        msg = None
        if d is None:
            msg = "sin volcado del testbench"
        elif d["err"]:
            msg = "testbench: " + d["err"]
        else:
            st = uop_interp.State(cpu)
            start = d["rpc"] if d["redir"] else (ipc + 2 * d["consume"]) & 0xFFFF
            try:
                pc = uop_interp.run(st, d["uops"], start)
            except uop_interp.UopError as e:
                msg = f"intérprete: {e}"
            else:
                diffs = []
                for k in range(7):
                    if st.r[k] != ref.r[k]:
                        diffs.append(f"R{k}={st.r[k]:04X} (ref {ref.r[k]:04X})")
                if pc != ref.r[7]:
                    diffs.append(f"PC={pc:04X} (ref {ref.r[7]:04X})")
                if st.psw != ref.psw:
                    diffs.append(f"PSW={st.psw:04X} (ref {ref.psw:04X})")
                if st.mem != ref.mem:
                    a = next(k for k in range(65536) if st.mem[k] != ref.mem[k])
                    diffs.append(f"mem[{a:04X}]={st.mem[a]:02X} (ref {ref.mem[a]:02X})")
                if d["halted"] != int(ref.halted) or d["waiting"] != int(ref.waiting):
                    diffs.append(f"halt/wait={d['halted']}/{d['waiting']} "
                                 f"(ref {int(ref.halted)}/{int(ref.waiting)})")
                if diffs:
                    msg = "; ".join(diffs)
        nu = len(d["uops"]) if d else -1
        hist[nu] = hist.get(nu, 0) + 1
        if msg:
            bad += 1
            if bad <= max_report:
                print(f"ERROR caso {i}: PC={ipc:04X} instr={words[0]:04X}h ({words[0]:06o}o) {words[1]:04X} "
                      f"{words[2]:04X}: {msg}")
                if d:
                    for u in d["uops"]:
                        print("      ", u)
    print("micro-ops por instrucción:", dict(sorted(hist.items())))
    if bad:
        print(f"FAIL: {bad} de {n} casos")
        return False
    print(f"PASS: {n} casos")
    return True


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen(sys.argv[2])
    else:
        sys.exit(0 if check(sys.argv[2]) else 1)
