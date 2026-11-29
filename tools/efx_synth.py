"""Síntesis por bloques con Efinity (solo la etapa de mapeo) para medir recursos.

Uso:
  python tools/efx_synth.py              # todos los bloques
  python tools/efx_synth.py alu decode   # solo esos

Busca Efinity en EFINITY_HOME o, si no está definida, la versión más reciente
de C:\\Efinity\\<versión>. Los resultados quedan en sim/build/efx/<bloque>/.
El dispositivo es el de la Xyloni: Trion T8F81 (grado C2).
"""
import glob
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CORE = os.path.join(ROOT, "rtl", "core")
OUT = os.path.join(ROOT, "sim", "build", "efx")

FAMILY = "Trion"
DEVICE = "T8F81"
DEVICE_LES = 7384

# bloque -> (módulo top, ficheros)
BLOCKS = {
    "alu":     ("updp11_alu",     ["rtl/core/updp11_alu.v"]),
    "regfile": ("updp11_regfile", ["rtl/core/updp11_regfile.v"]),
    "wb_arb2": ("updp11_wb_arb2", ["rtl/core/updp11_wb_arb2.v"]),
    "fetch":   ("updp11_fetch",   ["rtl/core/updp11_fetch.v"]),
    "ea":      ("updp11_ea",      ["rtl/core/updp11_ea.v"]),
    "decode":  ("updp11_decode",  ["rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v"]),
    # Unidad EIS: (MUL_HW, DIV_BITS, SHIFT_BARREL)
    "eis":         ("updp11_eis", ["rtl/core/updp11_eis.v"]),
    "eis_iter":    ("updp11_eis", ["rtl/core/updp11_eis.v"], (0, 1, 0)),
    "eis_fast":    ("updp11_eis", ["rtl/core/updp11_eis.v"], (1, 2, 1)),
    "core":    ("updp11_core",    ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v",
                                   "rtl/core/updp11_fetch.v", "rtl/core/updp11_ea.v",
                                   "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v"]),
    "core_unified": ("updp11_core_unified",
                     ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v",
                      "rtl/core/updp11_fetch.v", "rtl/core/updp11_ea.v",
                      "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v",
                      "rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v"]),
    # SoC: caché de la SRAM serie
    "cache":   ("updp11_cache",   ["rtl/soc/updp11_cache.v"]),
    "cache_1k":  ("updp11_cache", ["rtl/soc/updp11_cache.v"], {"KB": 1}),
    "cache_2k":  ("updp11_cache", ["rtl/soc/updp11_cache.v"], {"KB": 2}),
    "cache_4k":  ("updp11_cache", ["rtl/soc/updp11_cache.v"], {"KB": 4}),
    "cache_16k": ("updp11_cache", ["rtl/soc/updp11_cache.v"], {"KB": 16}),
    "sdspi":   ("updp11_sdspi",   ["rtl/periph/updp11_sdspi.v"]),
    "dbg":     ("updp11_dbg",     ["rtl/soc/updp11_dbg.v"]),
    "gpio":    ("updp11_gpio",    ["rtl/periph/updp11_gpio.v"]),
    "timer":   ("updp11_timer",   ["rtl/periph/updp11_timer.v"]),
    "spi":     ("updp11_spi",     ["rtl/periph/updp11_spi.v"]),
    "i2c":     ("updp11_i2c",     ["rtl/periph/updp11_i2c.v"]),
    "vga":     ("updp11_vga",     ["rtl/periph/updp11_vga.v"]),
    "ps2":     ("updp11_ps2",     ["rtl/periph/updp11_ps2.v"]),
    "sonido":  ("updp11_sonido",  ["rtl/periph/updp11_sonido.v"]),
}


def efinity_home():
    h = os.environ.get("EFINITY_HOME")
    if h and os.path.isdir(h):
        return h.replace("\\", "/")
    cands = sorted(glob.glob(r"C:\Efinity\*"))
    cands = [c for c in cands if os.path.isfile(os.path.join(c, "bin", "efx_map.exe"))]
    if not cands:
        sys.exit("No se encuentra Efinity: define EFINITY_HOME")
    return cands[-1].replace("\\", "/")


def env_for(home):
    env = dict(os.environ)
    env.update({
        "EFINITY_HOME": home,
        "EFXPT_HOME": home + "/pt",
        "EFXPGM_HOME": home + "/pgm",
        "EFXDBG_HOME": home + "/debugger",
        "EFXIPM_HOME": home + "/ipm",
        "PYTHONHOME": home + "/python311",
        "QT_PLUGIN_PATH": home + "/python311",
        "EFXSVF_HOME": home + "/debugger/svf_player",
        "EFXSERDESDBG_HOME": home + "/debugger/serdes_debug_tool",
        "EFINITY_USER_DIR_INI": (os.environ.get("LOCALAPPDATA", "") + "/efinity/user_dir.ini").replace("\\", "/"),
        "QT_QPA_PLATFORM_PLUGIN_PATH": home + "/python311/platforms",
    })
    env["PATH"] = os.pathsep.join([home + "/python311/bin", home + "/bin", home + "/pgm/bin",
                                   home + "/scripts", env.get("PATH", "")])
    return env


def parse_report(path):
    txt = open(path, encoding="utf-8", errors="replace").read()
    res = {}
    for key in ("EFX_LUT4", "EFX_FF", "EFX_ADD", "EFX_RAM_5K", "EFX_MULT"):
        m = re.search(rf"^{key}\s*:\s*(\d+)", txt, re.M)
        res[key] = int(m.group(1)) if m else 0
    return res


EIS_WRAP = """module updp11_eis_w (
    input clk, rst, abort, ldp, start, input [15:0] ldp_hi, ldp_lo, a, b, input [1:0] op,
    output done, output [15:0] res_hi, res_lo, output [3:0] cc);
    updp11_eis #(.MUL_HW(%d), .DIV_BITS(%d), .SHIFT_BARREL(%d)) u (
        .clk(clk), .rst(rst), .abort(abort), .ldp(ldp), .ldp_hi(ldp_hi), .ldp_lo(ldp_lo),
        .start(start), .op(op), .a(a), .b(b), .done(done), .res_hi(res_hi), .res_lo(res_lo),
        .cc(cc));
endmodule
"""


CACHE_WRAP = """module updp11_cache_w (
    input clk, rst, s_cyc_i, s_stb_i, s_we_i, input [15:1] s_adr_i, input s_io_i, input [1:0] s_sel_i,
    input [15:0] s_dat_i, output [15:0] s_dat_o, output s_ack_o, s_err_o, s_stall_o,
    output m_cyc_o, m_stb_o, m_we_o, output [15:1] m_adr_o, output [1:0] m_sel_o,
    output [15:0] m_dat_o, input [15:0] m_dat_i, input m_ack_i, m_err_i, m_stall_i,
    input q_ready, q_busy, output q_start, q_we, output [17:0] q_addr, output [15:0] q_wdata,
    input q_wnext, input [15:0] q_rdata, input q_rvalid);
    updp11_cache #(.KB(%(KB)d)) u (
        .clk(clk), .rst(rst), .s_cyc_i(s_cyc_i), .s_stb_i(s_stb_i), .s_we_i(s_we_i),
        .s_adr_i(s_adr_i), .s_io_i(s_io_i), .s_sel_i(s_sel_i), .s_dat_i(s_dat_i), .s_dat_o(s_dat_o),
        .s_ack_o(s_ack_o), .s_err_o(s_err_o), .s_stall_o(s_stall_o),
        .m_cyc_o(m_cyc_o), .m_stb_o(m_stb_o), .m_we_o(m_we_o), .m_adr_o(m_adr_o),
        .m_sel_o(m_sel_o), .m_dat_o(m_dat_o), .m_dat_i(m_dat_i), .m_ack_i(m_ack_i),
        .m_err_i(m_err_i), .m_stall_i(m_stall_i), .q_ready(q_ready), .q_busy(q_busy),
        .q_start(q_start), .q_we(q_we), .q_addr(q_addr), .q_wdata(q_wdata), .q_wnext(q_wnext),
        .q_rdata(q_rdata), .q_rvalid(q_rvalid));
endmodule
"""

# módulo con parámetros -> (plantilla del envoltorio, top del envoltorio)
WRAPS = {"updp11_eis": (EIS_WRAP, "updp11_eis_w"), "updp11_cache": (CACHE_WRAP, "updp11_cache_w")}


def synth(name, home):
    top, files = BLOCKS[name][:2]
    wd = os.path.join(OUT, name)
    shutil.rmtree(wd, ignore_errors=True)
    os.makedirs(os.path.join(wd, "outflow"))
    if top == "updp11_vga":                 # la fuente de la pantalla, junto al proyecto
        import fuente
        fuente.escribir_hex(os.path.join(wd, "fuente.hex"), fuente.leer()[0])
    if len(BLOCKS[name]) > 2:               # variante con parámetros: envoltorio
        tmpl, wtop = WRAPS[top]
        wrap = os.path.join(wd, "wrap.v")
        with open(wrap, "w") as f:
            f.write(tmpl % BLOCKS[name][2])
        top, files = wtop, files + [os.path.relpath(wrap, ROOT)]
    cmd = [home + "/python311/bin/python.exe", home + "/scripts/efx_run_map.py", top,
           "--family", FAMILY, "--device", DEVICE, "--opt", "I=" + CORE.replace("\\", "/")]
    for f in files:
        cmd += ["-v", os.path.join(ROOT, f).replace("\\", "/")]
    r = subprocess.run(cmd, cwd=wd, env=env_for(home), capture_output=True, text=True)
    rpt = os.path.join(wd, "outflow", top + ".map.rpt")
    if r.returncode != 0 or not os.path.isfile(rpt):
        log = os.path.join(wd, "outflow", top + ".err.log")
        err = open(log, errors="replace").read() if os.path.isfile(log) else r.stdout[-2000:]
        print(f"{name}: ERROR de síntesis\n{err}")
        return None
    return parse_report(rpt)


def main():
    names = sys.argv[1:] or list(BLOCKS)
    home = efinity_home()
    print(f"Efinity: {home}  dispositivo: {FAMILY} {DEVICE} ({DEVICE_LES} LEs)\n")
    print(f"{'bloque':10} {'LUT4':>6} {'ADD':>5} {'FF':>5} {'RAM5K':>6} {'MULT':>5}")
    tot = {}
    for n in names:
        if n not in BLOCKS:
            sys.exit(f"Bloque desconocido: {n} (hay: {', '.join(BLOCKS)})")
        res = synth(n, home)
        if res is None:
            continue
        print(f"{n:10} {res['EFX_LUT4']:6} {res['EFX_ADD']:5} {res['EFX_FF']:5} "
              f"{res['EFX_RAM_5K']:6} {res['EFX_MULT']:5}")
        for k, v in res.items():
            tot[k] = tot.get(k, 0) + v
    if len(names) > 1 and tot and not any(n.startswith("core") for n in names):
        print(f"{'TOTAL':10} {tot['EFX_LUT4']:6} {tot['EFX_ADD']:5} {tot['EFX_FF']:5} "
              f"{tot['EFX_RAM_5K']:6} {tot['EFX_MULT']:5}")


if __name__ == "__main__":
    main()
