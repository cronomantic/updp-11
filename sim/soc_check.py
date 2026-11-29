"""Prueba del SoC perfil PDP-11 a través del monitor y la consola.

gen(dir): ensambla el monitor (ROM) y dos programas de prueba, y escribe las
órdenes que teclea el terminal del testbench (soc_input.txt):
  - examinar la ROM, depositar los programas con D, examinarlos (octal y 0x),
  - G 1000: "Hola, mundo" por sondeo,
  - G 2000: interrupciones del reloj de línea (con WAIT) y salida por la
    consola mediante la interrupción de transmisión,
  - una orden errónea.
check(dir): comprueba la transcripción (soc_output.txt).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from asm11 import assemble  # noqa: E402
import mkrom  # noqa: E402

MONITOR = os.path.join(ROOT, "sw", "monitor", "monitor.s")

HOLA = """
        . = 1000
        mov #msg, r1
lp:     movb (r1)+, r0
        beq fin
w:      tstb @#177564
        bpl w
        movb r0, @#177566
        br lp
fin:    jmp @#174002
msg:    .asciz /Hola, mundo/
        .even
"""

IRQ = """
        . = 64
        .word txint, 200        ; consola, transmisión: prioridad 4
        . = 100
        .word tick, 340         ; reloj de línea
        . = 2000
start:  mtps #0
        clr @#cnt
        mov #100, @#177546      ; KW11-L: IE
w2:     wait
        cmp @#cnt, #3
        blo w2
        clr @#177546
        mov #msg2, @#ptr
        mov #100, @#177564      ; XCSR: IE -> interrumpe ya (READY)
w3:     tst @#ptr
        bne w3
        jmp @#174002
tick:   inc @#cnt
        rti
txint:  mov r0, -(sp)
        mov @#ptr, r0
        tstb (r0)
        beq tdone
        movb (r0)+, @#177566
        mov r0, @#ptr
        br tret
tdone:  clr @#ptr
        clr @#177564
tret:   mov (sp)+, r0
        rti
cnt:    .word 0
ptr:    .word 0
msg2:   .asciz /Reloj e interrupciones OK/
        .even
"""


def deposits(src):
    words, _ = assemble(src)
    lines = []
    addrs = sorted(words)
    i = 0
    while i < len(addrs):
        start = addrs[i]
        vals = [words[start]]
        i += 1
        while i < len(addrs) and addrs[i] == start + 2 * len(vals) and len(vals) < 7:
            vals.append(words[addrs[i]])
            i += 1
        lines.append("D " + f"{start:o} " + " ".join(f"{v:o}" for v in vals))
    return lines, words


def fmt(addr, value):
    return f"{addr:06o}: {value:06o} {value:04X}"


def plan():
    mon, _ = assemble(open(MONITOR, encoding="utf-8").read(), MONITOR)
    d1, w1 = deposits(HOLA)
    d2, _ = deposits(IRQ)
    cmds, expect = [], []
    cmds.append("E 174000 2")
    expect += ["uPDP-11 monitor", fmt(0o174000, mon[0o174000]), fmt(0o174002, mon[0o174002])]
    cmds += d1 + d2
    cmds.append("E 1000 3")
    expect += [fmt(0o1000 + 2 * k, w1[0o1000 + 2 * k]) for k in range(3)]
    cmds.append("e 0x200")
    expect += [fmt(0o1000, w1[0o1000])]
    cmds.append("G 1000")
    expect += ["Hola, mundo"]
    cmds.append("G 2000")
    expect += ["Reloj e interrupciones OK"]
    cmds.append("Z")
    expect += ["Z ?"]
    return cmds, expect


def gen(d):
    os.makedirs(d, exist_ok=True)
    used, _ = mkrom.build(MONITOR, 0o174000, 512, os.path.join(d, "monitor"))
    cmds, _ = plan()
    with open(os.path.join(d, "soc_input.txt"), "w", newline="\n") as f:
        for c in cmds:
            f.write(c + "\n")
    print(f"monitor: {used} de 512 palabras; {len(cmds)} órdenes -> {d}")


def check(d):
    path = os.path.join(d, "soc_output.txt")
    if not os.path.isfile(path):
        print("FAIL: no hay transcripción")
        return False
    out = open(path, encoding="latin-1").read()
    _, expect = plan()
    pos = 0
    for e in expect:
        k = out.find(e, pos)
        if k < 0:
            print(f"FAIL: falta {e!r} (desde la posición {pos})")
            print("---- transcripción ----")
            print(out[-1500:])
            return False
        pos = k + len(e)
    print(f"PASS: {len(expect)} comprobaciones en la consola ({len(out)} caracteres)")
    return True


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen(sys.argv[2])
    else:
        sys.exit(0 if check(sys.argv[2]) else 1)
