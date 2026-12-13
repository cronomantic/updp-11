"""libsys's entries as C functions for cc11 (docs/cc11.md section 5).

Each entry of libsys (docs/libsys.md) becomes a C function of the same name
(but puts -> p_puts, edline -> p_edline, exec -> sys_exec, exit -> sys_exit,
st_sname -> st_name): a stub of 8 bytes or so, jsr r1,__sysc and a
descriptor (sw/cc11/libc/sys.s): the entry, where each C argument goes (R0-R3),
or R0 the address of an argument block (consecutive arguments, as libsys's
blocks), or a file name (a C string, through st_sname first), and what comes
back:
  int     R0 (or R1)
  c       1 if libsys says "no" (C = 1: not found, Esc pressed...), else 0
  int_c   R0 (or R1), or -1 when libsys says "no" (errno is not touched)
  void    nothing
An error of libsys (sys_err) makes the function return -1 and sets errno to
its C name (sw/cc11/libc/sys.s: ER_FULL is ENOSPC, ER_MEM ENOMEM...).

  write_header(path)         sw/cc11/include/libsys.h (in the repository)
  write_stubs(dir) -> [path] a .s for each entry (one object each: a program
                             takes only the entries it calls, and their modules)

  python tools/libsys_c.py   writes sw/cc11/include/libsys.h
"""
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
HEADER = os.path.join(ROOT, "sw", "cc11", "include", "libsys.h")

NAME, R1 = "name", "r1"         # flags: a file name first; the result in R1

# (C name, libsys entry or None, return type, arguments, registers (one per
#  argument: 0-3, or - in a block / the name), result, flags, block's first
#  argument or None, comment)
ENTRIES = [
    ("console", None),
    ("p_init", "p_init", "void", [], "", "void", (), None, "the screen cleared, the cursor at the top"),
    ("p_putc", "p_putc", "void", ["int c"], "0", "void", (), None,
     "a character (00-0F: commands, docs/firmware.md)"),
    ("p_puts", "puts", "void", ["const char *s"], "0", "void", (), None, "a string"),
    ("p_edline", "edline", "int", ["char *buf"], "0", "int", (), None,
     "edits a line in buf (81 bytes) until Enter -> its length"),
    ("keyboard", None),
    ("k_init", "k_init", "void", [], "", "void", (), None, "the buffer empty (crt0 does it)"),
    ("k_getc", "k_getc", "int", [], "", "int", (), None, "waits for a key"),
    ("k_key", "k_key", "int", [], "", "int_c", (), None, "a key, or -1 if there is none"),
    ("extra memory", None),
    ("xm_init", "xm_init", "void", [], "", "void", (), None, "the mapping on (crt0 does it)"),
    ("xm_bank", "xm_bank", "int", ["int bank"], "0", "void", (), None,
     "the bank for xm_peek...; -1: none (ER_VALUE past the last one)"),
    ("xm_peek", "xm_peek", "int", ["unsigned addr"], "0", "int", (), None, "a byte of the bank"),
    ("xm_deek", "xm_deek", "int", ["unsigned addr"], "0", "int", (), None,
     "a word of the bank (ER_BUS: an odd address)"),
    ("xm_poke", "xm_poke", "int", ["unsigned addr", "int value"], "01", "void", (), None, "a byte"),
    ("xm_doke", "xm_doke", "int", ["unsigned addr", "int value"], "01", "void", (), None, "a word"),
    ("xm_win", "xm_win", "int", ["int frame"], "0", "void", (), None, "that frame on page 5"),
    ("xm_off", "xm_off", "void", [], "", "void", (), None, "page 5 back"),
    ("xm_free", "xm_free", "unsigned", [], "", "int", (), None,
     "the free 512-byte blocks under the big arrays"),
    ("sound", None),
    ("snd_init", "snd_init", "void", [], "", "void", (), None, "the music queue empty"),
    ("snd_stop", "snd_stop", "void", [], "", "void", (), None, "silence"),
    ("snd_tone", "snd_tone", "int", ["int hz", "int volume", "int frames"], "012", "c", (), None,
     "a tone of 1/60 s frames (0: it keeps sounding) -> 1 if Esc cut it short"),
    ("snd_play", "snd_play", "int", ["const char *mml", "int len"], "01", "c", (), None,
     "MML of PLAY (docs/basic.md), queued -> 1 if Esc was pressed"),
    ("snd_left", "snd_left", "int", [], "", "int", (), None, "the queue entries left"),
    ("graphics (only with a GPU)", None),
    ("g_init", "g_init", "void", [], "", "void", (), None, "page 0 drawn, the clip to it"),
    ("g_screen", "g_screen", "int", ["int mode", "int background"], "01", "void", (), None,
     "mode 0-2, the text's background 0-15 (-1: COLOR's)"),
    ("g_page", "g_page", "int", ["int draw", "int visible"], "01", "void", (), None,
     "the drawing page 0-3, the visible one (-1: as it is)"),
    ("g_clip", "g_clip", "int", ["int x0", "int y0", "int x1", "int y1"], "0123", "void", (), None, ""),
    ("g_unclip", "g_unclip", "void", [], "", "void", (), None, "the whole page"),
    ("g_reclip", "g_reclip", "void", [], "", "void", (), None, ""),
    ("g_clipall", "g_clipall", "void", [], "", "void", (), None, "the whole VRAM"),
    ("g_palette", "g_palette", "int", ["int colour", "int red", "int green", "int blue"], "0123", "void",
     (), None, "0-255 each"),
    ("g_cls", "g_cls", "int", ["int colour"], "0", "void", (), None, "the page, inside the clip"),
    ("g_pset", "g_pset", "int", ["int x", "int y", "int colour"], "012", "void", (), None, ""),
    ("g_line", "g_line", "int", ["int x1", "int y1", "int x2", "int y2", "int colour"], "-----", "void",
     (), 0, ""),
    ("g_box", "g_box", "int", ["int x", "int y", "int w", "int h", "int colour"], "-----", "void", (), 0,
     "filled"),
    ("g_circle", "g_circle", "int", ["int x", "int y", "int r", "int colour"], "0123", "void", (), None,
     "Esc stops it"),
    ("g_blit", "g_blit", "int", ["int sx", "int sy", "int dx", "int dy", "int w", "int h", "int flags"],
     "-------", "void", (), 0, ""),
    ("g_tilemap", "g_tilemap", "int", ["int mx", "int my", "int sx", "int sy", "int dx", "int dy", "int w",
                                       "int h", "int ox", "int oy", "int t"], "-----------", "void", (), 0,
     "t 8 or 16"),
    ("g_tput", "g_tput", "int", ["int x", "int y", "int entry"], "012", "void", (), None, "x, y in the VRAM"),
    ("g_paint", "g_paint", "int", ["int x", "int y", "int colour", "int border", "void *scratch",
                                   "void *scratch_end"], "----12", "void", (), 0,
     "border -1: the area's colour; ER_MEM if the scratch runs out"),
    ("g_pixel", "g_pixel", "int", ["int x", "int y"], "01", "int", (), None, "its colour"),
    ("g_show", "g_show", "int", ["int x", "int y"], "01", "void", (), None, "x, y in the VRAM"),
    ("g_vsync", "g_vsync", "int", [], "", "c", (), None, "the next frame, the drawing done -> 1 if Esc"),
    ("g_fence", "g_fence", "int", [], "", "c", (), None, "the drawing done -> 1 if Esc"),
    ("g_load", "g_load", "int", ["const char *name", "int x", "int y", "int w"], "----", "c", (NAME,), 1,
     "the file's bytes to the VRAM in rows of w -> 1 if there is no such file"),
    ("g_save", "g_save", "int", ["const char *name", "int x", "int y", "int w", "int h"], "-----", "void",
     (NAME,), 1, "a data file with that rectangle"),
    ("g_pload", "g_pload", "int", ["const char *name"], "-", "c", (NAME,), None,
     "the palette from the file -> 1 if there is no such file"),
    ("g_psave", "g_psave", "int", ["const char *name", "int first", "int count"], "-01", "void", (NAME,), None,
     "the palette's colours to a data file"),
    ("samples (only with the audio device)", None),
    ("sm_new", "sm_new", "void", [], "", "void", (), None, "the table empty, the voices stopped"),
    ("sm_load", "sm_load", "int", ["const char *name", "int sample", "int hz"], "-01", "c", (NAME,), None,
     "-> 1 if there is no such file"),
    ("sm_play", "sm_play", "int", ["int voice", "int sample", "int volume", "int pan", "int loop"], "-----",
     "void", (), 0, "volume 0-15, pan -7-7"),
    ("sm_stop", "sm_stop", "int", ["int voice"], "0", "void", (), None, "-1: all"),
    ("sm_vol", "sm_vol", "int", ["int voice", "int volume", "int pan"], "012", "void", (), None, ""),
    ("sm_rate", "sm_rate", "int", ["int voice", "int hz"], "01", "void", (), None, ""),
    ("sm_busy", "sm_busy", "int", ["int voice"], "0", "int", (), None, "1 while it plays"),
    ("programs (docs/loader.md)", None),
    ("sys_exec", "exec", "int", ["const char *name"], "-", "int_c", (NAME,), None,
     "runs the executable -> its exit code, or -1 if there is no such file"),
    ("sys_exit", "exit", "void", ["int code"], "0", "void", (), None,
     "back to the program that ran this one (exit() flushes the files first)"),
    ("sys_blk", "sys_blk", "int", [], "", "c", (), None, "0 if exec started this program"),
    ("files: the stream of stcore (sw/libsys/stcore.s; open() and fopen() use them)", None),
    ("st_name", None, "int", ["const char *name"], "-", "void", (NAME,), None,
     "stname and the device: [SD:|RAM:]NAME"),
    ("st_ready", "st_ready", "int", [], "", "void", (), None, ""),
    ("st_find", "st_find", "int", [], "", "int_c", (R1,), None,
     "the slot of the file stname (its header in hdbuf), or -1 if it is not there"),
    ("st_create", "st_create", "int", [], "", "int", (R1,), None, "the slot to write stname in"),
    ("st_kill", "st_kill", "int", ["int slot"], "1", "void", (), None,
     "the file at that slot (st_find's) goes, its header in hdbuf"),
    ("st_setlen", "st_setlen", "void", [], "", "void", (), None,
     "st_len and st_lenh from the header in hdbuf (before st_ropen)"),
    ("st_ropen", "st_ropen", "int", [], "", "void", (), None,
     "reading the slot st_slot (st_len and st_lenh set)"),
    ("st_getc", "st_getc", "int", [], "", "int_c", (), None, "a byte, or -1 at the end"),
    ("st_rclose", "st_rclose", "int", [], "", "void", (), None, ""),
    ("st_wopen", "st_wopen", "int", [], "", "void", (), None, "writing the slot st_slot"),
    ("st_putc", "st_putc", "int", ["int c"], "0", "void", (), None, ""),
    ("st_wclose", "st_wclose", "int", [], "", "void", (), None,
     "the header with stname, the length and the sum"),
    ("st_nslots", "st_nslots", "int", [], "", "int", (), None,
     "the slots of the flash or the SD (st_dev)"),
    ("st_hdr", "st_hdr", "int", ["int slot"], "1", "void", (), None,
     "the header of that slot (RAM: its block) into hdbuf"),
    ("st_used", "st_used", "int", [], "", "c", (), None,
     "0 if hdbuf is a file's header (st_ftype its type), 1 if the slot is free"),
    ("st_next", "st_next", "int", ["int slot"], "1", "int", (R1,), None,
     "the slot after that one, whose header is in hdbuf: past all the slots of a file"),
    ("rd_next", "rd_next", "int", ["int block"], "1", "int", (R1,), None,
     "RAM: the block after the file whose header (at block) is in hdbuf"),
]

# libsys's variables, as C ones (their symbols, as as11 folds them)
VARIABLES = [
    ("int", "st_slot", ""), ("unsigned", "st_len", "the length of the file to read"),
    ("unsigned", "st_lenh", "its high word (a file longer than a slot)"),
    ("unsigned", "st_sum", "the sum of the bytes read or written"),
    ("int", "st_ftype", "the type st_find saw: 0 program, 1 data, 2 executable"),
    ("int", "st_wtype", "the type st_wclose writes"), ("int", "st_aux1", ""), ("int", "st_aux2", ""),
    ("unsigned char", "hdbuf[]", "the header st_find read"), ("char", "stname[]", ""),
    ("int", "crow", "the cursor"), ("int", "ccol", ""), ("int", "color", ""),
    ("int", "kb_break", "Esc or Ctrl+C seen"), ("int", "kb_layout", "0 Spanish, 1 US"),
    ("int", "bank", ""), ("int", "rd_top", ""),
    ("int", "st_dev", "the device of st_name: 0 flash, 1 SD, 2 RAM"),
]

RESULTS = {"int": 0, "c": 1, "int_c": 2, "void": 3}


def descriptor(e):
    """(flags, the registers' bytes) of an entry: flags bits 0-1 the result, 2 a
    name, 3 R1, 4 a block, 5-7 its first argument."""
    cname, entry, ret, args, regs, res, flags, block, _ = e
    f = RESULTS[res] | (4 if NAME in flags else 0) | (8 if R1 in flags else 0)
    if block is not None:
        f |= 16 | block << 5
    return f, [4 if r == "-" else int(r) for r in regs]


def stub(e):
    cname, entry, *_ = e
    f, regs = descriptor(e)
    target = entry.upper() if entry else "0"
    lines = [f"; {cname}: libsys's {entry or 'st_sname'} (generated by tools/libsys_c.py: do not edit)",
             "        .case", "        .text",
             f"        .globl  _{cname}, __sysc" + (f", {entry.upper()}" if entry else "") +
             (", ST_SNAME" if NAME in e[6] else ""),
             f"_{cname}: jsr     r1,__sysc",
             f"        .word   {target}",
             f"        .byte   {f}., {len(regs)}." + "".join(f", {r}." for r in regs),
             "        .even", ""]
    return "\n".join(lines)


def write_stubs(d):
    os.makedirs(d, exist_ok=True)
    paths = []
    for e in ENTRIES:
        if len(e) == 2:
            continue
        p = os.path.join(d, f"sys_{e[0]}.s")
        with open(p, "w", newline="\n") as f:
            f.write(stub(e))
        paths.append(p)
    return paths


def write_header(path=HEADER):
    out = ["/* libsys.h - libsys's entries as C functions (cc11, docs/cc11.md section 5)",
           " *",
           " * GENERATED by tools/libsys_c.py from its table: do not edit by hand.",
           " * docs/libsys.md says what each does. An error of libsys makes the",
           " * function return -1 and sets errno (ER_FULL is ENOSPC...); a \"no\" of",
           " * libsys (C = 1) is 1 for those that return it, or -1 for those that",
           " * return a value (errno untouched).",
           " */",
           "#ifndef LIBSYS_H", "#define LIBSYS_H", ""]
    for e in ENTRIES:
        if len(e) == 2:
            out += ["", f"/* {e[0]} */"]
            continue
        cname, entry, ret, args, regs, res, flags, block, comment = e
        decl = f"{ret} {cname}({', '.join(args) or 'void'});"
        out.append(f"{decl:<62}{'/* ' + comment + ' */' if comment else ''}".rstrip())
    out += ["", "/* libsys's variables */"]
    for ty, name, comment in VARIABLES:
        sym = name.rstrip("[]").upper()
        decl = f'extern {ty} {name} __asm__("{sym}");'
        out.append(f"{decl:<62}{'/* ' + comment + ' */' if comment else ''}".rstrip())
    out += ["", "#endif", ""]
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(out))
    return path


if __name__ == "__main__":
    print(write_header())
    sys.exit(0)
