"""Verification of the whole core in lockstep with the ISA model.

gen(dir): generates random programs and, for each one, its memory image
(prog_<k>.hex), its initial state (prog_<k>.init) and the expected trace.
The testbench (tb_updp11_core.v) runs each program on updp11_core and dumps
one line per retired instruction (PC, R0..R6, PSW) and the final memory.
check(dir) compares both.

The programs are "straight": branches only go forward and traps return with
RTI (handler at 000700). Any event the model cannot compare with the core
unambiguously (odd data address, write to the low vector/code area, PC out
of the program, WAIT, too many steps) is avoided by replacing with HALT the
last main-program instruction executed before the event, and retrying.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402
from lockstep import zero_uop, compare, compare_memory  # noqa: E402

N_PROGS = 300
N_INSTR = 400
SEED = 77
CODE_LO, CODE_HI = 0o1000, 0o10000          # main program
HANDLER = 0o700                              # RTI
PROTECT = 0o10000                            # nothing is written below
VECTORS = (0o4, 0o10, 0o14, 0o20, 0o30, 0o34)
MAX_STEPS = 3000
RESET_PC = CODE_LO


class Bad(Exception):
    pass


class TCPU(pdp11_isa.CPU):
    def ww(self, a, v):
        if (a & 0xFFFF) < PROTECT:
            raise Bad("protected write")
        super().ww(a, v)

    def wb(self, a, v):
        if (a & 0xFFFF) < PROTECT:
            raise Bad("protected write")
        super().wb(a, v)


def op_field(rnd, byte):
    """Operand: R0..R3 are data; R4, R5 and SP are only used as pointers.

    That keeps the pointers even: they are never operated on as data, and in
    byte instructions they do not use (R)+ or -(R) (which would step by 1).
    """
    if rnd.random() < 0.4:
        return rnd.randrange(4)                                   # mode 0: R0..R3
    m = rnd.randrange(1, 8)
    r = rnd.choice([4, 5, 6, 7, 4, 5])
    if r == 7:
        m = rnd.choice([2, 3, 6, 7])                              # #n, @#a, a, @a
    elif byte and r != 6 and m in (2, 4):
        m = rnd.choice([1, 3, 5, 6, 7])
    return (m << 3) | r


def rand_instr(rnd):
    """Instruction for a straight program."""
    rand_operand = lambda r: op_field(r, byte_cur)    # noqa: E731
    byte_cur = rnd.randrange(2)
    k = rnd.random()
    if k < 0.40:
        op = rnd.choice([1, 1, 2, 3, 4, 5, 6])
        return [((byte_cur << 15) | (op << 12) |
                 (rand_operand(rnd) << 6) | rand_operand(rnd))]
    if k < 0.62:
        op6 = rnd.choice(list(range(0o50, 0o64)) + [0o03, 0o67])
        b15 = 0 if op6 in (0o03, 0o67) else byte_cur
        return [(b15 << 15) | (op6 << 6) | rand_operand(rnd)]
    if k < 0.65:
        byte_cur = 0
        return [0o074000 | (rnd.randrange(4) << 6) | rand_operand(rnd)]
    if k < 0.77:          # forward branches
        c = rnd.randrange(1, 16)
        return [((c >> 3) << 15) | ((c & 7) << 8) | rnd.randrange(16)]
    if k < 0.80:          # traps (return with RTI)
        return [rnd.choice([0o104000 | rnd.randrange(256), 0o104400 | rnd.randrange(256),
                            0o000003, 0o000004])]
    if k < 0.84:          # condition codes, SPL, NOP
        return [rnd.choice([0o000240 | rnd.randrange(32), 0o000230 | rnd.randrange(8),
                            0o000240])]
    if k < 0.88:
        byte_cur = 1
        return [rnd.choice([0o106400, 0o106700]) | rand_operand(rnd)]
    if k < 0.90:          # forward JSR / JMP (PC-relative); sometimes another mode
        j = rnd.choice([0o004000 | (rnd.choice([0, 1, 2, 3, 7]) << 6), 0o000100])
        return [j | (0o67 if rnd.random() < 0.85 else rand_operand(rnd))]
    if k < 0.92:
        return [0o000005]                      # RESET
    if k < 0.94:
        return [rnd.randrange(65536)]          # anything
    if k < 0.97:          # EIS on R0..R3 (pairs R0:R1 and R2:R3, and odd ones)
        byte_cur = 0
        return [0o070000 | (rnd.randrange(4) << 9) | (rnd.randrange(4) << 6) | rand_operand(rnd)]
    # Double operand with PC-relative/absolute modes (more extension words)
    op = rnd.choice([1, 2, 5, 6])
    return [(op << 12) | (rnd.choice([0o27, 0o37, 0o67, 0o77, 0o12]) << 6) |
            rnd.choice([0o01, 0o37, 0o67, 0o14, 0o25])]


def ext_operands(ir):
    """Operands (mode, register) that carry an extension word, in order."""
    def ext(field):
        m, r = (field >> 3) & 7, field & 7
        return [(m, r)] if (m in (6, 7) or (r == 7 and m in (2, 3))) else []
    b15, op3, op6 = ir >> 15, (ir >> 12) & 7, (ir >> 6) & 0o77
    if op3 in (1, 2, 3, 4, 5, 6):
        return ext((ir >> 6) & 0o77) + ext(ir & 0o77)
    one = False
    if op3 == 7 and not b15 and ((ir >> 9) & 7) in (0, 1, 2, 3, 4):   # EIS, XOR
        one = True
    elif op3 == 0:
        if 0o50 <= op6 <= 0o63 or op6 == 0o67 or (b15 and op6 == 0o64):
            one = True
        elif not b15 and (op6 in (0o01, 0o03) or (ir >> 9) == 0o04):
            one = True
    return ext(ir & 0o77) if one else []


def data_addr(rnd):
    return rnd.randrange(PROTECT, 0o177000) & 0xFFFE


def build(k):
    """Returns the initial (memory, regs, psw) of program k (before any trimming)."""
    rnd = random.Random(SEED * 7919 + k)
    mem = bytearray(rnd.randbytes(65536))
    for a in range(0, 65536, 2):                    # pointers almost always even
        if rnd.random() < 0.98:
            mem[a] &= 0xFE
    mem[0:PROTECT] = bytes(PROTECT)                 # low area zeroed (= HALT)
    for v in VECTORS:
        mem[v:v + 2] = HANDLER.to_bytes(2, "little")
        mem[v + 2:v + 4] = (0).to_bytes(2, "little")
    mem[HANDLER:HANDLER + 2] = (0o000002).to_bytes(2, "little")   # RTI
    a = CODE_LO
    for _ in range(N_INSTR):
        ir = rand_instr(rnd)[0]
        ext = []
        for i, (m, r) in enumerate(ext_operands(ir)):
            where = a + 2 + 2 * i                       # address of this extension
            jump = (ir & 0o177700) == 0o000100 or (ir & 0o177000) == 0o004000
            if jump and r == 7 and m == 6:              # JMP/JSR a: further ahead
                x = (a + 2 * rnd.randrange(3, 24) - (where + 2)) & 0xFFFF
            elif r == 7 and m in (6, 7):                # PC-relative: to data
                x = (data_addr(rnd) - (where + 2)) & 0xFFFF
            elif r == 7 and m == 3:                     # @#a
                x = data_addr(rnd)
            elif r == 7:                                # #n
                x = rnd.randrange(65536)
            else:                                       # X(R): short offset
                x = rnd.randrange(-0o200, 0o200) & 0xFFFE
            if rnd.random() < 0.02:
                x ^= 1                                  # an odd one now and then
            ext.append(x)
        for w in [ir] + ext:
            if a >= CODE_HI - 2:
                break
            mem[a:a + 2] = w.to_bytes(2, "little")
            a += 2
    regs = []
    for _ in range(4):                                             # data
        v = rnd.randrange(65536)
        regs.append(v & 0xFFFE if rnd.random() < 0.9 else v)
    for _ in range(2):                                             # pointers
        regs.append(rnd.randrange(PROTECT + 0o1000, 0o170000) & 0xFFFE)
    regs.append(rnd.randrange(0o20000, 0o160000) & 0xFFFE)        # SP
    psw = rnd.randrange(256) & 0o357
    return mem, regs, psw


def run_model(mem, regs, psw):
    """Run; returns (events, cpu) or raises Bad with the last main-program PC."""
    cpu = TCPU()
    cpu.mem[:] = mem
    cpu.r[:7] = regs
    cpu.r[7] = RESET_PC
    cpu.psw = psw
    events = []
    last_main = None
    for _ in range(MAX_STEPS):
        pc = cpu.r[7]
        if not (CODE_LO <= pc < CODE_HI or pc == HANDLER) or pc & 1:
            raise Bad(("PC out of range", last_main))
        if CODE_LO <= pc < CODE_HI:
            last_main = pc
        ir = cpu.mem[pc] | (cpu.mem[pc + 1] << 8)
        try:
            cpu.step()
        except (pdp11_isa.OddAddress, Bad) as e:
            raise Bad((str(e), last_main))
        if cpu.waiting:
            raise Bad(("WAIT", last_main))
        if cpu.halted:
            return events, cpu
        if not zero_uop(ir):
            events.append((pc, tuple(cpu.r[:7]), cpu.psw))
    raise Bad(("too many steps", last_main))


def prepare(k):
    mem, regs, psw = build(k)
    for _ in range(200):
        try:
            events, cpu = run_model(mem, regs, psw)
            return mem, regs, psw, events, cpu
        except Bad as b:
            _, pc = b.args[0]
            if pc is None:
                raise RuntimeError(f"program {k}: cannot be trimmed")
            mem[pc:pc + 2] = bytes(2)                   # HALT
    raise RuntimeError(f"program {k}: too many trims")


def gen(d):
    os.makedirs(d, exist_ok=True)
    total = 0
    for k in range(N_PROGS):
        mem, regs, psw, events, _ = prepare(k)
        total += len(events)
        with open(os.path.join(d, f"prog_{k}.hex"), "w") as f:
            for a in range(0, 65536, 2):
                f.write(f"{mem[a] | (mem[a + 1] << 8):04x}\n")
        with open(os.path.join(d, f"prog_{k}.init"), "w") as f:
            f.write(" ".join(f"{v:04x}" for v in regs + [psw]) + "\n")
    print(f"{N_PROGS} programs, {total} retired instructions expected -> {d}")


def check(d, max_report=10):
    bad = 0
    total = 0
    for k in range(N_PROGS):
        mem, regs, psw, events, _ = prepare(k)
        tpath = os.path.join(d, f"trace_{k}.txt")
        mpath = os.path.join(d, f"mem_{k}.out")
        if not os.path.isfile(tpath) or not os.path.isfile(mpath):
            print(f"ERROR program {k}: testbench output missing")
            bad += 1
            continue
        cpu = pdp11_isa.CPU()
        cpu.mem[:] = mem
        cpu.r[:7] = regs
        cpu.r[7] = RESET_PC
        cpu.psw = psw
        msg, n = compare(cpu, tpath)
        if msg is None and n != len(events):
            msg = f"{n} events compared, {len(events)} expected"
        if msg is None:
            msg = compare_memory(cpu, mpath)
        total += n
        if msg:
            bad += 1
            if bad <= max_report:
                print(f"ERROR program {k}: {msg}")
    if bad:
        print(f"FAIL: {bad} of {N_PROGS} programs")
        return False
    print(f"PASS: {N_PROGS} programs, {total} instructions compared")
    return True


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen(sys.argv[2])
    else:
        sys.exit(0 if check(sys.argv[2]) else 1)
