"""A shortcut for development: builds what the uPDP-11 emulator (emu/) needs
and starts it on a machine profile. The emulator does not need it: it takes
the profile (updp11emu tang20k, or the desktop application's Machine >
Profile menu) and reads its compiled images by itself (docs/emu.md).

Usage:
  python tools/emu.py [profile] [emulator options]
  python tools/emu.py --gui [profile] [options]     the desktop application

profile: a machine file (.emu), or the name of one in emu/socs/ (tang9k,
tang20k, primer20k, pdp11_classic); tang9k by default. The launcher:
  1. builds the emulator (emu/build/) with the host C compiler, if a source
     is newer than the executable;
  2. builds the profile's compiled images if a source is newer
     (tools/images.py: build/<profile>/: the ROM, the font, the firmware);
  3. runs it; the other options go to the emulator (see emu/src/main.c):
     --input FILE, --type TEXT, --tcp PORT, --seconds S, --fast, --swr N, --stats,
     --rom FILE, --font FILE, --flash FILE, --sd FILE (instead of the
     profile's); --nosd: empty slot; --debug, --sym FILE, --prof [N] (the
     debugger: docs/emu.md);
     --keys TEXT: types TEXT on the PS/2 keyboard (Spanish layout, the
     firmware's default; "\\n" or a line end is Enter, and waits 300 ms; it
     starts after 0.9 s); --program FILE.bas: a BASIC program the same way
     (NEW, its lines and RUN).

With --gui it builds and starts the desktop application instead (emu/gui,
Qt 6 and SDL3, with CMake; on Windows from MSYS2 ucrt64, with the DLLs it
needs copied next to it, so that it also starts by itself); without a
profile, the one of the last time, with the images of all of them up to
date. Its options: see emu/gui/main.cpp.

The tests use prepare(): the images built into a directory of their own and
passed explicitly.

The console is this terminal; Ctrl-E ends the emulation. See docs/emu.md.
"""
import glob
import os
import shutil
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
EMU = os.path.join(ROOT, "emu")
BUILD = os.path.join(EMU, "build")
SOURCES = ["cpu.c", "config.c", "machine.c", "devices.c", "periph.c", "serial.c", "storage.c",
           "board.c", "dis.c", "debug.c", "term.c", "main.c", "machine_exact.c",
           "cc_fetch.c", "cc_decode.c", "cc_core.c", "cc_mem.c", "ctime.c", "ct_table.c",
           "netcon.c", "profile.c"]
LIBS = ["-lws2_32"] if os.name == "nt" else []     # (netcon.c: the sockets of --tcp)
SDL_SOURCES = ["frontend.c"]
MSYS_GCC = r"C:\msys64\ucrt64\bin\gcc.exe"
EXE = os.path.join(BUILD, "updp11emu" + (".exe" if os.name == "nt" else ""))
GUI_BUILD = os.path.join(BUILD, "gui")
GUI_EXE = os.path.join(GUI_BUILD, "updp11gui" + (".exe" if os.name == "nt" else ""))
MSYS_BIN = r"C:\msys64\ucrt64\bin"

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from buildlock import one_at_a_time  # noqa: E402


def compiler():
    """Host C compiler: $CC, MSYS2 ucrt64 gcc, or gcc/cc/clang in the PATH."""
    for c in (os.environ.get("CC"), MSYS_GCC if os.path.isfile(MSYS_GCC) else None,
              shutil.which("gcc"), shutil.which("cc"), shutil.which("clang")):
        if c:
            return c
    return None


def imports(path):
    """The DLLs an executable or DLL imports (objdump of MSYS2 ucrt64)."""
    objdump = os.path.join(MSYS_BIN, "objdump.exe")
    if not os.path.isfile(objdump):
        return []
    out = subprocess.run([objdump, "-p", path], capture_output=True, text=True).stdout
    return [ln.split("DLL Name:")[1].strip() for ln in out.splitlines() if "DLL Name:" in ln]


def copy_dlls(bindir, name, dest, seen=None):
    """Copies a DLL of the compiler's directory and, recursively, the ones it
    imports from there, next to the emulator: otherwise Windows may load
    another program's copy from the PATH (an incompatible libiconv-2.dll cut
    SDL's window titles in half)."""
    seen = set() if seen is None else seen
    src = os.path.join(bindir, name)
    if name.lower() in seen or not os.path.isfile(src):
        return
    seen.add(name.lower())
    shutil.copy2(src, dest)
    objdump = os.path.join(bindir, "objdump.exe")
    if not os.path.isfile(objdump):
        return
    out = subprocess.run([objdump, "-p", src], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "DLL Name:" in line:
            copy_dlls(bindir, line.split("DLL Name:")[1].strip(), dest, seen)


@one_at_a_time(lambda quiet=False, exe=EXE, sdl=True: os.path.dirname(os.path.abspath(exe)))
def build(quiet=False, exe=EXE, sdl=True):
    """Builds the emulator (into exe) if needed; returns the executable.
    With sdl, it tries with SDL3 (the window) first, and without it if it fails."""
    srcs = [os.path.join(EMU, "src", f) for f in SOURCES]
    sdl_srcs = [os.path.join(EMU, "src", f) for f in SDL_SOURCES]
    deps = srcs + sdl_srcs + glob.glob(os.path.join(EMU, "src", "*.h"))
    if os.path.isfile(exe) and os.path.getmtime(exe) >= max(os.path.getmtime(f) for f in deps):
        return exe
    cc = compiler()
    if cc is None:
        raise SystemExit("no host C compiler (gcc or clang; on Windows, MSYS2 ucrt64)")
    os.makedirs(os.path.dirname(exe), exist_ok=True)
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(cc) + os.pathsep + env.get("PATH", "")
    # (-D_DEFAULT_SOURCE: with -std=c11, glibc hides strdup, S_IFMT, clock_gettime...)
    base = [cc, "-O2", "-std=c11", "-D_DEFAULT_SOURCE", "-Wall", "-Wextra", "-o", exe]
    r = None
    if sdl:
        r = subprocess.run(base + ["-DHAVE_SDL"] + srcs + sdl_srcs + ["-lSDL3"] + LIBS,
                           capture_output=True, text=True, env=env)
        if r.returncode == 0 and os.name == "nt":
            copy_dlls(os.path.dirname(cc), "SDL3.dll", os.path.dirname(exe))
        elif not quiet:
            print("[without SDL3: no window]\n" + r.stderr[-800:], file=sys.stderr)
    if r is None or r.returncode != 0:
        r = subprocess.run(base + srcs + LIBS, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        raise SystemExit("the emulator does not build:\n" + r.stdout + r.stderr)
    if not quiet:
        print(f"built {os.path.relpath(exe, ROOT)}", file=sys.stderr)
    return exe


def gui_env():
    """The environment to build and run the application: MSYS2 ucrt64 first on Windows."""
    env = dict(os.environ)
    if os.name == "nt" and os.path.isdir(MSYS_BIN):
        env["PATH"] = MSYS_BIN + os.pathsep + env.get("PATH", "")
    return env


@one_at_a_time(lambda quiet=False: GUI_BUILD)
def build_gui(quiet=False):
    """Builds the desktop application (emu/gui, CMake + Ninja or the default
    generator) if a source is newer; on Windows it also puts the Qt and SDL3
    DLLs next to it (windeployqt). Returns the executable."""
    src = os.path.join(EMU, "gui")
    deps = (glob.glob(os.path.join(src, "*")) + glob.glob(os.path.join(EMU, "src", "*.c")) +
            glob.glob(os.path.join(EMU, "src", "*.h")))
    if os.path.isfile(GUI_EXE) and os.path.getmtime(GUI_EXE) >= max(os.path.getmtime(f) for f in deps):
        return GUI_EXE
    env = gui_env()
    cmake = shutil.which("cmake", path=env["PATH"])
    if not cmake:
        raise SystemExit("--gui: CMake is not there (and Qt 6, SDL3: on Windows, MSYS2 ucrt64)")
    if not os.path.isfile(os.path.join(GUI_BUILD, "CMakeCache.txt")):
        cfg = [cmake, "-S", src, "-B", GUI_BUILD, "-DCMAKE_BUILD_TYPE=Release"]
        if shutil.which("ninja", path=env["PATH"]):
            cfg += ["-G", "Ninja"]
        if os.name == "nt" and os.path.isdir(MSYS_BIN):
            cfg += ["-DCMAKE_C_COMPILER=gcc", "-DCMAKE_CXX_COMPILER=g++"]
        r = subprocess.run(cfg, capture_output=True, text=True, env=env)
        if r.returncode:
            raise SystemExit("--gui: CMake cannot configure the application:\n" + r.stdout[-1500:] + r.stderr[-1500:])
    r = subprocess.run([cmake, "--build", GUI_BUILD], capture_output=True, text=True, env=env)
    if r.returncode:
        raise SystemExit("--gui: the application does not build:\n" + r.stdout[-3000:] + r.stderr[-1500:])
    if os.name == "nt":
        deploy = shutil.which("windeployqt6", path=env["PATH"]) or shutil.which("windeployqt", path=env["PATH"])
        if deploy and not os.path.isfile(os.path.join(GUI_BUILD, "Qt6Core.dll")):
            subprocess.run([deploy, "--no-translations", "--no-opengl-sw", "--no-system-d3d-compiler",
                            GUI_EXE], capture_output=True, env=env)
        if os.path.isdir(MSYS_BIN):
            copy_dlls(MSYS_BIN, "SDL3.dll", GUI_BUILD)
            # what the application and its DLLs import from the compiler (libstdc++,
            # libgcc, winpthread: windeployqt leaves them out): so that it starts
            # by itself, without MSYS2 in the PATH
            seen = set()
            for f in [GUI_EXE] + glob.glob(os.path.join(GUI_BUILD, "*.dll")):
                for dll in imports(f):
                    copy_dlls(MSYS_BIN, dll, GUI_BUILD, seen)
            off = os.path.join(os.path.dirname(MSYS_BIN), "share", "qt6", "plugins", "platforms",
                               "qoffscreen.dll")      # (the tests: no windows)
            if os.path.isfile(off):
                os.makedirs(os.path.join(GUI_BUILD, "platforms"), exist_ok=True)
                shutil.copy2(off, os.path.join(GUI_BUILD, "platforms"))
    if not quiet:
        print(f"built {os.path.relpath(GUI_EXE, ROOT)}", file=sys.stderr)
    return GUI_EXE


def gui_args(path, argv, sd=True):
    """The application's arguments for a test: the images prepared in
    emu/build/<machine>/ given explicitly; the card of the preparation is only
    the default (the application remembers the last one)."""
    tag = os.path.splitext(os.path.basename(path))[0]
    d = os.path.join(BUILD, tag)
    args = prepare(path, d, sd=sd)
    if "--sd" in args:
        k = args.index("--sd")
        args[k] = "--default-sd"
    for opt in ("--flash",):                        # the user's image wins
        if opt in argv and opt in args:
            k = args.index(opt)
            del args[k:k + 2]
    return args + ["--dir", d] + argv + [path]


def machine_path(name):
    if os.path.isfile(name):
        return os.path.abspath(name)
    p = os.path.join(EMU, "socs", name + ".emu")
    if os.path.isfile(p):
        return p
    raise SystemExit(f"{name}: no such machine file (nor emu/socs/{name}.emu)")


def num(s):
    """A number of the machine file: leading 0 octal, 0x hexadecimal, else decimal."""
    if s[:2].lower() == "0x":
        return int(s, 16)
    return int(s, 8) if len(s) > 1 and s[0] == "0" else int(s)


def items(path):
    """The lines of a machine file: [(type, name, {key: value})]."""
    out = []
    for line in open(path, encoding="utf-8"):
        p = line.split("#")[0].split()
        if len(p) >= 2:
            out.append((p[0], p[1], dict(kv.split("=", 1) for kv in p[2:])))
    return out


def profile_toml(path):
    """The SoC description of a machine file (soc ... toml=), or None."""
    for tp, _, kv in items(path):
        if tp == "soc" and "toml" in kv:
            return os.path.join(ROOT, kv["toml"])
    return None


def build_images(path, out=None):
    """The compiled images of a machine file's profile (tools/images.py),
    into out (build/<profile>/ by default): {kind: path}."""
    import images
    toml = profile_toml(path)
    if toml is None:
        raise SystemExit(f"{path}: no profile (soc ... toml=): generate it again with tools/socgen.py")
    try:
        return images.build(toml, out)
    except Exception as e:                          # (asm11, socgen, images)
        raise SystemExit(f"{os.path.relpath(toml, ROOT)}: {e}")


FLASH_SIZE = 16 * 1024 * 1024


def write_firmware(flash, img, address, size=FLASH_SIZE):
    """The firmware image img into the flash image file flash (created full
    of FF if missing; the rest is kept), at address, with its 256 KB erased first."""
    fw = open(img, "rb").read()
    data = bytearray(open(flash, "rb").read()) if os.path.isfile(flash) else bytearray(b"\xff" * size)
    data[len(data):size] = b"\xff" * (size - len(data))
    del data[size:]
    end = address + min(0x40000, size - address)    # the firmware area: 256 KB
    data[address:end] = b"\xff" * (end - address)
    data[address:address + len(fw)] = fw
    with open(flash, "wb") as f:
        f.write(data)
    return flash


def prepare(path, d, sd=True):
    """The machine's images built into d, the flash with the firmware and the
    card there too (d/flash.img, d/sd.img); returns the emulator options that
    load them (all explicit: the tests do not depend on build/ nor emu/build/).
    sd=False: an empty slot (--nosd)."""
    os.makedirs(d, exist_ok=True)
    img = build_images(path, d)
    args = []
    if "rom" in img:
        args += ["--rom", img["rom"], "--sym", img["rom_sym"]]
    if "font" in img:
        args += ["--font", img["font"]]
    attach = set()
    for tp, name, kv in items(path):
        if tp == "firmware" and "firmware" in img:
            fa = num(kv["address"]) if "address" in kv else 0x200000
            fs = num(kv["flash_size"]) if "flash_size" in kv else FLASH_SIZE
            args += ["--flash", write_firmware(os.path.join(d, "flash.img"), img["firmware"], fa, fs),
                     "--sym", img["fw_sym"]]
        elif tp == "spi":
            attach |= set(kv.get("attach", "").split(","))
    if "flash" in attach and "--flash" not in args:
        args += ["--flash", os.path.join(d, "flash.img")]
    if "sd" in attach:
        args += ["--sd", os.path.join(d, "sd.img")] if sd else ["--nosd"]
    return args


def keys_to_ps2(text):
    """Text -> PS/2 set 2 bytes (Spanish layout of the firmware), "P" after Enter."""
    import keyboard
    t = keyboard.tables()
    keypad = set(range(0x69, 0x80)) | {0x70, 0x71}
    order = [k for k in range(128) if k not in keypad] + sorted(keypad)
    out = ["P"] * 3                             # let the firmware boot first (0.9 s)
    text = text.replace("\\n", "\n")
    for ch in text:
        if ch in "\r\n":
            out += ["5A", "F0", "5A", "P"]
            continue
        c = keyboard.code(ch)
        for k in order:
            if t["TK_ESN"][k] == c:
                out += [f"{k:02X}", "F0", f"{k:02X}"]
                break
            if t["TK_ESS"][k] == c:
                out += ["12", f"{k:02X}", "F0", f"{k:02X}", "F0", "12"]
                break
            if t["TK_ESA"][k] == c:
                out += ["E0", "11", f"{k:02X}", "F0", f"{k:02X}", "E0", "F0", "11"]
                break
        else:
            raise SystemExit(f"--keys: {ch!r} is not on the keyboard")
    return " ".join(out)


def main(argv):
    gui = "--gui" in argv
    argv = [a for a in argv if a != "--gui"]
    name = None
    if argv and not argv[0].startswith("-"):
        name, argv = argv[0], argv[1:]
    if gui:
        exe = build_gui()
        if name is None:                            # the application's last profile:
            for p in sorted(glob.glob(os.path.join(EMU, "socs", "*.emu"))):
                build_images(p)                     # all of them up to date
            return subprocess.call([exe] + argv, env=gui_env())
        path = machine_path(name)
        build_images(path)
        return subprocess.call([exe] + argv + [path], env=gui_env())
    path = machine_path(name or "tang9k")
    exe = build()
    build_images(path)
    while "--program" in argv:                      # a BASIC program: NEW, its lines, RUN
        k = argv.index("--program")
        text = open(argv[k + 1], encoding="utf-8").read().replace("\r\n", "\n")
        lines = [ln for ln in text.split("\n") if ln.strip()]
        argv[k:k + 2] = ["--keys", "\n".join(["NEW"] + lines + ["RUN"]) + "\n"]
    while "--keys" in argv:
        k = argv.index("--keys")
        argv[k:k + 2] = ["--ps2", keys_to_ps2(argv[k + 1])]
    return subprocess.call([exe] + argv + [path])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
