"""picolibc built by cc11 (docs/cc11.md section 5), into build/cc11/picolibc/:

  libpico.a     the sources of sw/cc11/picolibc/sources.txt (its libc with its
                libm), each through cc11 -S and as11

The same for every board (picolibc does not depend on one): built once, an
object again only when its source, cc11, as11, picolibc.h or the list of
sources is newer. Compiled as picolibc's own build compiles them (the same
-I and -D, sw/cc11/picolibc/NOTICE.md), then cc11's headers.

  build(force=False, jobs=None) -> the path of libpico.a
  python tools/picolibc.py [--force] [-j N]
"""
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from buildlock import one_at_a_time  # noqa: E402

PICO = os.path.join(ROOT, "sw", "cc11", "picolibc")
LIST = os.path.join(PICO, "sources.txt")
OUT = os.path.join(ROOT, "build", "cc11", "picolibc")
CC11_INCLUDE = os.path.join(ROOT, "toolchain", "src", "cc11", "include")
# picolibc's own: its configuration (picolibc.h), the private headers of
# libm, stdio and locale, then its public headers
INCLUDES = [PICO, os.path.join(PICO, "libm", "common"), os.path.join(PICO, "libc", "stdio"),
            os.path.join(PICO, "libc", "locale"), os.path.join(PICO, "libc", "include"), CC11_INCLUDE]
DEFINES = ["-D_FILE_OFFSET_BITS=64", "-D_LIBC", "-U_FORTIFY_SOURCE"]


class BuildError(Exception):
    pass


def sources():
    """The sources of the list (paths relative to sw/cc11/picolibc)."""
    return [l.strip() for l in open(LIST, encoding="utf-8")
            if l.strip() and not l.lstrip().startswith("#")]


def obj_name(src):
    """libc/stdio/vfprintf.c -> libc_stdio_vfprintf.o (no two alike)."""
    return src[:-2].replace("/", "_") + ".o"


@one_at_a_time(lambda force=False, jobs=None, out=OUT: out)
def build(force=False, jobs=None, out=OUT):
    import asm11
    cc11, as11, ar11 = asm11.tool("cc11"), asm11.tool("as11"), asm11.tool("ar11")
    os.makedirs(out, exist_ok=True)
    deps = max(os.path.getmtime(p) for p in (cc11, as11, LIST, os.path.join(PICO, "picolibc.h")))
    flags = DEFINES + sum([["-I", i] for i in INCLUDES], [])

    def one(src):
        s = os.path.join(PICO, *src.split("/"))
        o = os.path.join(out, obj_name(src))
        if not force and os.path.exists(o) and os.path.getmtime(o) >= max(deps, os.path.getmtime(s)):
            return o, None
        asm = o[:-2] + ".s"
        r = subprocess.run([cc11, "-S"] + flags + ["-o", asm, s], capture_output=True, text=True,
                           encoding="utf-8", errors="replace")
        if r.returncode:
            return None, f"cc11 {src}: {(r.stderr or r.stdout).strip().splitlines()[-1]}"
        r = subprocess.run([as11, "-o", o, asm], capture_output=True, text=True,
                           encoding="utf-8", errors="replace")
        if r.returncode:
            return None, f"as11 {src}: {(r.stderr or r.stdout).strip().splitlines()[-1]}"
        os.remove(asm)
        return o, None

    srcs = sources()
    with ThreadPoolExecutor(jobs or os.cpu_count() or 4) as ex:
        res = list(ex.map(one, srcs))
    errors = [e for _, e in res if e]
    if errors:
        raise BuildError(f"{len(errors)} of {len(srcs)} sources failed:\n  " + "\n  ".join(errors))
    objs = [o for o, _ in res]
    lib = os.path.join(out, "libpico.a")
    if force or not os.path.exists(lib) or os.path.getmtime(lib) < max(os.path.getmtime(o) for o in objs):
        if os.path.exists(lib):
            os.remove(lib)
        names = os.path.join(out, "objects.txt")        # (too many for a command line)
        with open(names, "w", newline="\n") as f:
            f.write("\n".join(objs) + "\n")
        r = subprocess.run([ar11, "c", lib, "@" + names], capture_output=True, text=True)
        if r.returncode:
            raise BuildError(f"ar11 libpico.a: {r.stderr.strip()}")
    return lib


def main(argv):
    force = "--force" in argv
    jobs = int(argv[argv.index("-j") + 1]) if "-j" in argv else None
    try:
        lib = build(force=force, jobs=jobs)
    except BuildError as e:
        print(f"FAIL: {e}")
        return 1
    print(f"{lib}: {os.path.getsize(lib)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
