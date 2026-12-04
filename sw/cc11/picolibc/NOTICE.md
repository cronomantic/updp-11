# picolibc in the uPDP-11

The C library of cc11 (docs/cc11.md §5, step 6f), built by cc11 with
[tools/picolibc.py](../../../tools/picolibc.py).

## Where it comes from

- <https://github.com/picolibc/picolibc>, release 1.8.12: `picolibc-1.8.12.tar.xz`,
  SHA-256 `64e8c412e1c40fa6eb1a72d2b5cdbcbfe6ceca4cbea454edbad54557ffc747fa` (the release's
  own checksum file says the same).
- Taken: `libc/`, `libm/` and `libos/fallback/` as they are, `COPYING.picolibc` (the licences
  of all of it) and `README.md`; and 18 of its tests with their two headers, in `test/`, as
  they are (the test `picolibc`, `sim/picolibc_check.py`: MIT, BSD-3 and Cygnus' licence).
- Left out: the directories of other machines (`libc/machine/`, `libm/machine/`), the complex
  numbers (`libm/complex/`: cc11 has none), and six files under the old BSD licence of the
  University of California, whose third clause asks every advertisement to acknowledge it:
  `libc/stdlib/getenv.c`, `putenv.c`, `setenv.c`, `unsetenv.c`, `_findenv.c` and
  `libc/stdio/mktemp.c` (ours take their place where needed: there is no environment).
  Nor the other tests, the build files' tools, the documentation of other formats.

It is not a fork that follows upstream: from here on it changes only where the uPDP-11
needs it, and each change is listed below.

## Its licences

Mostly BSD-like and MIT-like, listed in [COPYING.picolibc](COPYING.picolibc). Much of
newlib's code (from Cygnus Support, now Red Hat) asks that "any documentation, advertising
materials, and other materials related to such distribution and use acknowledge that the
software was developed" by its authors: so this file does. **This software includes code
developed at Cygnus Support, Inc., by the University of California, Berkeley and its
contributors, by Sun Microsystems, Inc., and by the other authors named in
COPYING.picolibc.**

## Its configuration

`picolibc.h` is the one picolibc's own build (meson) writes for the PDP-11 with GCC pdp11
and these options (the rest as they come):

```
-Dmultilib=false -Dpicocrt=false -Dsemihost=false -Dtests=false -Dspecsdir=none
-Dinitfini-array=true -Dinitfini=false -Dformat-default=integer -Dio-long-long=true
-Dbuildtype=minsize -Dthread-local-storage=false -Dsingle-thread=true
-Datomic-ungetc=false -Dmb-capable=false -Dposix-console=true -Dstdio-exit-flush=true
```

that is: no threads (nor thread-local storage, nor atomics), `printf` of integers by default,
`long long` in `printf` and `scanf`, the console through `read` and `write`, `stdout`
flushed at the exit, constructors and destructors through `init_array` and `fini_array`,
one byte a character (no multibyte). `sources.txt` is the list of sources of that build's
`libc.a` (its `libm` included), less `libm/complex`, `libc/ssp` (the stack protector) and
`libc/ubsan` (the sanitizers) and `libos/fallback/sbrk.c` (ours: `sw/cc11/libc/syscalls.c`),
with `libc/string/strcmp.c`; each is compiled with that
build's `-I` and `-D` (`tools/picolibc.py`).

## Changes

- `libc/include/machine/ieeefp.h`: `__pdp11__` is `__IEEE_BIG_ENDIAN` (cc11's `float` and
  `double` have the high word first).
- `libc/include/machine/setjmp.h`: `_JBLEN` 6 for `__pdp11__` (R2–R5, SP and the return, as
  `sw/cc11/libc/sys.s` keeps them).
- `libc/include/sys/cdefs.h`: `__ASMNAME` also for `__cc11__` (which takes asm names;
  `libgen.h` uses it).
- `libc/include/math.h`: `signbit` without GCC's builtins called `__signbit`, which does not
  exist: `__signbitd`.
