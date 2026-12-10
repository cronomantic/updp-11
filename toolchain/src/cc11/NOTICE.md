# cc11: where it comes from

cc11 starts from **chibicc** by Rui Ueyama (MIT licence, [LICENSE](LICENSE), kept as it is):

- <https://github.com/rui314/chibicc>, commit `90d1f7f199cc55b13c7fdb5839d1409806633fdb`
  (2020-12-07), downloaded once on 2026-12-04 as
  `chibicc-90d1f7f199cc55b13c7fdb5839d1409806633fdb.tar.gz` (SHA-256
  `cadb44e82354002000f6d2bbf41d3155f47a9b3e9abd50a309fdcd9b5ef791e0`).
- Taken: the compiler (`*.c`, `chibicc.h`), its headers (`include/`), its tests (`test/`,
  without `test/thirdparty`, scripts that download other projects) and its README
  (`README.chibicc.md`).
- It is not a fork that follows upstream: from here on the code is ours, and it changes for
  the uPDP-11 ([docs/cc11.md](../../../docs/cc11.md)). The changes are listed below, and
  marked "cc11" where they are in the code (the files rewritten say so at their top).

## Changes

Step 6a (docs/cc11.md section 7):

- `main.c`: rewritten: compiles in its own process (no `-cc1` child, no `fork`), `-E` and
  `-S` only (objects and executables come with step 6d), no GNU `as` or `ld`.
- `codegen.c`: rewritten for the PDP-11 (as11 assembler, the calling convention of
  docs/cc11.md section 3), keeping the shape of chibicc's; values of one and two bytes for
  now (long and long long come with 6b, float and double with 6c; no alloca nor VLA yet).
- The types (`type.c`, `chibicc.h`, `parse.c`, `tokenize.c`): int 16 bits, long 32,
  long long 64 (`ty_llong`, `ty_ullong`), pointers and `size_t` 16, enums 16, float 32,
  double and long double 64, nothing aligned past 2; the integer promotions for an int as
  wide as short; the types of integer constants by C11's table at those widths; `L""`
  in UTF-16 (a 16-bit `wchar_t`, as GCC pdp11's; since 6b), `U""` and `U''` with 32-bit
  elements in the PDP-11's order; `sizeof` as `unsigned int`, pointer differences as
  `int`.
- Constant folding wraps each value to the width of its type (`65535u + 1` is 0), and a
  division by zero in a constant expression is an error, not a trap of the compiler;
  `%` counts as a constant operator (it was missing: `x[12%10]` became a VLA).
- Initializers in memory in the PDP-11's order (`read_buf`, `write_buf`).
- The predefined macros of the uPDP-11 (`__pdp11__`, `__uPDP11__`, `__cc11__`, the sizes,
  `__USER_LABEL_PREFIX__` `_`), none of x86-64 or Linux.
- The labels of the parser are `L.N` (an as11 symbol starts with a letter); no register
  save area for variadic functions (`include/stdarg.h`: a pointer that walks the stack);
  `include/stddef.h` with a 16-bit `size_t`.
- Portable to Windows: `format` with `vsnprintf` and the files read into a buffer (no
  `open_memstream`), `strndup` where missing, 64-bit values as `int64_t` (not the host's
  `long`), `#pragma once` by the canonical path of a file.
- The tests (`test/`): `rt.c` (assert, a small printf, what they take from `common`, for
  the ISA model); `test.h` with 16-bit sizes; the expected values of x86-64 changed to
  those of a 16-bit int where GCC pdp11 gives the same (`sim/cc11_oracle.py`); `asm.c` and
  `function.c` for the PDP-11; what GCC refuses (and chibicc takes) inside `#ifndef
  __GNUC__` or rewritten; `commonsym.c` without common symbols.

Step 6b:

- `codegen.c`: `long` (R0:R1) and `long long` (R0-R3) in every operation, conversion,
  comparison, shift, bit-field, `switch` and call; multiplication, division and remainder
  through libcc11 (`sw/cc11/libcc11`); the registers R2-R4 kept by the functions that use
  them; local arrays at even addresses (as chibicc puts those of 16 bytes on 16); `.case`
  at the top of every file (C names are case-sensitive); bytes past ASCII in names as
  `$xx`.
- `parse.c`: an alignment past 2 (`_Alignas`, `aligned`) is an error, as in GCC pdp11; so is
  an address in an initializer of other than 2 bytes (as11's relocations are words); the
  elements of a string initializer read in the PDP-11's order; the GNU attributes that
  change nothing here (`noreturn`, `unused`, `format`...) are skipped, any other is an
  error for now.
- `__asm__` and `__asm` as `asm`, `__inline`, `__volatile`; `include/stdint.h` and
  `include/limits.h` of 16 bits.
- The tests: `alignof.c`, `attribute.c`, `initializer.c`, `unicode.c` and `union.c` adapted
  to the alignments of 2, the PDP-11's order and the 16-bit `wchar_t`, with GCC pdp11 where
  it agrees (it lays out `U""` low word first, unlike its own `long`: there cc11 keeps its
  order); a new one, `longmath.c`, of 32- and 64-bit arithmetic at run time.

Step 6c:

- `codegen.c`: float (R0:R1) and double (R0-R3) as their bits; the negation and the test
  against 0 inline, the rest through libgcc's routines (libcc11's `fp.s`); the routines
  called get their `.globl` at the end; [GNU] weak and aliased symbols, assembler names,
  `asm` outside functions.
- `tokenize.c`, `parse.c`: floating constants rounded once to their type (`strtof`,
  `strtod`), constant folding rounded to the type of each value, floating initializers in
  the PDP-11's order (`long double` is `double`); a decimal constant too large for every
  type is a `long long`, as in GCC.
- The GNU C that picolibc uses: GCC's predefined macros (the integer types, the IEEE
  limits), `__has_attribute` and `__has_builtin` (`preprocess.c`), the attributes `weak`
  and `alias`, `extern inline` with `gnu_inline` (a declaration: cc11 does not inline),
  `__attribute` and attributes after the pointers of a declarator, assembler names,
  `asm` with operands only with an empty template, `_Static_assert`, `__typeof`,
  `__extension__`, the builtins `clz`, `ctz`, `ffs` (libcc11's `bits.s`), `expect`,
  `unreachable`, `trap`, `nan`, `nans`, `inf`, `huge_val`; `include/stddef.h` with
  GCC's `__need_*`. A fix of chibicc: several declarators after a function's
  (`static float f(float), g(float);`) were taken as a definition.
- The tests: `rt.c` with what `common` has of floating point and a `%f`; the tests of
  floating point adapted to 16 bits with GCC where it agrees (it has DEC's floating point:
  no NaNs nor infinities); the conversions out of range in C rewritten in range; a new
  one, `gnuc.c`; they are compiled as `test/x.c` from cc11's directory (`__FILE__`).

Step 6d:

- `main.c`: the driver: `-c` and executables (`.px`), running itself with `-S` for each C
  source (chibicc's state is global), `as11` and `ld11` (`spawn.c`, new: Windows and Linux),
  with the run-time of a board (`--board`, `--needs`, `-v`, `--keep`); the headers of the
  library and of the board after the `-I` given.
- `codegen.c`: a constant operand (a number, or casts of one) goes on the stack after the
  other operand: nothing of the expression waits on the stack during a call in the other
  (`setjmp(b) == 0` came back from `longjmp` to its constant overwritten).

Step 6e (the optimizer, docs/cc11.md section 4; `-O0` keeps the code as it was):

- `main.c`: `-O0` (and `-O`, `-O1`, `-O2`, `-Os`, which leave it on); `opt_optimize`.
- `parse.c`: `A op= B` is `A = A op B` when `A` has no side effects (a variable, a member of
  one, what a pointer variable points to); a scalar with an initializer is not zeroed
  first.
- `codegen.c`: stage 1, the PDP-11's operands: constant folding, operands without code,
  offsets in the instructions, conditions with `cmp`/`tst` and jumps, assignments and
  changes in place, values not used not computed, unused anonymous data left out. Stage 2:
  a peephole on the lines of each function; `x++` loaded then changed in place; `cmpb` for
  two chars; unused locals out of the frame. Stage 3: locals and parameters in R2-R4
  (`chibicc.h`: `Obj.reg`), `(rN)+` for `*p++`, the return through libcc11's `__cretN`.
  Stage 4: `jsob` (as11) for `dec` and `jne`, tables of jumps for `switch`.

Step 6f (picolibc, sw/cc11/picolibc):

- `parse.c`: [GNU] the attributes `constructor`, `destructor` (their priority ignored) and
  `section` (of a variable: only `.init_array*` and `.fini_array*`); a function declared
  through a typedef of its type (`f_t f;`) is a function, not a variable.
- `codegen.c`: a constructor's or destructor's address, and a variable of those sections,
  in the sections `initarr` and `finiarr` (crt0 starts and ends them); `.text` in every
  file (an object even without code); a variable in a register given back as itself
  after a change in place (`*++p`: it was taken as an address).
- `main.c`: picolibc's headers and `libpico.a`; `--printf minimal|int|long|float`.
- The tests: `opt.c` (cc11's own), the optimizer's forms in functions with their locals in
  registers.

Validation against C99 (2026-12-10; the tests of docs/cc11.md section 8: `cc11_abi`,
`cc11_csmith`, `cc11_suites`, `cc11_torture`):

- `parse.c`: a function returning a structure of more than 16 bytes no longer has chibicc's
  hidden first parameter (its other parameters were read 2 bytes too far: the hidden
  pointer is at 4(r5) for every size, codegen.c's `layout_fn`); a bit-field of a `long`
  has a unit of its own, starting at a word and ending before any other member (a long's
  high word is first: chibicc's little-endian layout overlapped the members around it);
  `x++` and `x--` of a bit-field give its old value at its width; a bit-field of an enum
  without negative constants is unsigned (as GCC's); `&a[1][0]` of an array of arrays is
  an address constant; `int x[const 5]`, `[volatile]`, `[restrict]` and `[*]` in a
  parameter's brackets; `extern int a[10]; int a[] = {...};` takes the earlier length;
  `_Generic` takes the first compatible association (types here have no qualifiers),
  then `default`; a typedef of a variable-length array computes its size where it is;
  `__builtin_NAME(...)` calls `NAME` when it is declared (`abort`, `memcpy`...);
  `__builtin_expect` evaluates its second argument; the GNU attributes `noipa`, `no_icf`,
  `noplt`, `returns_twice`, `no_reorder`, `flatten` and `externally_visible` change
  nothing.
- `preprocess.c`: `#line N` numbers the line after it N, as C11 6.10.4 and GCC (chibicc
  numbered the directive's own line N; its `test/line.c` changed with it).
- `type.c`: the operand of `<<`, `>>` and `~` is promoted (an `unsigned char` to `int`:
  the constant folding cut `(unsigned char)0x34 << 4` to 8 bits), and so is an unsigned
  bit-field narrower than `int`, to `int`, in arithmetic.
- `codegen.c`: an assignment to a bit-field gives the value stored (cut to its width and
  extended), not the value assigned; a `_Bool` bit-field reads 0 or 1, not -1.
- `include/stdarg.h`: `va_end(ap)` evaluates `ap`.
- The tests: `bitfield.c`, a `long x:1` takes 4 bytes; `line.c`, as above.
