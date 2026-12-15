"""uPDP-11 test runner (Icarus Verilog).

Usage:
  python sim/run.py            # all of them
  python sim/run.py alu        # only the given ones
  python sim/run.py -j 3       # three at a time, each in sim/build/j/<test>

A name also selects every test it is a prefix of: "wb" runs wb_arb2_1, wb_arb2_2...
"""
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SIM = os.path.join(ROOT, "sim")
BUILD = os.path.join(SIM, "build")
CORE = os.path.join(ROOT, "rtl", "core")

sys.path.insert(0, SIM)


def prep_alu():
    import gen_alu_vectors
    path = os.path.join(BUILD, "alu_vectors.hex")
    gen_alu_vectors.main(path)
    return ["+vectors=" + path.replace("\\", "/")]


def prep_eis():
    import eis_check
    path = os.path.join(BUILD, "eis_vectors.txt")
    eis_check.gen(path)
    return [f"+vectors={path}"]


def prep_core_dbg():
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import asm11
    a = asm11.Assembler()
    a.run(open(os.path.join(ROOT, "sim", "tests_dbg", "core_dbg.s"), encoding="utf-8").read())
    path = os.path.join(BUILD, "core_dbg.hex")
    with open(path, "w") as f:
        for addr, w in sorted(a.words.items()):
            f.write(f"@{addr >> 1:x} {w:04x}\n")
    return ["+prog=" + path.replace("\\", "/")]


def prep_decode(eis=True):
    import decode_check
    decode_check.EIS = eis
    cases = os.path.join(BUILD, "decode_cases.hex")
    decode_check.gen(cases)
    dump = os.path.join(BUILD, "decode_dump.txt")
    return ["+cases=" + cases.replace("\\", "/"), "+dump=" + dump.replace("\\", "/")]


def post_decode():
    import decode_check
    return decode_check.check(os.path.join(BUILD, "decode_dump.txt"))


def prep_decode_noeis():
    return prep_decode(eis=False)


def prep_core():
    import core_check
    d = os.path.join(BUILD, "core")
    core_check.gen(d)
    return ["+dir=" + d.replace("\\", "/"), f"+n={core_check.N_PROGS}"]


def post_core():
    import core_check
    return core_check.check(os.path.join(BUILD, "core"))


def prep_directed():
    import directed_check
    d = os.path.join(BUILD, "directed")
    directed_check.gen(d)
    return ["+dir=" + d.replace("\\", "/"), f"+n={len(directed_check.tests())}", "+devices=1"]


def post_directed():
    import directed_check
    return directed_check.check(os.path.join(BUILD, "directed"))


def prep_soc():
    import soc_check
    soc_check.gen(BUILD)                # ROM and commands, in the vvp directory
    return []


def post_soc():
    import soc_check
    return soc_check.check(BUILD)


SOC_SRC = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
           "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v",
           "rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v",
           "rtl/soc/updp11_wb_dec.v", "rtl/soc/updp11_wb_ram.v", "rtl/soc/updp11_intc.v",
           "rtl/periph/updp11_uart.v", "rtl/periph/updp11_dl11.v", "rtl/periph/updp11_kw11l.v",
           "rtl/periph/updp11_swr.v",
           "rtl/soc/updp11_dbg.v", "rtl/soc/updp11_cache.v", "rtl/periph/updp11_sqi.v",
           "sim/tb/sram_23aa02m.v", "rtl/soc/updp11_soc_pdp11.v", "sim/tb/tb_soc_pdp11.v"]

def prep_soc_dbg():
    import dbg_check
    import soc_check
    soc_check.gen(BUILD)                # monitor ROM
    dbg_check.gen(os.path.join(BUILD, "dbg_input.txt"))
    return []


def post_soc_dbg():
    import dbg_check
    return dbg_check.check(os.path.join(BUILD, "dbg_output.txt"))


def prep_diag():
    import diag_check
    return diag_check.gen(os.path.join(BUILD, "diag"))


def post_diag():
    import diag_check
    return diag_check.check(os.path.join(BUILD, "diag"))


def prep_c():
    import c_check
    return c_check.gen(os.path.join(BUILD, "c"))


def post_c():
    import c_check
    return c_check.check(os.path.join(BUILD, "c"))


def prep_intr():
    import intr_check
    return intr_check.gen(BUILD)


def post_intr():
    import intr_check
    return intr_check.check(BUILD)


def prep_socgen():
    import socgen_check
    return socgen_check.gen(BUILD)


def post_socgen():
    import socgen_check
    return socgen_check.check(BUILD)


def prep_sd():
    import sd_check
    return sd_check.gen(BUILD)


def post_sd_hc():
    import sd_check
    return sd_check.check(BUILD, True)


def post_sd_sc():
    import sd_check
    return sd_check.check(BUILD, False)


def prep_flash():
    import flash_check
    return flash_check.gen(BUILD)


def post_flash():
    import flash_check
    return flash_check.check(BUILD)


def prep_firmware_primer20k():
    import firmware_check
    return firmware_check.gen(BUILD, "primer20k")


def post_firmware_primer20k():
    import firmware_check
    return firmware_check.check(BUILD, "primer20k")


def prep_firmware_tang20k():
    import firmware_check
    return firmware_check.gen(BUILD, "tang20k")


def post_firmware_tang20k():
    import firmware_check
    return firmware_check.check(BUILD, "tang20k")


def prep_firmware_tang9k():
    import firmware_check
    return firmware_check.gen(BUILD, "tang9k")


def post_firmware_tang9k():
    import firmware_check
    return firmware_check.check(BUILD, "tang9k")


def prep_mapping():
    import socgen_check
    return socgen_check.map_gen(BUILD)


def prep_mapping22():
    import socgen_check
    return socgen_check.map_gen(BUILD, 22)


def prep_mapping23():
    import socgen_check
    return socgen_check.map_gen(BUILD, 23)


def prep_mapping_sdram():
    import socgen_check
    return socgen_check.map_gen(BUILD, "sdram")


def post_mapping():
    import socgen_check
    return socgen_check.map_check(BUILD)


def prep_gpu():
    import gpu_check
    return gpu_check.gen(BUILD)


def post_gpu():
    import gpu_check
    return gpu_check.check(BUILD)


def prep_blit(seed, dma=False):
    import blit_check
    return blit_check.gen(BUILD, seed, dma)


def post_blit(seed, dma=False):
    import blit_check
    return blit_check.check(BUILD, seed, dma)


def prep_audio(seed):
    import audio_check
    return audio_check.gen(BUILD, seed)


def post_audio(seed):
    import audio_check
    return audio_check.check(BUILD, seed)


def prep_audio_soc():
    import socgen_check
    return socgen_check.audio_gen(BUILD)


def post_audio_soc():
    import socgen_check
    return socgen_check.audio_check(BUILD)


def prep_gpu_dma():
    import socgen_check
    return socgen_check.gpu_gen(BUILD)


def post_gpu_dma():
    import socgen_check
    return socgen_check.gpu_check(BUILD)


def post_emu_audio():
    import emu_audio_check
    return emu_audio_check.check(os.path.join(BUILD, "emu_audio"))


def post_emu_sample():
    import emu_sample_check
    return emu_sample_check.check(os.path.join(BUILD, "emu_sample"))


def post_exec():
    import exec_check
    return exec_check.check(os.path.join(BUILD, "exec"))


def post_bigfile():
    import bigfile_check
    return bigfile_check.check(os.path.join(BUILD, "bigfile"))


def post_cc11():
    import cc11_check
    return cc11_check.check(os.path.join(BUILD, "cc11"))


def post_cc11_o0():
    import cc11_check
    return cc11_check.check(os.path.join(BUILD, "cc11_o0"), opt=["-O0"])


def post_cc11_os():
    import cc11_check
    return cc11_check.check(os.path.join(BUILD, "cc11_os"), opt=["-Os"])


def post_games_opt():
    import games_opt_check
    return games_opt_check.check(os.path.join(BUILD, "games_opt"))


def post_softfp():
    import softfp_check
    return softfp_check.check()


def post_cc11px():
    import cc11px_check
    return cc11px_check.check(os.path.join(BUILD, "cc11px"))


def post_stardrift():
    import stardrift_check
    return stardrift_check.check(os.path.join(BUILD, "stardrift"))


def post_gemfall():
    import gemfall_check
    return gemfall_check.check(os.path.join(BUILD, "gemfall"))


def post_crosstide():
    import crosstide_check
    return crosstide_check.check(os.path.join(BUILD, "crosstide"))


def post_salvo():
    import salvo_check
    return salvo_check.check(os.path.join(BUILD, "salvo"))


def post_deepkeep():
    import deepkeep_check
    return deepkeep_check.check(os.path.join(BUILD, "deepkeep"))


def post_coil():
    import coil_check
    return coil_check.check(os.path.join(BUILD, "coil"))


def post_rebound():
    import rebound_check
    return rebound_check.check(os.path.join(BUILD, "rebound"))


def post_orewander():
    import orewander_check
    return orewander_check.check(os.path.join(BUILD, "orewander"))


def post_reel():
    import reel_check
    return reel_check.check(os.path.join(BUILD, "reel"))


def post_utils():
    import utils_check
    return utils_check.check(os.path.join(BUILD, "utils"))


def post_picolibc():
    import picolibc_check
    return picolibc_check.check(os.path.join(BUILD, "picolibc"))


def post_cc11_diff():
    import cc11_diff
    return cc11_diff.check(os.path.join(BUILD, "cc11_diff"), n=12, seed=1)


def post_cc11_abi():
    import cc11_abi
    return cc11_abi.check(os.path.join(BUILD, "cc11_abi"), n=24, seed=1)


def post_cc11_csmith():
    import cc11_csmith
    return cc11_csmith.check(os.path.join(BUILD, "cc11_csmith"), n=12, seed=1)


def post_cc11_suites():
    import cc11_suites
    return cc11_suites.check(os.path.join(BUILD, "cc11_suites"), ["ctest", "tcc"])


def post_cc11_torture():
    import cc11_suites
    return cc11_suites.check(os.path.join(BUILD, "cc11_suites"), ["torture"])


def post_assets():
    import assets_check
    return assets_check.check(os.path.join(BUILD, "assets"))


def post_emu_gfx():
    import emu_gfx_check
    return emu_gfx_check.check(os.path.join(BUILD, "emu_gfx"))


def post_emu_gpu():
    import emu_gpu_check
    return emu_gpu_check.check(BUILD)


def prep_vga():
    import vga_check
    return vga_check.gen(BUILD)


def post_vga():
    import vga_check
    return vga_check.check(BUILD)


def post_basic():
    import basic_check
    return basic_check.check()


def post_asm_native():
    import asm_native_check
    return asm_native_check.check(os.path.join(BUILD, "asm_native"))


def post_asm():
    import asm_check
    return asm_check.check()


def post_ld():
    import ld_check
    return ld_check.check()


def post_m6502():
    import m6502_check
    return m6502_check.check()


def post_conv6502():
    import conv6502_check
    return conv6502_check.check(1, 100)


def post_load():
    import load_check
    return load_check.check()


def post_emu():
    import emu_check
    return emu_check.check(os.path.join(BUILD, "emu"))


def post_gui():
    import gui_check
    return gui_check.check()


def prep_hdmi():
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import font
    data, _ = font.read()
    font.write_hex(os.path.join(BUILD, "font.hex"), data)
    return []


def post_cc():
    import cc_check
    d = os.path.join(BUILD, "cc")
    os.makedirs(d, exist_ok=True)
    return cc_check.check(d)


CORE_SRC = ["rtl/core/updp11_alu.v", "rtl/core/updp11_regfile.v", "rtl/core/updp11_fetch.v",
            "rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "rtl/core/updp11_eis.v", "rtl/core/updp11_core.v",
            "sim/tb/tb_updp11_core.v"]

CORE_U_SRC = CORE_SRC[:-1] + ["rtl/core/updp11_wb_arb2.v", "rtl/core/updp11_core_unified.v",
                               "sim/tb/tb_updp11_core.v"]

DECODE = ["rtl/core/updp11_ea.v", "rtl/core/updp11_decode.v", "sim/tb/tb_updp11_decode.v"]
ARB = ["rtl/core/updp11_wb_arb2.v", "sim/tb/tb_updp11_wb_arb2.v"]
ARB_TOP = "tb_updp11_wb_arb2"
FETCH = ["rtl/core/updp11_fetch.v", "sim/tb/tb_updp11_fetch.v"]
FETCH_TOP = "tb_updp11_fetch"
DEC = ["rtl/soc/updp11_wb_dec.v", "sim/tb/tb_updp11_wb_dec.v"]
DEC_TOP = "tb_updp11_wb_dec"
SQI = ["rtl/periph/updp11_sqi.v", "sim/tb/sram_23aa02m.v", "sim/tb/tb_updp11_sqi.v"]
SDRAM = ["rtl/periph/updp11_sdram.v", "sim/tb/sdram_gw2ar.v", "sim/tb/tb_updp11_sdram.v"]
BLIT = ["rtl/periph/updp11_sdram.v", "rtl/periph/updp11_vga.v", "rtl/periph/updp11_blit.v",
        "rtl/periph/updp11_gpu.v", "sim/tb/sdram_gw2ar.v", "sim/tb/tb_updp11_blit.v"]
PSRAM = ["rtl/periph/updp11_psram.v", "rtl/periph/updp11_psram_phy.v", "sim/tb/hyperram_w955.v",
         "sim/tb/tb_updp11_psram.v"]
CACHE = ["rtl/soc/updp11_cache.v", "rtl/periph/updp11_sqi.v", "sim/tb/sram_23aa02m.v",
         "sim/tb/tb_updp11_cache.v"]
SDSPI = ["rtl/periph/updp11_sdspi.v", "sim/tb/sdcard_model.v", "sim/tb/tb_updp11_sdspi.v"]
EIS = ["rtl/core/updp11_eis.v", "sim/tb/tb_updp11_eis.v"]
EIS_TOP = "tb_updp11_eis"

# name -> (top, sources, optional preparation, extra iverilog arguments[, post check])
DDR3_SRC = ("rtl/ddr3/ddr3_afifo.v", "rtl/ddr3/ddr3_ctrl.v", "rtl/ddr3/ddr3_gw2a_phy.v",
            "rtl/ddr3/ddr3_gw2a.v", "rtl/ddr3/ddr3_updp11.v", "sim/tb/ddr3_model.v")

TESTS = {
    "alu": ("tb_alu", ["rtl/core/updp11_alu.v", "sim/tb/tb_alu.v"], prep_alu, []),
    "regfile": ("tb_regfile", ["rtl/core/updp11_regfile.v", "sim/tb/tb_regfile.v"], None, []),
    "wb_arb2_1": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=1"]),
    "wb_arb2_2": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=2"]),
    "wb_arb2_4": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=4"]),
    "fetch_2_4": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=2", f"-P{FETCH_TOP}.QDEPTH=4"]),
    "fetch_1_4": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=1", f"-P{FETCH_TOP}.QDEPTH=4"]),
    "fetch_2_3": (FETCH_TOP, FETCH, None, [f"-P{FETCH_TOP}.MAX_INFLIGHT=2", f"-P{FETCH_TOP}.QDEPTH=3"]),
    "eis_hw_r2_iter": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=1", f"-P{EIS_TOP}.DIV_BITS=1",
                                                f"-P{EIS_TOP}.SHIFT_BARREL=0"]),
    "eis_it_r4_barrel": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=0", f"-P{EIS_TOP}.DIV_BITS=2",
                                                  f"-P{EIS_TOP}.SHIFT_BARREL=1"]),
    "eis_hw_r4_barrel": (EIS_TOP, EIS, prep_eis, [f"-P{EIS_TOP}.MUL_HW=1", f"-P{EIS_TOP}.DIV_BITS=2",
                                                  f"-P{EIS_TOP}.SHIFT_BARREL=1"]),
    "core_dbg": ("tb_updp11_core_dbg", CORE_U_SRC[:-1] + ["sim/tb/tb_updp11_core_dbg.v"],
                 prep_core_dbg, []),
    "sqi_h1": ("tb_updp11_sqi", SQI, None, ["-Ptb_updp11_sqi.HALF=1"]),
    "sqi_h2": ("tb_updp11_sqi", SQI, None, ["-Ptb_updp11_sqi.HALF=2"]),
    # SDR SDRAM controller (the GW2AR-18's) on the system's clock, against its model
    "sdram": ("tb_updp11_sdram", SDRAM, None, []),
    "sdram_50": ("tb_updp11_sdram", SDRAM, None, ["-Ptb_updp11_sdram.FC=50.4"]),
    "sdram_ref": ("tb_updp11_sdram", SDRAM, None, ["-Ptb_updp11_sdram.REF=23"]),
    # The three clients at once (cache, video, blitter), every read checked
    "sdram_mp": ("tb_updp11_sdram_mp", ["rtl/periph/updp11_sdram.v", "sim/tb/sdram_gw2ar.v",
                                        "sim/tb/tb_updp11_sdram_mp.v"], None, []),
    # I2S output to the MAX98357A, against a modelled receiver
    "uart_spd": ("tb_uart_spd", ["rtl/periph/updp11_uart.v", "rtl/periph/updp11_dl11.v",
                                 "sim/tb/tb_uart_spd.v"], None, []),
    "i2s": ("tb_updp11_i2s", ["rtl/periph/updp11_i2s_out.v", "sim/tb/tb_updp11_i2s.v"], None, []),
    "i2s_mono": ("tb_updp11_i2s", ["rtl/periph/updp11_i2s_out.v", "sim/tb/tb_updp11_i2s.v"], None,
                 ["-Ptb_updp11_i2s.MONO=1"]),
    # ... left-justified, as the PT8211 of the Tang Primer 20K's Dock takes it
    "i2s_lj": ("tb_updp11_i2s", ["rtl/periph/updp11_i2s_out.v", "sim/tb/tb_updp11_i2s.v"], None,
               ["-Ptb_updp11_i2s.LJ=1"]),
    "psram": ("tb_updp11_psram", PSRAM, None, []),
    "psram_slow": ("tb_updp11_psram", PSRAM, None, ["-Ptb_updp11_psram.TCKD=5.5"]),
    "psram_lat4": ("tb_updp11_psram", PSRAM, None, ["-Ptb_updp11_psram.CR0=16'h8FFF",
                                                    "-Ptb_updp11_psram.LAT_EXPECT=10"]),
    "psram_doff3": ("tb_updp11_psram", PSRAM, None, ["-Ptb_updp11_psram.DOFF=3",
                                                     "-Ptb_updp11_psram.LAT_EXPECT=9"]),
    "psram_2die": ("tb_updp11_psram", PSRAM, None, ["-Ptb_updp11_psram.DIES=2"]),
    # die 1 never answers (CS# does not reach it): the calibration ends, its diagnosis says so
    "psram_dead": ("tb_updp11_psram", PSRAM, None, ["-Ptb_updp11_psram.DIES=2",
                                                    "-Ptb_updp11_psram.DEAD=1"]),
    "cache_h1": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.HALF=1"]),
    "cache_h2": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.HALF=2"]),
    "cache_1k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=1"]),
    "cache_2k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=2"]),
    "cache_32k": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.KB=32"]),
    "cache_18": ("tb_updp11_cache", CACHE, None, ["-Ptb_updp11_cache.PAW=18"]),
    # SD card SPI controller (separate block, not in the SoC yet)
    # Generic peripherals (phase 8)
    "gpio_8": ("tb_updp11_gpio", ["rtl/periph/updp11_gpio.v", "sim/tb/tb_updp11_gpio.v"], None,
               ["-Ptb_updp11_gpio.W=8"]),
    "gpio_16": ("tb_updp11_gpio", ["rtl/periph/updp11_gpio.v", "sim/tb/tb_updp11_gpio.v"], None,
                ["-Ptb_updp11_gpio.W=16"]),
    "timer": ("tb_updp11_timer", ["rtl/periph/updp11_timer.v", "sim/tb/tb_updp11_timer.v"], None, []),
    "spi_1": ("tb_updp11_spi", ["rtl/periph/updp11_spi.v", "sim/tb/tb_updp11_spi.v"], None,
              ["-Ptb_updp11_spi.NCS=1"]),
    "spi_4": ("tb_updp11_spi", ["rtl/periph/updp11_spi.v", "sim/tb/tb_updp11_spi.v"], None,
              ["-Ptb_updp11_spi.NCS=4"]),
    "i2c": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None, []),
    "i2c_div0": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None,
                 ["-Ptb_updp11_i2c.DIV=0"]),
    "i2c_stretch": ("tb_updp11_i2c", ["rtl/periph/updp11_i2c.v", "sim/tb/i2c_eeprom.v", "sim/tb/tb_updp11_i2c.v"], None,
                    ["-Ptb_updp11_i2c.STRETCH=2000"]),
    "vga": ("tb_updp11_vga", ["rtl/periph/updp11_vga.v", "sim/tb/tb_updp11_vga.v"], prep_vga, [],
            post_vga),
    # The GPU's picture: the bitmap from the VRAM (SDRAM model) with the text over it
    "gpu": ("tb_updp11_gpu", ["rtl/periph/updp11_sdram.v", "rtl/periph/updp11_vga.v",
                              "rtl/periph/updp11_gpu.v", "rtl/periph/updp11_blit.v",
                              "sim/tb/sdram_gw2ar.v",
                              "sim/tb/tb_updp11_gpu.v"], prep_gpu, [], post_gpu),
    # The GPU's blitter: random command streams against the reference (sim/gpu_ref.py)
    "blit": ("tb_updp11_blit", BLIT, lambda: prep_blit(1), [], lambda: post_blit(1)),
    "blit2": ("tb_updp11_blit", BLIT, lambda: prep_blit(2), [], lambda: post_blit(2)),
    # ... with DMAIN and DMAOUT too, on a model of the CPU's RAM with random waits
    "blit_dma": ("tb_updp11_blit", BLIT, lambda: prep_blit(3, True), [],
                 lambda: post_blit(3, True)),
    # The sound by samples: 8 voices from a memory, against the reference (sim/audio_ref.py)
    "audio": ("tb_updp11_audio", ["rtl/periph/updp11_audio.v", "sim/tb/tb_updp11_audio.v"],
              lambda: prep_audio(1), [], lambda: post_audio(1)),
    "audio2": ("tb_updp11_audio", ["rtl/periph/updp11_audio.v", "sim/tb/tb_updp11_audio.v"],
               lambda: prep_audio(2), [], lambda: post_audio(2)),
    # The sound by samples in the whole SoC: samples the GPU wrote, played (sim/tests_soc/audio_soc.s)
    "audio_soc": ("tb_soc_audio", "audio_soc", prep_audio_soc, [], post_audio_soc),
    # The GPU's DMA in the whole SoC: coherent with the cache (sim/tests_soc/gpu_dma.s)
    "gpu_dma": ("tb_soc_gpu", "gpu_dma", prep_gpu_dma, [], post_gpu_dma),
    # Python only: the emulator's GPU against the reference (random command streams)
    "emu_gpu": (None, [], None, [], post_emu_gpu),
    # Python and the emulator: its sound by samples plays audio_soc.s as the RTL does
    "emu_audio": (None, [], None, [], post_emu_audio),
    "emu_sample": (None, [], None, [], post_emu_sample),
    "exec": (None, [], None, [], post_exec),
    # files longer than a slot: the firmware, tools/sdcard.py and a banked executable over 64 KB
    "bigfile": (None, [], None, [], post_bigfile),
    "cc11": (None, [], None, [], post_cc11),
    # the same without the optimizer (cc11 -O0)
    "cc11_o0": (None, [], None, [], post_cc11_o0),
    # the same with -Os (cc11: the prologue by libcc11's __csvN)
    "cc11_os": (None, [], None, [], post_cc11_os),
    # the games built with -O0, -O and -Os: the same screens at the same frame
    "games_opt": (None, [], None, [], post_games_opt),
    # libcc11's float and double: its C model against the PC's FPU, fp.s against the PC on the model
    "softfp": (None, [], None, [], post_softfp),
    # C programs as executables: cc11's driver, run-time and C library in the emulator
    "cc11px": (None, [], None, [], post_cc11px),
    # picolibc built by cc11: its own tests and the evaluation's on the ISA model
    "picolibc": (None, [], None, [], post_picolibc),
    # Stardrift, the game of sw/games/stardrift, on the emulator's Tang Nano 20K: its demonstration
    "stardrift": (None, [], None, [], post_stardrift),
    # Gemfall, the game of sw/games/gemfall: one executable, the same game on the three boards
    "gemfall": (None, [], None, [], post_gemfall),
    # Crosstide, the game of sw/games/crosstide: one executable, the same game on the three boards
    "crosstide": (None, [], None, [], post_crosstide),
    # Salvo, the game of sw/games/salvo, in sextants: the same game on the three boards
    "salvo": (None, [], None, [], post_salvo),
    # Deepkeep, the game of sw/games/deepkeep: the same game on the three boards
    "deepkeep": (None, [], None, [], post_deepkeep),
    # Coil, the game of sw/games/coil: the same game on the Tang boards
    "coil": (None, [], None, [], post_coil),
    # Rebound, the game of sw/games/rebound, in sextants: the same game on the Tang boards
    "rebound": (None, [], None, [], post_rebound),
    # Orewander, the game of sw/games/orewander: its world in the extra memory, drawn by DMA
    "orewander": (None, [], None, [], post_orewander),
    # Reel, sw/demos/reel: a film in the extra memory (mapping, past 4 MB) played by the GPU's DMA
    "reel": (None, [], None, [], post_reel),
    # the native utilities of sw/utils (Files, Memory, System, Edit), run from the BASIC on the emulator
    "utils": (None, [], None, [], post_utils),
    # cc11 against GCC pdp11 (or clang for the MSP430, sim/oracle16.py) on 12 random C
    # programs (sim/cc11_diff.py: more with its options)
    "cc11_diff": (None, [], None, [], post_cc11_diff),
    # the same on 24 random programs of calls (sim/cc11_abi.py: parameters passed on,
    # structures, variadic functions, pointers to functions)
    "cc11_abi": (None, [], None, [], post_cc11_abi),
    # the same on 12 programs of csmith (sim/cc11_csmith.py: fetched and built)
    "cc11_csmith": (None, [], None, [], post_cc11_csmith),
    # c-testsuite and TinyCC's tests (sim/cc11_suites.py: fetched), known results in
    # sim/cc11_suites.txt; GCC's torture tests on request: cc11_torture
    "cc11_suites": (None, [], None, [], post_cc11_suites),
    "cc11_torture": (None, [], None, [], post_cc11_torture),
    "assets": (None, [], None, [], post_assets),
    "emu_gfx": (None, [], None, [], post_emu_gfx),
    # The same with a pixel clock of its own (25.2 MHz) and the system one at 50.4
    "vga_2clk": ("tb_updp11_vga", ["rtl/periph/updp11_vga.v", "sim/tb/tb_updp11_vga.v"], prep_vga,
                 ["-Ptb_updp11_vga.OWN=1"], post_vga),
    "sound": ("tb_updp11_sound", ["rtl/periph/updp11_sound.v", "sim/tb/tb_updp11_sound.v"], None, []),
    "sound_pre": ("tb_updp11_sound", ["rtl/periph/updp11_sound.v", "sim/tb/tb_updp11_sound.v"], None,
                  ["-Ptb_updp11_sound.PRE=2"]),
    "ps2": ("tb_updp11_ps2", ["rtl/periph/updp11_ps2.v", "sim/tb/tb_updp11_ps2.v"], None, []),
    "sdspi_hc": ("tb_updp11_sdspi", SDSPI, None, ["-Ptb_updp11_sdspi.HC=1"]),
    "sdspi_sc": ("tb_updp11_sdspi", SDSPI, None, ["-Ptb_updp11_sdspi.HC=0"]),
    "wb_dec_var": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=1"]),
    "wb_dec_fixed": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=0"]),
    "wb_dec_allvar": (DEC_TOP, DEC, None, [f"-P{DEC_TOP}.VAR2=1", f"-P{DEC_TOP}.VAR_ALL=1"]),
    # With a post check in Python
    "decode": ("tb_updp11_decode", DECODE, prep_decode, [], post_decode),
    "decode_noeis": ("tb_updp11_decode", DECODE, prep_decode_noeis, ["-Ptb_updp11_decode.HAS_EIS=0"],
                     post_decode),
    "core": ("tb_updp11_core", CORE_SRC, prep_core, [], post_core),
    "core_fast": ("tb_updp11_core", CORE_SRC, prep_core, ["-Ptb_updp11_core.FAST=1"], post_core),
    "directed": ("tb_updp11_core", CORE_SRC, prep_directed, [], post_directed),
    "directed_fast": ("tb_updp11_core", CORE_SRC, prep_directed, ["-Ptb_updp11_core.FAST=1"],
                      post_directed),
    "soc": ("tb_soc_pdp11", SOC_SRC, prep_soc, [], post_soc),
    # Our own diagnostics (tools/diag.py) on the core, in lockstep with the model
    "diag": ("tb_updp11_core", CORE_U_SRC, prep_diag,
             ["-DUNIFIED", "-Ptb_updp11_core.FAST=1", "-Ptb_updp11_core.MAX_CYC=3000000"], post_diag),
    "diag_irq": ("tb_soc_pdp11", SOC_SRC, prep_intr, [], post_intr),
    # C programs (GCC pdp11-aout, tools/cc.py) on the model and on the core, with and without EIS
    "gcc": ("tb_updp11_core", CORE_U_SRC, prep_c,
            ["-DUNIFIED", "-Ptb_updp11_core.FAST=1", "-Ptb_updp11_core.MAX_CYC=2000000"], post_c),
    "soc_dbg": ("tb_soc_dbg", SOC_SRC[:-1] + ["sim/tb/tb_soc_dbg.v"], prep_soc_dbg, [], post_soc_dbg),
    # SoC with the RAM in the serial SRAM (23AA02M model) and the cache
    "soc_sram": ("tb_soc_pdp11", SOC_SRC, prep_soc, ["-Ptb_soc_pdp11.HAS_SRAM=1"], post_soc),
    "soc_dbg_sram": ("tb_soc_dbg", SOC_SRC[:-1] + ["sim/tb/tb_soc_dbg.v"], prep_soc_dbg,
                     ["-Ptb_soc_dbg.HAS_SRAM=1"], post_soc_dbg),
    # The same with a 1 KB cache (more misses)
    "soc_sram_1k": ("tb_soc_pdp11", SOC_SRC, prep_soc,
                    ["-Ptb_soc_pdp11.HAS_SRAM=1", "-Ptb_soc_pdp11.CACHE_KB=1"], post_soc),
    # SoC generator: the generated output is up to date and a SoC with all the
    # peripherals (sim/socs/full.toml) passes sim/tests_soc/peripherals.s
    "socgen": ("tb_soc_perif", None, prep_socgen, [], post_socgen),
    # Mapping registers (updp11_map) with the serial SRAM: 18 bits, 248 KB of RAM
    "mapping": ("tb_soc_mapping", "mapping", prep_mapping, [], post_mapping),
    "mapping22": ("tb_soc_mapping", "mapping22", prep_mapping22, ["-DPSRAM22"], post_mapping),
    # 23 bits (MAPX) and the two PSRAM dies: 8184 KB of RAM
    "mapping23": ("tb_soc_mapping", "mapping23", prep_mapping23, ["-DPSRAM22", "-DPSRAM23"],
                  post_mapping),
    # 23 bits and the SDRAM of the Tang Nano 20K (its model, 8 MB)
    "mapping_sdram": ("tb_soc_mapping", "mapping_sdram", prep_mapping_sdram, ["-DSDRAM23"],
                      post_mapping),
    # Software SD (sw/c/lib/sd.c) through the SPI of a generated SoC (needs the C toolchain)
    "sd_hc": ("tb_soc_sd", "sd", prep_sd, ["-Ptb_soc_sd.HC=1"], post_sd_hc),
    "sd_sc": ("tb_soc_sd", "sd", prep_sd, ["-Ptb_soc_sd.HC=0"], post_sd_sc),
    # Boot from the flash (ROM sw/monitor/boot.s) on a test SoC (sim/socs/flashboot.toml)
    "flash": ("tb_soc_flash", "flash", prep_flash, [], post_flash),
    # The boot image (the BASIC, sw/basic + sw/libsys): console on the screen and the keyboard,
    # on the Tang Nano 9K SoC: the RAM in the PSRAM (model), the firmware at 0
    "firmware_tang9k": ("tb_firmware", "firmware_tang9k", prep_firmware_tang9k, ["-DTANG9K"],
                        post_firmware_tang9k),
    "firmware_tang20k": ("tb_firmware", "firmware_tang20k", prep_firmware_tang20k, ["-DTANG20K"],
                         post_firmware_tang20k),
    # ... on the Tang Primer 20K SoC: the RAM in the DDR3 (a model of its controller's user side)
    "firmware_primer20k": ("tb_firmware", "firmware_primer20k", prep_firmware_primer20k,
                           ["-DPRIMER20K"], post_firmware_primer20k),
    # Python only: tools/load.py against the monitor on the ISA model
    "load": (None, [], None, [], post_load),
    # Python only: the firmware BASIC on the Tang Nano 9K model (sim/tang9k_model.py)
    "basic": (None, [], None, [], post_basic),
    # The assembler's features (as11, toolchain/src/as11.c, through tools/asm11.py)
    "asm": (None, [], None, [], post_asm),
    # The assembler that runs on the machine (sw/utils/asm), on the PC, against as11
    "asm_native": (None, [], None, [], post_asm_native),
    # Objects, the linker and the librarian (as11 -o, ld11, ar11)
    "ld": (None, [], None, [], post_ld),
    # Python only: the 6502 emulator, and the 6502 -> PDP-11 converter against it
    "m6502": (None, [], None, [], post_m6502),
    "conv6502": (None, [], None, [], post_conv6502),
    # Python and the host C compiler: the emulator CPU (emu/) in lockstep with the model
    "emu": (None, [], None, [], post_emu),
    "gui": (None, [], None, [], post_gui),
    # HDMI output (rtl/periph/updp11_hdmi_out.v) with the VGA, against a modelled sink
    "hdmi": ("tb_updp11_hdmi", ["rtl/periph/updp11_vga.v", "rtl/periph/updp11_hdmi_out.v",
                                "sim/tb/tb_updp11_hdmi.v"], prep_hdmi, ["-g2012"]),
    # The emulator's cycle model (exact mode) against the RTL, cycle by cycle
    "cc": (None, [], None, [], post_cc),
 # The DDR3 controller of rtl/ddr3 (Gowin GW2A) on Gowin's models of its primitives
    # (from the installed IDE: skipped without it; sim/gowin_sim.py) against a model of a
    # DDR3: random reads and writes on its user's side (ddr3), and uPDP-11's four clients
    # at once through its adapter (ddr3_updp11). Slow (minutes): only when named.
    "ddr3": ("tb_ddr3_gw2a", ("gowin",) + DDR3_SRC + ("sim/tb/tb_ddr3_gw2a.v",), None,
             ["-g2012"]),
    "ddr3_updp11": ("tb_ddr3_updp11", ("gowin",) + DDR3_SRC + ("sim/tb/tb_ddr3_updp11.v",),
                    None, ["-g2012"]),
    # Same tests with updp11_core_unified (a single bus port)
    "unified_core": ("tb_updp11_core", CORE_U_SRC, prep_core, ["-DUNIFIED"], post_core),
    "unified_core_fast": ("tb_updp11_core", CORE_U_SRC, prep_core,
                          ["-DUNIFIED", "-Ptb_updp11_core.FAST=1"], post_core),
    "unified_directed": ("tb_updp11_core", CORE_U_SRC, prep_directed, ["-DUNIFIED"], post_directed),
    "unified_directed_fast": ("tb_updp11_core", CORE_U_SRC, prep_directed,
                              ["-DUNIFIED", "-Ptb_updp11_core.FAST=1"], post_directed),
}

# Unpublished local tests: private/tests.py (ignored by git) may define
# tests(env) -> {name: (top, sources, preparation, arguments, check)},
# with this module as env (BUILD, CORE_U_SRC...).
_LOCAL = os.path.join(ROOT, "private", "tests.py")
if os.path.isfile(_LOCAL):
    import importlib.util
    _spec = importlib.util.spec_from_file_location("local_tests", _LOCAL)
    _mod = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(_mod)
    TESTS.update(_mod.tests(sys.modules[__name__]))


def run(name):
    top, srcs, prep, extra = TESTS[name][:4]
    post = TESTS[name][4] if len(TESTS[name]) > 4 else None
    os.makedirs(BUILD, exist_ok=True)
    if top is None:                     # Python-only test
        return post()
    # The preparation runs before compiling: it may generate sources (socgen)
    args = prep() if prep else []
    if args is None:
        return False
    out = os.path.join(BUILD, name + ".vvp")
    cmd = ["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-DSIMULATION",
           "-I", CORE, "-s", top, "-o", out] + extra
    if srcs is None:                    # sources of a SoC generated by the preparation
        import socgen_check
        srcs = socgen_check.sources()
    elif srcs in ("mapping22", "mapping23"):
        import socgen_check
        srcs = socgen_check.map_sources(int(srcs[-2:]))
    elif srcs == "mapping_sdram":
        import socgen_check
        srcs = socgen_check.map_sources("sdram")
    elif srcs == "mapping":
        import socgen_check
        srcs = socgen_check.map_sources()
    elif srcs == "sd":
        import sd_check
        srcs = sd_check.sources()
    elif srcs == "flash":
        import flash_check
        srcs = flash_check.sources()
    elif srcs == "audio_soc":
        import socgen_check
        srcs = socgen_check.audio_sources()
    elif srcs == "gpu_dma":
        import socgen_check
        srcs = socgen_check.gpu_sources()
    elif srcs == "firmware_primer20k":
        import firmware_check
        srcs = firmware_check.sources("primer20k")
    elif srcs == "firmware_tang20k":
        import firmware_check
        srcs = firmware_check.sources("tang20k")
    elif srcs == "firmware_tang9k":
        import firmware_check
        srcs = firmware_check.sources("tang9k")
    elif isinstance(srcs, tuple) and srcs[0] == "gowin":
        import gowin_sim
        prim = gowin_sim.prim_fast(BUILD)
        if prim is None:
            print("no Gowin IDE (its simulation models): skipped")
            return None
        srcs = list(srcs[1:]) + [os.path.relpath(prim, ROOT)]
        cmd.remove("-Wall")             # (Gowin's models: many)
    cmd += [os.path.join(ROOT, s) for s in srcs]
    comp = subprocess.run(cmd, capture_output=True, text=True)
    if comp.returncode != 0:
        print(comp.stdout + comp.stderr)
        return False
    if comp.stderr.strip():
        print(comp.stderr.strip())
    res = subprocess.run(["vvp", "-n", out] + args, capture_output=True, text=True, cwd=BUILD)
    text = res.stdout.strip()
    print(text)
    if "FAIL" in text:
        return False
    if post:
        return post()
    return "PASS" in text


# Tests that need the C toolchain (optional, docs/c.md): skipped without it
NEEDS_CC = {"gcc", "sd_hc", "sd_sc"}
_cc_ok = None


def cc_available():
    global _cc_ok
    if _cc_ok is None:
        sys.path.insert(0, os.path.join(ROOT, "tools"))
        import cc
        _cc_ok = cc.available()
    return _cc_ok


# Tests run only when named, by their whole name (too slow for every run)
ON_REQUEST = {"ddr3", "ddr3_updp11", "cc11_torture"}

# Long tests first, to spread the parallel work better
SLOW = ["ddr3_updp11", "ddr3", "cc11_torture", "cc11_suites", "games_opt", "diag", "gcc", "firmware_tang9k", "firmware_tang20k", "firmware_primer20k", "maindec", "unified_core", "core", "unified_directed",
        "directed", "flash", "soc_sram_1k", "soc_sram", "soc_dbg_sram", "sd_hc", "sd_sc",
        "socgen", "mapping", "diag_irq", "basic", "emu", "cc"]


def run_parallel(names, jobs):
    """Each test in its own process and directory (sim/build/j/<test>)."""
    import subprocess
    import time
    from concurrent.futures import ThreadPoolExecutor, as_completed

    def child(n):
        t0 = time.time()
        d = os.path.join(BUILD, "j", n)
        p = subprocess.run([sys.executable, os.path.abspath(__file__), "--build", d, n],
                           capture_output=True, text=True, cwd=ROOT)
        out = p.stdout + p.stderr
        ok = None if f"SKIP {n}" in out else p.returncode == 0
        return n, ok, out, time.time() - t0

    order = [n for n in SLOW if n in names] + [n for n in names if n not in SLOW]
    results, times = {}, {}
    print(f"{len(order)} tests, {jobs} at a time")
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        futs = [ex.submit(child, n) for n in order]
        for f in as_completed(futs):
            n, ok, out, dt = f.result()
            results[n], times[n] = ok, dt
            label = "SKIP" if ok is None else "OK  " if ok else "FAIL"
            body = out.split(f"\n\n{label} {n}")[0]       # without the child's summary
            print(body.rstrip())
            print(f"-- {n}: {label.strip()} ({dt:.0f} s)",
                  flush=True)
    print()
    for n in names:
        ok = results[n]
        print(f"{'SKIP' if ok is None else 'OK  ' if ok else 'FAIL'} {n} ({times[n]:.0f} s)")
    return 0 if all(ok is not False for ok in results.values()) else 1


def main():
    """run.py [-j N] [test...]: without -j, as many tests at a time as cores (-j 1: serially)."""
    global BUILD
    args = sys.argv[1:]
    jobs = os.cpu_count() or 1
    child = args[:1] == ["--build"]
    if child:                               # child process of run_parallel: one test, by its name
        BUILD = os.path.abspath(args[1])
        args = args[2:]
        jobs = 1
    if args and args[0].startswith("-j"):
        if args[0] == "-j":
            jobs, args = int(args[1]), args[2:]
        else:
            jobs, args = int(args[0][2:]), args[1:]
    names = []
    for arg in args or [t for t in TESTS if t not in ON_REQUEST]:
        match = [t for t in TESTS if t == arg or (not child and t.startswith(arg)
                                                  and t not in ON_REQUEST)]
        if not match:
            print(f"Unknown test: {arg} (available: {', '.join(TESTS)})")
            return 2
        names += [m for m in match if m not in names]
    if jobs > 1 and len(names) > 1:
        return run_parallel(names, jobs)
    results = {}
    for n in names:
        print(f"== {n}", flush=True)
        if n in NEEDS_CC and not cc_available():
            print("no C toolchain (optional; docs/c.md section 2): skipped")
            results[n] = None
            continue
        results[n] = run(n)
    print()
    for n, ok in results.items():
        print(f"{'SKIP' if ok is None else 'OK  ' if ok else 'FAIL'} {n}")
    return 0 if all(ok is not False for ok in results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
