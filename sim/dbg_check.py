"""Prueba de la interfaz de depuración del SoC (tb_soc_dbg.v).

Genera dbg_input.txt con las acciones (BREAK + firma, órdenes) usando la
codificación de tools/updp11dbg.py, y comprueba en dbg_output.txt la respuesta
de cada orden: estado, valor y la info (CPU parada y causa). Ejercita: entrada
al modo depuración con el monitor de la ROM en marcha, parar, memoria por el
bus (lectura, escritura de palabra y de byte, error de bus), registros, paso,
punto de ruptura, HALT, CRC mal, orden desconocida, resincronización tras un
byte suelto, lectura de registros con la CPU en marcha y vuelta a la consola.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import updp11dbg as D  # noqa: E402


def steps():
    """Lista de (línea de acción, comprobación o None, descripción)."""
    s = []

    def p(cmd, a=0, b=0, check=None, what=""):
        pk = D.packet(cmd, a, b)
        s.append(("P " + " ".join(f"{x:02x}" for x in pk), check, what))

    def ok(value=None, halted=None, cause=None, status=D.ST_OK):
        def f(r):
            errs = []
            if r.status != status:
                errs.append(f"estado {r.status} (esperado {status})")
            if value is not None and r.value != value:
                errs.append(f"valor {r.value:06o} (esperado {value:06o})")
            if halted is not None and r.halted != halted:
                errs.append(f"parada={r.halted}")
            if cause is not None and r.cause != cause:
                errs.append(f"causa {r.cause} (esperada {cause})")
            return errs
        return f

    s.append(("W", None, "prompt del monitor"))
    s.append(("B", None, "BREAK + firma"))
    p(D.PING, check=ok(0x5501), what="PING")
    p(D.HALT, check=ok(), what="HALT")
    p(D.STATUS, check=lambda r: ([] if r.halted and r.cause == 0 and 0o174000 <= r.value < 0o176000
                                 else [f"{r}: se esperaba parada en la ROM"]), what="STATUS tras HALT")
    for a, w in ((0o1000, 0o012700), (0o1002, 0o001234), (0o1004, 0o005200), (0o1006, 0o000000)):
        p(D.WMEM, a, w, ok(), f"WMEM {a:o}")
    p(D.RMEM, 0o1000, check=ok(0o012700), what="RMEM 1000")
    p(D.WREG, 7, 0o1000, ok(), "PC = 1000")
    p(D.RREG, 7, check=ok(0o1000), what="RREG PC")
    p(D.STEP, check=ok(), what="STEP")
    p(D.STATUS, check=ok(0o1004, True, 3), what="STATUS tras el paso")
    p(D.RREG, 0, check=ok(0o1234), what="R0 tras MOV")
    p(D.SETBP, 0o1006, 0x100, ok(), "ruptura 0 en 1006")
    p(D.RUN, check=ok(), what="RUN")
    p(D.STATUS, check=ok(0o1006, True, 2), what="parada en la ruptura")
    p(D.RREG, 0, check=ok(0o1235), what="R0 tras INC")
    p(D.SETBP, 0, 0, ok(), "ruptura 0 desactivada")
    p(D.RUN, check=ok(), what="RUN hasta HALT")
    p(D.STATUS, check=ok(0o1010, True, 1), what="parada por HALT")
    p(D.WMEM, 0o2000, 0x1234, ok(), "WMEM 2000")
    p(D.WMEMB, 0o2001, 0xAB, ok(), "WMEMB 2001")
    p(D.RMEM, 0o2000, check=ok(0xAB34), what="byte alto escrito")
    p(D.RMEM, 0o177564, check=ok(), what="RMEM XCSR (E/S)")
    p(D.RMEM, 0o160000, check=ok(status=D.ST_BUS), what="RMEM sin esclavo: error de bus")
    # Tanda de 8 escrituras seguidas, sin esperar cada respuesta (wmem_block)
    burst = [(0o3000 + 2 * k, 0o1111 * (k + 1)) for k in range(8)]
    lines = [" ".join(f"{x:02x}" for x in D.packet(D.WMEM, a, v)) for a, v in burst]
    s.append(("M 8\n" + "\n".join(lines), "burst", "8 WMEM seguidas"))
    for a, v in burst:
        p(D.RMEM, a, check=ok(v), what=f"tras la tanda: {a:o}")
    p(D.SETSW, 0o123456, check=ok(), what="interruptores = 123456")
    p(D.RMEM, 0o177570, check=ok(0o123456), what="177570 da los interruptores")
    p(D.WMEM, 0o177570, 0o007070, ok(), "escribir la visualización")
    p(D.GETDISP, check=ok(0o007070), what="GETDISP")
    p(D.WREG, 8, 0o000017, ok(), "PSW = 17")
    p(D.RREG, 8, check=ok(0o000017), what="RREG PSW")
    bad = bytearray(D.packet(D.PING))
    bad[5] ^= 0x55
    s.append(("P " + " ".join(f"{x:02x}" for x in bad), ok(status=D.ST_CRC), "CRC mal"))
    p(0x7F, check=ok(status=D.ST_CMD), what="orden desconocida")
    s.append(("K 55", None, "byte suelto"))
    s.append(("D 80", None, "pausa: se descarta la orden a medias"))
    p(D.PING, check=ok(0x5501), what="PING tras resincronizar")
    p(D.WREG, 8, 0o000340, ok(), "PSW = 340")
    p(D.WREG, 7, 0o174002, ok(), "PC = 174002 (monitor)")
    p(D.RUN, check=ok(), what="RUN monitor")
    p(D.RREG, 0, check=ok(status=D.ST_RUNNING), what="RREG con la CPU en marcha")
    p(D.EXIT, check=ok(), what="EXIT")
    s.append(("W", None, "prompt del monitor tras EXIT"))
    return s


def gen(path):
    with open(path, "w") as f:
        for line, _, _ in steps():
            f.write(line + "\n")


def check(path):
    acts = {}
    cur = None
    end = None
    for line in open(path):
        p = line.split()
        if not p:
            continue
        if p[0] == "A":
            cur = int(p[1])
            acts[cur] = []
        elif p[0] == "R" and cur is not None:
            acts[cur].append(int(p[1], 16))
        elif p[0] == "E":
            end = (int(p[1]), int(p[2]))
    bad = 0
    st = steps()
    for i, (line, chk, what) in enumerate(st):
        got = acts.get(i)
        if got is None:
            print(f"ERROR {what}: la acción no llegó a ejecutarse")
            bad += 1
            continue
        if chk == "burst":
            if len(got) != 40:
                print(f"ERROR {what}: {len(got)} bytes de respuesta (esperados 40)")
                bad += 1
                continue
            for k in range(8):
                r = D.Reply(bytes(got[5 * k:5 * k + 5]))
                if r.status != D.ST_OK:
                    print(f"ERROR {what}: respuesta {k}: {r}")
                    bad += 1
            continue
        if line.startswith("P"):
            try:
                r = D.Reply(bytes(got))
            except D.DebugError as e:
                print(f"ERROR {what}: {e} ({' '.join(f'{x:02x}' for x in got)})")
                bad += 1
                continue
            errs = chk(r) if chk else []
            if errs:
                print(f"ERROR {what}: " + "; ".join(errs))
                bad += 1
        elif line == "W" and i > 1 and not bytes(got).endswith(b"@ "):
            print(f"ERROR {what}: la consola no muestra el prompt ({bytes(got)!r})")
            bad += 1
    if end != (0, 0):
        print(f"ERROR al final: halted/dbg_active = {end} (esperado (0, 0))")
        bad += 1
    if bad:
        print(f"FAIL: {bad} de {len(st)} acciones")
        return False
    print(f"PASS: {len(st)} acciones")
    return True
