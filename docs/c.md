# uPDP-11 — Programming in C

*[Español](es/c.md)*

The **GCC 16.2** compiler and **binutils 2.47** for the `pdp11-aout` target, built from the
official sources with six fixes of our own (§5), plus a minimal libc written for the project
([sw/c/](../sw/c/)).

C is **optional**: the core, the SoC, the generator, the project's own assembler
(`tools/asm11.py`) and the diagnostics do not depend on GCC. Without the toolchain,
`sim/run.py` skips the C tests (`gcc`, `sd_hc`, `sd_sc`).

**Notation:** addresses in octal, with the hexadecimal in parentheses.

## 1. Usage

```
python tools/cc.py compile prog.c [more.c more.s] [-o prog] [--no-eis] [--stack N] [-O2]
python tools/cc.py model prog.c [--input TEXT]         # on the ISA model, with console
python tools/cc.py board prog.c [-p COMn]              # on the board, through the debugger
```

- `compile` leaves `prog.aout` (a.out) and `prog.srec` (S-records, with addresses).
- `model` and `board` compile first if you give them a `.c`; they also accept a `.srec`.
- `--soc DIR`: compiles against the `updp11_soc.h` of another SoC ([socgen.md](socgen.md)); the
  Xyloni one is in `sw/socs/xyloni`. Without it, the classic profile's. In `model` there is
  only the console (no interrupts): the other peripherals are plain memory.
- On the board, the program is loaded through the debugger ([programming.md](programming.md)
  §5.1), runs with the console released, and its output is shown until the HALT, with the exit
  code.

Examples: [sw/c/examples/hello.c](../sw/c/examples/hello.c),
[sw/c/examples/clock.c](../sw/c/examples/clock.c) (line clock interrupt in C) and
[sw/c/examples/xyloni.c](../sw/c/examples/xyloni.c) (the Xyloni peripherals: LEDs, timer, BTN2
and microSD; with `--soc sw/socs/xyloni`) and
[sw/c/examples/mapping.c](../sw/c/examples/mapping.c) (the 248 KB of RAM with the mapping
registers), [sw/c/examples/screen.c](../sw/c/examples/screen.c) (the VGA screen and the
keyboard) and [sw/c/examples/sound.c](../sw/c/examples/sound.c) (the sound peripheral: notes
and volume).

```
$ python tools/cc.py board sw/c/examples/hello.c
Hello from C on the uPDP-11
1 squared is 1, 1 in octal and 1 in hex
...
long: 123456789 / 1000 = 123456, remainder 789
[exit 0 (000000)]
```

## 2. The toolchain

It is built once with [tools/toolchain/build.sh](../tools/toolchain/build.sh), on Linux or
in WSL (Ubuntu). The script downloads binutils and GCC from `ftp.gnu.org`, applies the
patches in [tools/toolchain/patches/](../tools/toolchain/patches/) and builds C only, with
libgcc and without a libc (ours is separate):

```
sh tools/toolchain/build.sh deps     # checks the packages (build-essential, libgmp-dev,
                                     # libmpfr-dev, libmpc-dev, flex, bison, texinfo,
                                     # xz-utils, curl)
sh tools/toolchain/build.sh all      # sources, binutils and GCC (about 20 minutes)
```

It is installed in `$HOME/opt/pdp11` (`PDP11_PREFIX`). On Windows, `tools/cc.py` calls it
through WSL (`UPDP11_WSL`, `Ubuntu` by default) and translates the paths.

## 3. Programs

| | |
|---|---|
| Start | `_start` ([sw/c/crt0.s](../sw/c/crt0.s)) at `001000 (0200)`: SP, BSS to zero, `main()` |
| End | `exit(code)` or returning from `main`: the code in R0 and HALT |
| Stack | From `160000 (E000)`, the end of the 56 KB of RAM with the SRAM, downwards. With the 8 KB block RAM: `--stack 20000` |
| Linking | [sw/c/updp11.ld](../sw/c/updp11.ld): text, read-only data, data and BSS one after another from `001000` |
| Sizes | `char` 8 bits, `int` and pointers 16, `long` 32 (high word first, as at DEC), `long long` 64 |
| Calls | Arguments on the stack; result in R0 (R0:R1 for 32 bits, the high word in R0); the function preserves R2–R5 |
| Symbols | C symbols get a leading `_` in assembler (`main` is `_main`) |

**EIS:** by default the code uses MUL, DIV, ASH and ASHC (`-m40`). For a SoC with
`HAS_EIS = 0`, compile with `--no-eis` (`-m10`): multiply, divide and XOR go to routines. The
libc is built in both variants (`sw/c/build/eis`, `sw/c/build/noeis`), on its own, the first
time it is needed.

**Floating point:** the core has no FPU; code is always compiled with `-msoft-float`. libgcc's
software floating point is there, but **has not been tested yet**.

**Assembler:** GNU's (`pdp11-aout-as`), with its syntax: `$` for immediates (`mov $1,r0`),
`@$a` for absolute addresses, numbers with a leading `0` in octal, comments with `/`. It is
not the syntax of `tools/asm11.py` (MACRO-11 style).

## 4. The libc

Written for the project, small and with no dependencies ([sw/c/include/](../sw/c/include/),
[sw/c/lib/](../sw/c/lib/)):

| Header | Contents |
|---|---|
| `stdio.h` | `putchar`, `getchar`, `puts`, `fputs_con`, `gets_s` (with echo and backspace), `printf`, `sprintf`, `snprintf`, `vprintf`, `vsnprintf`. Through the DL11 console, by polling; `"\n"` goes out as CR LF |
| `string.h` | `memcpy`, `memmove`, `memset`, `memcmp`, `memchr`, `strlen`, `strcpy`, `strncpy`, `strcat`, `strcmp`, `strncmp`, `strchr`, `strrchr` |
| `stdlib.h` | `exit`, `abort`, `abs`, `labs`, `atoi`, `atol`, `strtol`, `strtoul`, `rand`, `srand` |
| `sd.h` | SD card through the library's SPI: `sd_init(&SPI0_CSR, SPI_CS0)`, `sd_read(block, buf)`, `sd_write(block, buf)` (§4.1) |
| `updp11.h` | `PSW`, `set_vector`, `spl`, `cpu_wait`, `cpu_halt`, `INTERRUPT`; includes `updp11_soc.h`, generated by [tools/socgen.py](../tools/socgen.py) ([socgen.md](socgen.md)) with the SoC's registers and vectors (`RCSR`, `RBUF`, `XCSR`, `XBUF`, `LKS`, `SWR`, `DISP`, `VEC_CLOCK`…). For another SoC: `cc.py --soc DIR` |
| `stdint.h`, `stddef.h`, `stdarg.h` | GCC's |

`printf`: `%d %i %u %o %x %X %c %s %p %%`, with `l` (long), width, `-` and `0`; no floating
point. There is no `malloc` and there are no files.

### 4.1 SD card

[sw/c/include/sd.h](../sw/c/include/sd.h), [sw/c/lib/sd.c](../sw/c/lib/sd.c) and
[sw/c/lib/sdspi.s](../sw/c/lib/sdspi.s): the card in SPI mode, through the library's SPI
([soc.md](soc.md) §8.3), on a generated SoC that has one ([socgen.md](socgen.md)):

```c
#include <sd.h>
static uint8_t buf[512];

int t = sd_init(&SPI0_CSR, SPI_CS0);    /* SD_SDHC (2), SD_SDSC (1) or an error < 0 */
if (t > 0 && sd_read(0, buf) == 0) ...  /* block 0 */
sd_write(1, buf);
```

- **`sd_init(spi_csr, cs)`**: the SPI CSR and the card's CS bit; the other routines use those
  of the last `sd_init`. It is a macro for `sd_init_clk(spi_csr, cs, clk_hz)` with
  `UPDP11_CLK_HZ`, the SoC clock: with it, it sets the SPI to at most 400 kHz to initialize
  and at most 25 MHz afterwards.
- **Cards**: SDHC/SDXC (block addressing) and SDSC (byte addressing; it sets 512-byte blocks
  with CMD16). 512-byte blocks, one at a time; no interrupts.
- **Errors**: `SD_ERR_NOCARD` (no answer), `SD_ERR_VOLT` (CMD8), `SD_ERR_INIT` (does not
  finish initializing within ~1 s), `SD_ERR_CMD`, `SD_ERR_TOKEN` (the block does not arrive),
  `SD_ERR_WRITE`, `SD_ERR_NOINIT`.
- The 512-byte loop is in assembler (`sdspi.s`); the rest, in C.
- There is no file system: just blocks.

Tests `sd_hc` and `sd_sc` ([sim/sd_check.py](../sim/sd_check.py)): the program
[sim/tests_soc/sd.c](../sim/tests_soc/sd.c), on a generated SoC with an SPI
([sim/socs/sd.toml](../sim/socs/sd.toml)), against the card model
[sim/tb/sdcard_model.v](../sim/tb/sdcard_model.v), SDHC and SDSC: it initializes, reads an
unwritten block, writes two and reads them back.

### 4.2 Interrupts in C

GCC has no `interrupt` attribute for the PDP-11; `INTERRUPT(name, func)` creates the entry
point in assembler (it saves R0 and R1, calls the C function and returns with RTI):

```c
#include <updp11.h>
volatile unsigned ticks;
void tick(void) { ticks++; }             /* not static: only the assembler calls it */
INTERRUPT(clock_isr, tick)

int main(void)
{
    set_vector(VEC_CLOCK, clock_isr, 0340);
    LKS = CSR_IE;
    spl(0);
    while (ticks < 50)
        cpu_wait();                      /* one second */
    return 0;
}
```

## 5. Fixes to GCC

GCC 16.2's PDP-11 target generated wrong code in six cases. They were found by the `gcc` test
(§6), when comparing with the model, and by the SD card (§4.1). The patches are in
[tools/toolchain/patches/](../tools/toolchain/patches/) and `build.sh` applies them:

1. **`gcc-pdp11-mulhisi3.patch`**: 16 × 16-bit multiplication with a 32-bit result
   (`(long)a * b`, and the 32-bit multiplication built on it). `MUL src,R` with an even R
   multiplies the contents of R, but GCC left the multiplicand in R+1. Now it copies it to R.
2. **`gcc-pdp11-lshr-zero.patch`**: logical right shift with a variable count. It was done as
   "1 to the right and then `n − 1` arithmetic", and with `n = 0` it lost bit 0
   (`x >> 0 ≠ x`).
3. **`gcc-pdp11-cmp-sign.patch`**: signed 32- and 64-bit comparisons. With equal high words,
   the signed branch looked at a signed comparison of the low words (`0x00008000 < 1` was
   true). Now, after the low words, N and V reflect the unsigned comparison, the correct one.
4. **`gcc-pdp11-shift-qi.patch`**: right shifts of bytes (`char`) with `ASH`. The logical one
   shifted left (`ASH` with the count not negated): `(x & 0x40) >> 6` gave 0, and GCC then
   deleted the code that depended on it (`hc = (ocr & 0x40) != 0` was never stored). The
   arithmetic one zero-extended the byte, and a negative `signed char` lost its sign.
5. **`gcc-pdp11-word-field.patch`**: bit fields in 32-bit values (`extract_bit_field`,
   `store_bit_field`, in `expmed.cc`). To pick the word holding the field, GCC assumes bits
   and words are numbered in the same order; on the PDP-11 bits count from the low end and
   words from the high one (it is the only target like that), and `(a & 64L) != 0` looked at
   bit 6 of the high word. Now the word is counted in memory order.
6. **`gcc-pdp11-mov-overlap.patch`**: loading a 32- or 64-bit value into registers from memory
   addressed by the first of them. With `long *p` in R0, `return *p` came out as
   `mov (r0),r0` and `mov 02(r0),r1`: the high word clobbered the pointer. Now the low word is
   loaded first.

Patches 2 and 3 broke libgcc's 32-bit division. Besides, the target's libgcc lacks some
routines that GCC calls without EIS (`__mulhi3`, `__mulsi3`, `__divhi3`, `__modhi3`,
`__xorhi3`, `__xorsi3`): they are in the libc ([sw/c/lib/arith.c](../sw/c/lib/arith.c),
[sw/c/lib/xor.s](../sw/c/lib/xor.s)).

## 6. Tests

`python sim/run.py gcc` ([sim/c_check.py](../sim/c_check.py)) compiles, with and without EIS:
- a generated program with about 550 random 8-, 16- and 32-bit operations, signed and unsigned
  (arithmetic, shifts with variable and constant counts, logic, comparisons, single-bit tests
  and `long` values read and written through pointers), with the expected results computed in
  Python;
- [sw/c/tests/libc.c](../sw/c/tests/libc.c): `printf`, `sprintf`, strings, `strtol`.

Each program runs on the ISA model (without EIS, on a model without EIS) and on the core, in
lockstep with the model, and has to end with `exit 0`.

**On the board** both programs pass in both variants, and the examples give the expected
results. `clock.c` counts 250 ticks in 5 seconds.
