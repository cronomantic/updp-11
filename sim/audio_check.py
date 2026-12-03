"""Check of the sound by samples (test "audio", tb_updp11_audio.v).

gen(dir, seed): the memory the voices read (audio_mem.hex: 65536 words of 32
bits, 256 KB, low byte first) and a random script (audio_script.hex: before
which output sample, which register, byte lanes, the value; and the square
wave, and pulses of irq_ack). check(dir, seed): the same script on the
reference (sim/audio_ref.py) against what the bench logged after each output
sample (audio_out.txt: left, right, CSR, ON, irq, POS).
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import audio_ref  # noqa: E402

NOUT = 700                      # output samples
MEMB = 1 << 18                  # bytes of the bench's memory
OP_WAVE, OP_VOL, OP_ACK, OP_END = 0x40, 0x41, 0x42, 0xFF
RATES = [0x1000, 0x0800, 0x0155, 0x2345, 0xFFFF, 0x0001, 0x1800, 0x0C00, 0x3000, 0x1001]


LOUD = 0x3F000                 # 2 KB of +127, then 2 KB of -128 (the random script stays below)
SAT_K = 600                     # from this output sample: everything at full scale (saturation)


def mem0(seed):
    rnd = random.Random(seed * 6151)
    m = bytearray(rnd.getrandbits(8) for _ in range(MEMB))
    m[LOUD:LOUD + 0x800] = bytes([0x7F]) * 0x800
    m[LOUD + 0x800:LOUD + 0x1000] = bytes([0x80]) * 0x800
    return bytes(m)


def script(seed):
    """[(k, op, value)]: op = register (0-11) | 0x10 for one byte lane (| 0x20: the high one),
    or OP_WAVE / OP_VOL / OP_ACK, applied before output sample k."""
    rnd = random.Random(seed)
    ops = []

    def voice(k, v, start=False):
        ops.append((k, 3, v))
        ops.append((k, 4, rnd.getrandbits(16)))
        ops.append((k, 5, rnd.randrange(0, 3)))          # within the 256 KB (below the top)
        n = rnd.choice([rnd.randrange(1, 8), rnd.randrange(5, 120), rnd.randrange(100, 900)])
        ops.append((k, 6, n))
        ops.append((k, 7, 0))
        ops.append((k, 8, rnd.choice(RATES)))
        ops.append((k, 9, rnd.getrandbits(16)))
        ops.append((k, 10, 1 if rnd.random() < 0.25 else 0))

    for v in range(8):
        voice(0, v)
    ops.append((0, 2, rnd.getrandbits(8)))
    ops.append((0, 1, rnd.getrandbits(8) | 1))
    for k in range(1, SAT_K):
        if rnd.random() < 0.15:
            what = rnd.randrange(9)
            v = rnd.randrange(8)
            if what == 0:
                voice(k, v)
            elif what == 1:                             # start or stop some
                ops.append((k, 1, rnd.getrandbits(8)))
            elif what == 2:
                ops.append((k, 0, rnd.getrandbits(8)))  # clear flags
            elif what == 3:
                ops.append((k, 2, rnd.getrandbits(8)))
            elif what == 4:                             # one byte lane of RATE or VOL
                ops.append((k, 3, v))
                ops.append((k, rnd.choice([8, 9]) | 0x10 | rnd.choice([0, 0x20]),
                            rnd.getrandbits(16)))
            elif what == 5:
                ops.append((k, OP_WAVE, rnd.getrandbits(1)))
                ops.append((k, OP_VOL, rnd.getrandbits(4)))
            elif what == 6:
                ops.append((k, OP_ACK, 0))
            elif what == 7:                             # the next buffer of a voice
                ops.append((k, 3, v))
                ops.append((k, 4, rnd.getrandbits(16)))
                ops.append((k, 6, rnd.randrange(1, 300)))
            else:
                ops.append((k, 3, v))                   # POS of another voice, read back
        if rnd.random() < 0.02:
            ops.append((k, 1, 0xFF))                    # all on (the stopped ones start)
    # the end: the 8 voices on constant samples at full volume, with the square wave
    # the same way (saturates), then the other way round
    for k, adr, wave in ((SAT_K, LOUD, 1), (SAT_K + 50, LOUD + 0x800, 0)):
        ops.append((k, 1, 0))
        for v in range(8):
            ops += [(k, 3, v), (k, 4, adr & 0xFFFF), (k, 5, adr >> 16), (k, 6, 1000), (k, 7, 0),
                    (k, 8, 0x1000), (k, 9, 0xFFFF), (k, 10, 0)]
        ops += [(k, OP_WAVE, wave), (k, OP_VOL, 15), (k, 1, 0xFF)]
    return ops


def gen(d, seed):
    os.makedirs(d, exist_ok=True)
    m = mem0(seed)
    with open(os.path.join(d, "audio_mem.hex"), "w") as f:
        for i in range(0, MEMB, 4):
            f.write("%02x%02x%02x%02x\n" % (m[i + 3], m[i + 2], m[i + 1], m[i]))
    with open(os.path.join(d, "audio_script.hex"), "w") as f:
        for k, op, val in script(seed):
            f.write("%04x%02x%04x\n" % (k, op, val & 0xFFFF))
        f.write("%04x%02x%04x\n" % (0xFFFF, OP_END, 0))
    return [f"+NOUT={NOUT}"]


def check(d, seed):
    m = mem0(seed)
    ref = audio_ref.AudioRef()
    ops = script(seed)
    lines = open(os.path.join(d, "audio_out.txt")).read().split("\n")
    lines = [ln for ln in lines if ln.strip()]
    if len(lines) != NOUT:
        print(f"FAIL: audio: {len(lines)} output samples logged, {NOUT} expected")
        return False
    wave = svol = 0
    i = 0
    bad = 0
    played = 0
    for k in range(NOUT):
        while i < len(ops) and ops[i][0] == k:
            _, op, val = ops[i]
            i += 1
            if op == OP_WAVE:
                wave = val
            elif op == OP_VOL:
                svol = val
            elif op == OP_ACK:
                ref.ack()
            elif op & 0x10:
                ref.write(op & 0x0F, val, 2 if op & 0x20 else 1)
            else:
                ref.write(op, val)
        l, r = ref.mix(m, wave, svol)
        want = (l, r, ref.flags, ref.on, ref.irq, ref.read(11))
        got = tuple(int(x, 16) for x in lines[k].split())
        played += (l != 0 or r != 0)
        if got != want:
            bad += 1
            if bad <= 10:
                print("audio: sample %d: got L %04x R %04x CSR %02x ON %02x irq %d POS %04x, "
                      "expected L %04x R %04x CSR %02x ON %02x irq %d POS %04x" % ((k,) + got + want))
    if played < NOUT // 2:
        print(f"FAIL: audio: only {played} samples with sound: the script plays too little")
        return False
    if bad:
        print(f"FAIL: audio: {bad} of {NOUT} output samples differ from the reference")
        return False
    print(f"PASS: audio ({NOUT} output samples, {played} with sound, as the reference)")
    return True
