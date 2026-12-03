"""Gowin's simulation models (GW2A), from the installed IDE, for the DDR3 tests.

The models are Gowin's (simlib/gw2a/prim_sim.v of the Gowin IDE): nothing of
them is kept in this repository. prim_fast(dir) writes a copy into dir with one
change, made here each time: the DQS block's three delay lines (255 taps of 25
ps each, chained as one vector, which Icarus re-evaluates whole at every tap:
about 100 s of the host per simulated microsecond) become one delay each, the
same length (transport). Everything else is Gowin's text as it is.

Returns the path of the copy, or None when the Gowin IDE is not installed (the
tests that need it are then skipped).
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

BEGIN = "/*********** DQSW/DQSR gen_delay begin *************/"
END = "/************* DQSW/DQSR gen_delay end ************/"

FAST = """// (uPDP-11's sim/gowin_sim.py: the three delay lines as one delay each)
reg dqsw0_dl, dqsw90_dl, dqsr90_dl;
always @(fclk_in) dqsw0_dl <= #(0.025 * WSTEP) fclk_in;
always @(fclk_in) dqsw90_dl <= #(0.025 * wstep_reg) fclk_in;
always @(dqs_r_clean) dqsr90_dl <= #(0.025 * rstep_reg) dqs_r_clean;

wire DQSW90;
assign DQSW0 = (DQS_MODE == "X1") ? fclk_in : (WSTEP == 0) ? fclk_in : dqsw0_dl;
assign DQSW90 = (wstep_reg == 0) ? fclk_in : dqsw90_dl;
assign DQSW270 = ~DQSW90;
assign DQSR90 = (rstep_reg == 0) ? dqs_r_clean : dqsr90_dl;
"""

# what the replaced block must contain (or the model is not the one this was made for)
MUST = ("dqsw0_dly_in[WSTEP]", "dqsw270_dly_in[wstep_reg]", "dqsr90_dly_in[rstep_reg]",
        "assign DQSW270 = ~DQSW90;", "#0.025")


def prim_sim():
    """The installed prim_sim.v for the GW2A, or None."""
    try:
        import gowin_build
        home = gowin_build.gowin_home()
    except (Exception, SystemExit):
        return None
    for p in (os.path.join(home, "simlib", "gw2a", "prim_sim.v"),      # (home: the IDE folder)
              os.path.join(home, "IDE", "simlib", "gw2a", "prim_sim.v")):
        if os.path.isfile(p):
            return p
    return None


def prim_fast(d):
    src = prim_sim()
    if not src:
        return None
    s = open(src, encoding="latin-1").read().replace("\r\n", "\n")
    if s.count(BEGIN) != 1 or s.count(END) != 1:
        raise SystemExit("gowin_sim: this prim_sim.v's DQS is not the one expected")
    i, j = s.index(BEGIN) + len(BEGIN), s.index(END)
    for m in MUST:
        if m not in s[i:j]:
            raise SystemExit(f"gowin_sim: the DQS delay lines are not as expected ({m})")
    os.makedirs(d, exist_ok=True)
    out = os.path.join(d, "prim_sim_fast.v")
    open(out, "w", encoding="latin-1", newline="\n").write(s[:i] + "\n" + FAST + s[j:])
    return out
