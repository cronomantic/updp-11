# uPDP-11 — Programming the system

*[Español](es/programming.md)*

A guide to writing, loading and running programs on the "classic PDP-11" profile SoC
([rtl/soc/updp11_soc_pdp11.v](../rtl/soc/updp11_soc_pdp11.v)) and on the boards, which add
to it the same peripherals at the same addresses ([soc.md](soc.md) §5.2): memory map,
peripheral registers, interrupts, the ROM monitor, the assembler `tools/asm11.py` and the
loader `tools/load.py`, with complete examples. The instruction set and the addressing modes
are in [isa.md](isa.md); how the SoC is built, in [soc.md](soc.md).

**Notation:** addresses and codes in octal, as at DEC, with the hexadecimal in parentheses:
`177560 (FF70)`.

---

## 1. Memory map

| Range, octal (hex) | What is there | Notes |
|---|---|---|
| `000000`–`000777` (`0000`–`01FF`) | RAM: vector area | The program must write the vectors it uses itself (the monitor sets up none) |
| `001000`–`017377` (`0200`–`1EFF`) | Free RAM for programs | The examples start at `001000 (0200)` |
| `017400`–`017777` (`1F00`–`1FFF`) | RAM used by the monitor | Line buffer at `017400`–`017477`; its stack, from `020000` down. `G` gives programs SP = `017400`, so their stack grows below it |
| `020000`–`157777` (`2000`–`DFFF`) | Free RAM, only with external RAM (`HAS_SRAM = 1`, the boards) | Without it, no memory: an access traps to `004` |
| `160000`–`167777` (`E000`–`EFFF`) | The boards' screen: 40×30 words (character and color) | §2.8. In the classic profile, trap to `004` |
| `170000`–`171777` (`F000`–`F3FF`) | — | Trap to `004` (used by the diagnostics) |
| `172340`–`172357` (`F4E0`–`F4EF`) | Mapping registers KISAR0–7 (the boards; MAPX0–7 at `172360`) | §2.7 |
| `174000`–`175777` (`F800`–`FBFF`) | Monitor ROM, 1 KB | Boots at `174000`. Writes are ignored (no trap) |
| `176000`–`176007` (`FC00`–`FC07`) | GPIO: `GPIO0_CSR`, `_DIR`, `_OUT`, `_IN` | §2.6 |
| `176010`–`176017` (`FC08`–`FC0F`) | Timer: `TIM0_CSR`, `_CSB`, `_CTR` | §2.6 |
| `176020`–`176027` (`FC10`–`FC17`) | SPI (microSD): `SPI0_CSR`, `_DATA`, `_DIV` | §2.6 |
| `176030`–`176037` (`FC18`–`FC1F`) | VGA: `VGA_CSR`, `VGA_FRM` | §2.8 |
| `176040`–`176047` (`FC20`–`FC27`) | PS/2 keyboard: `KBD_CSR`, `KBD_BUF` | §2.8 |
| `176050`–`176057` (`FC28`–`FC2F`) | Sound: `SOUND_FRQ`, `SOUND_VOL` | §2.6 |
| `176060`–`177545` (`FC30`–`FF65`) | — | Trap to `004` (each board may add its own peripherals here: its map) |
| `177546` (`FF66`) | KW11-L line clock: `LKS` | §2.2 |
| `177560`–`177567` (`FF70`–`FF77`) | DL11 console: `RCSR`, `RBUF`, `XCSR`, `XBUF` | §2.1 |
| `177570` (`FF78`) | Console switches / display | §2.5 |
| `177572` (`FF7A`) | SR0: enable mapping (the boards) | §2.7 |
| `177776` (`FFFE`) | PSW | Inside the CPU ([isa.md](isa.md) §6.4) |
| rest of `177550`–`177777` (`FF68`–`FFFF`) | — | Trap to `004` |

- RAM: with external RAM ([soc.md](soc.md) §6), 56 KB (`000000`–`157777`) with a cache
  in front (32 KB on the boards). A hit is almost like block RAM: one access per cycle, with
  one more cycle of latency; a miss costs what a line of the memory does (about 100 cycles
  with the serial SRAM, fewer with the boards' PSRAM, SDRAM or DDR3). There are misses when
  walking more than the cache (one per 16-byte line) and when alternating between two
  addresses a multiple of its size apart. Without the
  SRAM: 8 KB (`000000`–`017777`) in FPGA block RAM, with no wait states.
- The contents of RAM at power-up are undefined.
- The I/O page (`160000`–`177777`, `E000`–`FFFF`, at DEC) only holds the registers in the
  table here. The high byte of an 8-bit register reads as 0 and writing to it does nothing;
  writes to the registers only take effect if they include the low byte (`MOV` or `MOVB` to
  the even address).
- The map comes from the SoC description ([socgen.md](socgen.md)): the Tang Nano 9K's is
  [socs/tang9k.toml](../socs/tang9k.toml), with the full map in
  [socs/updp11_soc_tang9k.md](socs/updp11_soc_tang9k.md) (the other boards add their own
  past `176060`). The classic profile used in the simulations (`socs/pdp11_classic.toml`) is
  the same without the peripherals of `176000`–`176057`. The symbols are in `updp11_soc.mac` (asm11), `updp11_soc.inc` (GNU as) and
  `updp11_soc.h` (C).

---

## 2. Peripherals

### 2.1 DL11 console (`177560`–`177567`)

[rtl/periph/updp11_dl11.v](../rtl/periph/updp11_dl11.v). Serial UART at 115200 baud, 8 data
bits, no parity, 1 stop bit (8N1), on the serial port of the board's USB debugger. A character takes 10
bits: about 87 µs.

| Address | Register | Bits |
|---|---|---|
| `177560 (FF70)` | `RCSR` receiver status | 7 `DONE` (read only): there is a character in `RBUF`. 6 `IE`: interrupt when `DONE` = 1. The rest, 0 |
| `177562 (FF72)` | `RBUF` received data (read only) | 7–0 character. 15 `ERROR` = `OVERRUN` or `FRAMING`. 14 `OVERRUN`: a character arrived with `DONE` still 1 (the previous one was lost). 13 `FRAMING`: the character arrived without a stop bit. The rest, 0 |
| `177564 (FF74)` | `XCSR` transmitter status | 7 `READY` (read only): the transmitter is free. 6 `IE`: interrupt when `READY` = 1. The rest, 0 |
| `177566 (FF76)` | `XBUF` data to transmit (write only) | Writing bits 7–0 sends the character and lowers `READY` until it has gone out (stop bit included). Reads as 0 |

- **Reading `RBUF`** (word or byte) clears `DONE` and `OVERRUN`. `FRAMING` always describes
  the last character received.
- **Writing to `XBUF` with `READY` = 0 does nothing:** the character is lost. Wait for
  `READY` before each character. There is no queue: `READY` = 1 means the line is free.
- Since `DONE` and `READY` are bit 7, they are tested with `TSTB` and `BPL`/`BMI`:
  `tstb @#177564` / `bpl wait`.
- `MOVB @#RBUF,R0` sign-extends bit 7; to keep the 7-bit character: `bic #177600,r0`.
- After reset (or the `RESET` instruction): `DONE` = 0, both `IE` = 0 and `READY` = 1.

**Interrupts.** Two requests: receive (vector `060 (30)`) and transmit (vector `064 (34)`),
both at priority 4. As at DEC, the request is raised when the condition (`DONE` and `IE`, or
`READY` and `IE`) **becomes** true, also when setting `IE` with the flag already 1, and it is
withdrawn when the CPU accepts it or if the condition stops holding. Consequences:

- Setting `IE` in `XCSR` with the transmitter free requests an interrupt right away. Each
  character written to `XBUF` inside the handler produces another one when it has gone out.
  If the handler writes nothing, no more come: to start again, set `IE` again (clearing it
  first) or write a character.
- The receive handler has to read `RBUF`: if `DONE` stays 1, the following characters do
  not request an interrupt (and set `OVERRUN`).

### 2.2 KW11-L line clock (`177546`)

[rtl/periph/updp11_kw11l.v](../rtl/periph/updp11_kw11l.v). A single register:

| Address | Register | Bits |
|---|---|---|
| `177546 (FF66)` | `LKS` | 7 `MONITOR`: set to 1 on every tick; writing a 0 to it clears it (writing a 1 leaves it as it is). 6 `IE`: every tick requests an interrupt. The rest, 0 |

- **50 ticks per second**: one tick every 500,000 cycles of the 25 MHz clock (20 ms). The
  divider comes from the SoC parameters `CLK_HZ` and `LINE_HZ`.
- Interrupt: vector `100 (40)`, priority 6. With `IE`, every tick raises the request; it is
  withdrawn when the CPU accepts it or when writing `IE` = 0. It is a single flag: if the CPU
  does not accept it before the next tick (for example, because it runs at priority 6 or 7),
  the two ticks count as one interrupt.
- The handler does not need to touch `LKS` to withdraw the request.
- Without interrupts, by polling: wait for `MONITOR` with `tstb @#177546` / `bpl …` and clear
  it with `bicb #200,@#177546` (keeps `IE`). `clr @#177546` clears everything.
- `mov #100,@#177546` sets `IE` and clears `MONITOR`.
- After reset: `IE` = 0, `MONITOR` = 0.

### 2.3 Interrupt controller

[rtl/soc/updp11_intc.v](../rtl/soc/updp11_intc.v). It receives the requests from the
peripherals, presents the one with the **highest priority** to the CPU (on a tie, the one
earlier in the table) with its vector, and returns the acknowledge to that source when the
CPU accepts it.

| Source | Vector, octal (hex) | Priority |
|---|---|---|
| Console, receive | `060 (30)` | 4 |
| Console, transmit | `064 (34)` | 4 |
| Line clock | `100 (40)` | 6 |

How to use an interrupt:

1. Write the vector: the handler address at `vector` and its PSW at `vector + 2` (usually
   `340`, priority 7, so that nothing interrupts it). With the assembler: `. = 100` /
   `.word tick, 340`.
2. Set `IE` in the peripheral's register.
3. Lower the CPU priority below the source's: `mtps #0` or `spl 0`. **After reset the
   priority is 7 and the monitor does not change it**, so a program started with `G` begins
   with interrupts closed.
4. The handler ends with `RTI`, which restores the PC and the PSW. If it uses registers, it
   saves and restores them (`mov r0,-(sp)` … `mov (sp)+,r0`).

The CPU accepts the interrupt between instructions if its priority is higher than the PSW's
([isa.md](isa.md) §6.3). `WAIT` sleeps until then.

### 2.4 The RESET instruction

`RESET` (`000005`) pulses the INIT signal, which resets the peripherals like the board
reset: the DL11 (both `IE`, `DONE`, `OVERRUN` and the UART: **a character being sent or
received is cut short**) and the KW11-L (`IE`, `MONITOR` and its counter). It does not reset
the CPU (registers, PSW) or the memory. Before a `RESET`, wait for `READY` if you have just
written to the console.

### 2.5 Switches and display (`177570`)

As on DEC panels, a single address with two registers:

- **Reading** `177570 (FF78)` gives the **switch** register: those of the virtual panel
  ([§5.1](#51-debugger-and-front-panel)), which the PC sends to the board when they change
  (`python tools/updp11dbg.py sw V` too). Without a panel, they are 0.
- **Writing** to it changes the **display** register, which the panel shows on its DATA
  lights while the CPU runs (`python tools/updp11dbg.py disp` reads it). It accepts `MOVB` to
  each byte.
- RESET (or `bus_init`) clears the display; the switches do not change.

```
        mov @#177570, r0        ; read the switches
        mov r0, @#177570        ; and show them on the lights
```

### 2.6 GPIO, timer, SPI and sound (the boards)

Peripherals from the library ([soc.md](soc.md) §8), in the DEC style (bit 7 done or ready,
bit 6 IE):

| Peripheral | Registers | Vector | On the board |
|---|---|---|---|
| GPIO, 5 bits | `176000 (FC00)` CSR, DIR, OUT, IN | `300 (C0)`, BR4 | bits 3–0: four LEDs (they show the status unless DIR makes them outputs); bit 4: the button S2, 1 = pressed |
| Timer | `176010 (FC08)` CSR, CSB, CTR | `304 (C4)`, BR6 | its waveform goes to an LED |
| Sound | `176050 (FC28)` FRQ, VOL | — | HDMI audio: one voice; the note of f Hz is `FRQ = 25000000 / (16 × f) − 1` and the volume, from 0 to 15 |
| SPI | `176020 (FC10)` CSR, DATA, DIV | `310 (C8)`, BR4 | microSD (CS0); in C, `sd.h` ([c.md](c.md) §4.1) |

```
        .include "updp11_soc.mac"       ; from sw/socs/tang9k (Assembler(include_dirs))
        mov #17, @#GPIO0_DIR            ; the 4 LEDs, owned by the program
        mov #5, @#GPIO0_OUT             ; LED1 and LED3 on
```

### 2.7 Mapping registers (the boards): the 8 MB of RAM

By default, the CPU sees 56 KB of RAM (`000000`–`157777`). With the mapping registers
([soc.md](soc.md) §4.2), each of the 8 pages of 8 KB of the 16-bit space is placed in any of
the 1,023 frames of 8 KB of RAM (8,184 KB, 23-bit physical addresses) or in the I/O page.
They are the kernel-mode page registers of the KT11, simplified, plus one of our own:

- **KISARn** (`172340 + 2n`): frame of page n, in bits 15–7 (the value is the physical
  address / 64: frame × `200`), the frames below 4 MB. `177600` (`MAP_IO`) on page 7 is the
  I/O page.
- **MAPXn** (`172360 + 2n`): bit 22 of the physical address of page n (the frames from
  4 MB up); 0 after a reset.
- **SR0** (`177572`): bit 0 (`MAP_EN`), enable. RESET turns it off.
- When not enabled, pages 0–6 are the usual RAM and page 7 is the I/O page. Before enabling,
  load all eight KISARs, with page 7 at `MAP_IO`.

```
        .include "updp11_soc.mac"       ; from sw/socs/tang9k
        clr @#KISAR0                    ; pages 0-6: identity
        mov #200, @#KISAR1
        ...                             ; KISAR2-6: 400, 600, 1000, 1200, 1400
        mov #MAP_IO, @#KISAR7           ; page 7: I/O
        mov #MAP_EN, @#SR0
        mov #5000, @#KISAR5             ; page 5 (120000) -> frame 20. (500000)
```

In C, `sw/c/examples/mapping.c` walks this way through the first 192 KB that cannot be
seen without mapping.

### 2.8 Screen and keyboard (the boards)

The picture over HDMI and a PS/2 keyboard ([soc.md](soc.md) §8.6, §8.7):

- **Screen** of 40×30 characters at 640×480, 60 Hz. Each character is a word at
  `160000 + 2 × (row × 40 + column)`: the low byte is the code (the project's own font:
  ASCII, Spanish letters at `10`–`1F`, block graphics at `80`–`FF`) and the high byte the
  color (bits 11–8 ink, 15–12 background, out of 16: `COLOR_BLACK` … `COLOR_WHITE`). `MOVB`
  to the even address changes only the character; to the odd one, only the color. At
  power-up, everything is 0 (black).
- **VGA_CSR** (`176030`): bit 7 VBL, set to 1 at the start of every vertical retrace (60 per
  second; cleared by writing 0), and bit 6 IE: interrupt through vector `314 (CC)`.
  **VGA_FRM** (`176032`) counts frames.
- **User characters**, as on the VIC-20 or the C64: with bit 0 of VGA_CSR (`VGA_UCH`) set to
  1, codes `C0`–`FF` come from 64 characters in RAM instead of the fixed font. They are
  defined by writing to **VGA_UADR** (`176034`) the address, (code − `C0`) × 8 + row, and
  then the rows one after another to **VGA_UDAT** (`176036`), which advances by itself.
- **Keyboard**: like the console receiver. **KBD_CSR** (`176040`): bit 7 DONE, bit 6 IE
  (vector `320 (D0)`); **KBD_BUF** (`176042`): the byte the keyboard sends (scan codes from
  set 2: pressing A gives `1C`; releasing it, `F0 1C`) and, in bits 15–13, the errors.
  Reading BUF clears DONE. The translation to ASCII is up to the program.

```
        .include "updp11_soc.mac"       ; from sw/socs/tang9k
        mov #7101, @#VGA_SCREEN         ; 'A' (101), yellow ink (16), black background
kwait:  tstb @#KBD_CSR                  ; DONE is bit 7
        bpl kwait
        mov @#KBD_BUF, r0
```

In C, `sw/c/examples/screen.c`.

---

## 3. The ROM monitor

[sw/monitor/monitor.s](../sw/monitor/monitor.s) (the core, in `core.s`), at
`174000`–`175777`. It starts on reset (the board's S1) and talks over the console at 115200 8N1, by
polling (it uses no interrupts). A session, with `sw/examples/hello.s` already loaded:

```
uPDP-11 monitor
E addr [n] | D addr v... | G addr  (octal; 0x = hex)
@ E 1000 3
001000: 012701 15C1
001002: 001030 0218
001004: 112100 9440
@
```

| Command | Effect |
|---|---|
| `E addr [n]` | Examines n words from addr (1 if n is not given; nothing if n = 0). Each line: address, value in octal and in hexadecimal |
| `D addr v1 v2 ...` | Deposits the words v1, v2… at addr, addr+2… |
| `G addr` | Runs at addr with SP = `017400 (1F00)` |

- One command per line, in upper or lower case. The monitor echoes; backspace (`010`) and
  DEL (`177`) erase; a line takes 62 characters (the rest are ignored) and ends with CR.
- Numbers in octal; with a `0x` prefix, in hexadecimal (`E 0x200` = `E 1000`). Separated by
  spaces.
- `E` and `D` round addr down to even. `G` does not: `G` to an odd address causes a trap to
  `004`.
- An unknown command, a badly written number or something extra at the end: it answers ` ?`
  and goes back to the `@ ` prompt.
- `G` jumps with `JMP` and does not change the PSW (priority 7 after reset). R0–R5 hold
  whatever the monitor left in them.

**Entry points** (the only fixed addresses in the ROM):

| Address | Use |
|---|---|
| `174000 (F800)` | Cold start, with the banner |
| `174002 (F802)` | Return to the monitor without the banner: a program can end with `JMP @#174002` |

On return, the monitor sets up its own stack (SP = `020000`) and does not touch the PSW, the
vectors or the peripherals. If the program left interrupts open, their handlers keep working
under the monitor: before returning, clear the `IE` bits and raise the priority
(`mtps #340`).

**On the boards** the ROM is [sw/monitor/boot.s](../sw/monitor/boot.s): the same
monitor, but the cold start does a RESET and first looks for a **firmware** in the
flash (at the address of the SoC description, with a header and a checksum:
[soc.md](soc.md) §8.9). If there is one, it copies it to RAM and jumps to its entry point
with SP = `017400`; if not, if the checksum does not match or if the button S2 is held at
boot, it says so and enters the monitor.
It is written with `python tools/flash.py program prog.s` (assembled with `asm11`; the entry
point is the one in `.end`):

```
python tools/flash.py id                        JEDEC ID of the flash
python tools/flash.py program prog.s --boot     program, verify and boot
python tools/flash.py erase                     no firmware
```

**Memory it uses:** `017400`–`017777` (`1F00`–`1FFF`): the line buffer (64 bytes from
`017400`) and its stack, which grows down from `020000`. A program must not put anything
there if it intends to return to the monitor or to be loaded with `load.py`.

---

## 4. The assembler `tools/asm11.py`

An assembler, a subset of MACRO-11. It assembles the monitor ROM (`mkrom.py`), the boards'
firmware, the programs of `load.py` and the tests. The assembler itself is `as11`, in C,
the toolchain's ([toolchain.md](toolchain.md) §1); `tools/asm11.py` builds it with the PC's
C compiler (into `toolchain/build/`) and gives it to the Python tools and to the command
line:

```
python tools/asm11.py program.s                 # lists address: word, in octal and hex
python tools/asm11.py program.s -l program.lst  # the listing (§4.6)
python tools/asm11.py program.s -I dir          # another directory for .include
toolchain/build/as11 -I sw/include -o program.bin program.s    # as11 itself: the image
```

It reports every error of the program at once, one per line (`file:line: message: the
line`). A macro that runs away (50 nested expansions, or 100,000 in a pass) stops the
assembly.

### 4.1 Lines

```
; comment
label:      instruction  operands       ; comment
name = expression                       ; symbol
. = expression                          ; origin (also .=expression)
```

- Upper and lower case are the same (in instructions, registers and symbols).
- Labels and symbols: a letter, `_` or `$` first, and then letters, digits, `_`, `$` or `.`.
  There can be several labels on one line.
- **Local labels**, as in MACRO-11: `1$:`, `2$:`… are valid only between two normal labels,
  and each stretch can reuse them (`br 1$` jumps to the `1$` of the stretch); the same one
  twice in a stretch is an error.
- Upper and lower case are the same in symbols: a label defined twice, or a `NAME = value`
  on a name that is a label (`XM_WIN` and `xm_win:`), is an error.
- A symbol can be used before it is defined: the assembler repeats its passes until every
  symbol keeps its value (the long jumps, §4.4, can change sizes), and then makes the final
  one. A symbol that is never defined is an error.
- The origin starts at 0: every program starts with `. = address`.

### 4.2 Numbers and expressions

| Form | Value |
|---|---|
| `177560` | Octal (the default, as at DEC). `8` or `9` without a point is an error |
| `10.` | Decimal (with a trailing point) |
| `0xFF70` | Hexadecimal |
| `'A` | Character code (`'A` = 101). `' ` is the space; `';` works too |
| `"AB` | Two characters in a word, the first in the low byte, as in MACRO-11 (`"AB` = 041101) |
| `.` | Current address |

Expressions: terms joined by `+`, `-`, `*`, `/` (unsigned), `&` (and) and `!` (or), with `-`
in front to negate: `buf+40.`, `end-start`, `-2`, `'a-'A`, `row*40.`. As in MACRO-11, they
are evaluated **left to right, with no precedence**: `2+3*4` is 20; `<>` group: `2+<3*4>`
is 14. The result is taken in 16 bits.

### 4.3 Directives

| Directive | Effect |
|---|---|
| `.word e1, e2, ...` | Words (at an even address; otherwise, an error) |
| `.byte e1, e2, ...` | Bytes |
| `.ascii /text/` | The characters of the text; the delimiter is the first character after the directive (`/…/`, `"…"`…). Inside, `;` and `'` are text. `<e>` puts a byte between texts: `.ascii <15><12>/hello/<0>` |
| `.asciz /text/` | The same, with a 0 at the end |
| `.blkb n` | n zero bytes |
| `.blkw n` | n zero words |
| `.even` | Advances to the next even address (after `.byte` or `.ascii`, before code or `.word`) |
| `. = e` | Sets the origin to e (gaps have no contents: they are not loaded) |
| `.end [e]` | End of the program; anything after it is ignored. e is the entry address, used by `load.py` |
| `.include "f"` | Includes another source; it is looked up next to the including file, in the given directories and in `sw/include` (where the classic profile's `updp11_soc.mac` lives) |
| `.macro`, `.rept`, `.irp`, `.irpc`, `.if`, `.iif` | §4.5 |
| `.error text` | An error with that text; under `.if` or `.iif`, a check: `.iif gt <.-B6>, .error the code is too long` |

### 4.4 Instructions and operands

All those in [isa.md](isa.md) with their DEC names: double operand (`MOV`… `SUB`, with the
byte ones), single operand (`CLR`… `ASL` and their `…B`, `SWAB`, `SXT`, `MTPS`, `MFPS`,
`JMP`), branches (with the aliases `BHIS` = `BCC` and `BLO` = `BCS`), `SOB R,addr`,
`JSR R,dst`, `RTS R`, `MARK n`, `SPL n`, `XOR R,dst`, `EMT [n]`, `TRAP [n]` (n = 0 if
omitted), `HALT`, `WAIT`, `RTI`, `RTT`, `BPT`, `IOT`, `RESET`, `NOP` and the condition-code
ones `CLC CLV CLZ CLN CCC SEC SEV SEZ SEN SCC`.

**EIS with the source first:** `MUL src,R`, `DIV src,R`, `ASH src,R`, `ASHC src,R`
(`mul #3,r1`, `ash #-2,r0`).

| Operand | Mode |
|---|---|
| `R0`…`R7`, `SP`, `PC` | 0 |
| `(R)`, `(R)+`, `@(R)+`, `-(R)`, `@-(R)` | 1, 2, 3, 4, 5 |
| `X(R)`, `@X(R)` | 6, 7 (X is an expression); `@(R)` = `@0(R)` |
| `#e` | Immediate (27) |
| `@#e` | Absolute (37) |
| `e` | PC-relative (67): the assembler computes the offset |
| `@e` | Relative deferred (77) |

- Branches and `SOB` give an error if the target is out of reach (§5 of [isa.md](isa.md));
  the message names the long jump to use.
- **Long jumps**: `jbr`, `jeq`, `jne`, `jge`, `jlt`, `jgt`, `jle`, `jpl`, `jmi`, `jhi`, `jlos`,
  `jvc`, `jvs`, `jcc`, `jcs`, `jhis`, `jlo` (a `J` in place of the `B`) are the branch when
  the target is within reach (2 bytes) and otherwise the opposite branch over a `JMP` to the
  target (6 bytes; `jbr`, only the `JMP`: 4 bytes). The assembler chooses: `jne error` is
  written without counting. The plain branches stay exact, so the size of the code never
  changes without asking for it.
- It does not check operands the CPU rejects: `mov -(pc),r0` assembles and traps to `010`
  at run time. There are no `.globl` or sections: a program is one source with its
  `.include`s.

### 4.5 Macros and conditional assembly

As in MACRO-11:

```
        .macro push r           ; parameters by name
        mov r, -(sp)
        .endm

        .macro save a, b=r2, c  ; b has a default value; c, if omitted, is blank
        push a
        push b
        .if nb <c>              ; only if c was given
        push c
        .endc
        .endm

        save r1                 ; push r1, push r2
        save r3, r4, <r5>       ; <> keep commas inside an argument
```

- In the body, every parameter name is replaced by its argument (also inside texts). An
  apostrophe next to a name joins it to the text around: with `n` = 7, `x'n:` is the label
  `x7:`.
- Each expansion has its **own local labels** (`1$`…): a macro can use them however many
  times it is called, and the `1$` of the code around it is not affected.
- `.mexit` leaves the expansion. A macro is defined before it is used, and it cannot be
  called like an instruction (`mov`, `br`…).
- `.rept n` … `.endr` repeats the lines n times; `.irp x, <a, b, c>` … `.endr`, once for each
  item with `x` replaced; `.irpc x, <abc>`, once for each character. Each repetition also has
  its own local labels.
- `.if cond args` … `.endc`, with `.iff` (what follows, if the condition was false), `.ift`
  (if it was true) and `.iftf` (always); they nest. Conditions: `eq`, `ne`, `gt`, `lt`, `ge`,
  `le` (an expression against 0, signed), `df`, `ndf` (a symbol defined or not), `b`, `nb`
  (an argument blank or not, usually `<c>`), `idn`, `dif` (two arguments the same or not,
  upper and lower case being equal).
- `.iif cond args, statement`: the statement only if the condition holds.

### 4.6 Listing

With `-l` (and in the builds: `tools/images.py` leaves `fw.lst` and `rom.lst` next to the
`.sym` files in `build/<profile>/`, `tools/flash.py program` leaves `prog.lst` next to the source
and `tools/mkrom.py` the ROM's next to its `.hex`), each source line comes with its address
and its code in octal and hexadecimal; at the end, the symbols:

```
001000 (0200)  012700 (15C0)  000012 (000A)                  prog.s:3         start:  mov #10., r0
001004 (0204)  000002 (0002)                               + prog.s:5 (two)           .word 2
                                                           - prog.s:9                 .word 99
```

`+` marks the lines of an expansion (macro, `.rept`, `.irp`) and `-` those that a conditional
left out. The texts and `.blk` show their first bytes.

---

## 5. Loading and running: `tools/load.py`

```
python tools/load.py program.s [options]
```

Requires `pyserial`. With the board programmed and the monitor running:

1. Assembles the program with `asm11.py`.
2. Synchronizes with the monitor (looks for the `@ ` prompt).
3. Deposits each run of consecutive words with `D` commands of up to 60 characters.
4. Reads it back with `E` and compares (detects transmission errors).
5. Runs it with `G` at the address in `.end start` (without `.end` with an address, at the
   first address of the program).
6. Stays as a terminal: shows what the board writes and sends it the keyboard (Enter is sent
   as CR). Ctrl+] or Ctrl+C to quit.

| Option | Effect |
|---|---|
| `-p COMn`, `--port COMn` | Serial port; by default it finds the board's UART by itself (the second interface of its USB debugger) |
| `-b N`, `--baud N` | 115200 by default |
| `--entry ADDR` | Entry address instead of the one in `.end` (octal; `0x` hex) |
| `--no-verify` | Does not read back with `E` |
| `--no-run` | Only loads (and verifies) |
| `--no-terminal` | Runs and exits |

- It refuses to load a program that writes into the ROM, and warns if it uses
  `017400`–`017777` (the monitor area).
- Everything the program assembles is loaded, vectors included: the `.word`s at `000100` of
  a program with interrupts go in the same load.
- To return to the monitor without pressing reset, the program ends with `jmp @#174002`;
  then `E`, `D`, `G` can be used from the terminal.

Without the tool, any terminal at 115200 8N1 will do: type the `D` commands by hand (the
output of `python tools/asm11.py program.s` gives the words) and then `G`.

### 5.1 Debugger and front panel

The same serial line carries a debug interface ([soc.md](soc.md) §7): halt, continue, single
step, two PC breakpoints, registers and memory (also with the CPU running). It does not use
the monitor, so it works even if the program has overwritten it. It is entered with a BREAK
and a signature that no terminal sends by accident; when it ends, the line is the console
again. While it lasts, a program writing to the console waits, and what is typed does not
reach it.

From the command line (numbers in octal; `0x` for hexadecimal):

```
python tools/updp11dbg.py halt              halt; shows the PC
python tools/updp11dbg.py regs              registers and PSW (halts the CPU if needed)
python tools/updp11dbg.py step 5            five instructions, one at a time
python tools/updp11dbg.py mem 1000 8        examine 8 words
python tools/updp11dbg.py dep 2000 1 2 3    deposit words
python tools/updp11dbg.py set pc 1000       change a register (r0..r7, sp, pc, psw)
python tools/updp11dbg.py bp 0 1020         breakpoint 0 at 1020 (bp 0 off: remove it)
python tools/updp11dbg.py run               continue
python tools/updp11dbg.py load prog.s --run load (much faster than load.py) and run
```

The **front panel** (`python tools/panel.py`) opens the port and also acts as a terminal:

- **ADDRESS** and **DATA**: address and data lights, in groups of 3 bits (octal), with their
  value in octal and hexadecimal next to them. With the CPU halted, ADDRESS is the PC.
- **SWITCHES**: the switch register; each one is toggled by clicking it.
- **LOAD ADRS** (address ← switches), **EXAM** (reads memory; pressed again, advances to the
  next word), **DEP** (writes the switches; again, advances), **START** (PC ← address and
  continue), **CONT**, **HALT**, **STEP**, **BP0**/**BP1** (breakpoint at the address in the
  switches; again, remove it) and **Load...** (assembles a `.s`, deposits it and leaves the
  PC at its entry point: CONT runs it).
- With the CPU halted, the registers and the PSW are shown; while it runs, the panel checks
  every second whether it has halted by itself (HALT, breakpoint), except while typing in
  its console.

---

## 6. Examples

All three assemble with `tools/asm11.py` and have been run with the real monitor, on the ISA
model with an emulated DL11 and KW11-L and in the RTL simulation of the SoC
(`sim/tb/tb_soc_pdp11.v`), loaded with `D` commands and started with `G 1000`. They are
loaded with `python tools/load.py file.s`. They are in [sw/examples/](../sw/examples/):
`squares.s`, `name.s` and `clock.s`.

### 6.1 Writing to the console by polling, with subroutines, MUL and DIV

Prints a table of the squares from 1 to 12 in decimal. `putdec` is recursive: it divides by
10, saves the digit on the stack, prints the more significant ones first and then its own.

```
; squares.s - Table of squares on the console, by polling
;
;   python tools/load.py squares.s
;
; Shows subroutines with JSR PC / RTS PC, the stack, MUL and DIV.

XCSR = 177564                   ; console: transmitter status (bit 7 READY)
XBUF = 177566                   ; console: byte to transmit

        . = 1000
start:  mov #crlf, r0
        jsr pc, puts            ; start on a new line
        mov #1, r4              ; r4 = n
loop:   mov r4, r1
        jsr pc, putdec          ; n
        mov #times, r0
        jsr pc, puts            ; " * "
        mov r4, r1
        jsr pc, putdec          ; n
        mov #equals, r0
        jsr pc, puts            ; " = "
        mov r4, r1
        mul r4, r1              ; r1 = r1 * r4 (odd R: low part only)
        jsr pc, putdec          ; n*n
        mov #crlf, r0
        jsr pc, puts
        inc r4
        cmp r4, #12.
        blos loop               ; up to n = 12
        jmp @#174002            ; back to the monitor

; putdec: print r1 (0..32767) in decimal. Changes r0 and r1.
putdec: clr r0                  ; 32-bit dividend r0:r1 = r1
        div #10., r0            ; r0 = quotient, r1 = remainder
        mov r1, -(sp)           ; save the digit
        mov r0, r1              ; any more significant digits left?
        beq pd_1
        jsr pc, putdec          ; those first (recursion)
pd_1:   mov (sp)+, r0
        add #'0, r0
        jsr pc, putc
        rts pc

; puts: print the zero-terminated string pointed to by r0. Changes r0 and r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: print the character in r0, waiting for the transmitter to be free.
putc:   tstb @#XCSR             ; N = bit 7 = READY
        bpl putc
        movb r0, @#XBUF
        rts pc

times:  .asciz / * /
equals: .asciz / = /
crlf:   .byte 15, 12, 0
        .even

        .end start
```

Output:

```
@ G 1000
1 * 1 = 1
2 * 2 = 4
3 * 3 = 9
4 * 4 = 16
5 * 5 = 25
6 * 6 = 36
7 * 7 = 49
8 * 8 = 64
9 * 9 = 81
10 * 10 = 100
11 * 11 = 121
12 * 12 = 144

@
```

### 6.2 Reading the keyboard

Asks for a name, reads it with echo and backspace, and says hello. An empty line returns to
the monitor.

```
; name.s - Read a line from the keyboard with echo and answer
;
;   python tools/load.py name.s
;
; Backspace (010) and DEL (177) erase. An empty line returns to the monitor.

RCSR = 177560                   ; console: receiver status (bit 7 DONE)
RBUF = 177562                   ; console: received character
XCSR = 177564
XBUF = 177566
LMAX = 40.                      ; maximum characters

        . = 1000
start:  mov #prompt, r0
        jsr pc, puts
        mov #buf, r3            ; r3 = next free position
rdloop: jsr pc, getc
        cmpb r0, #15            ; CR: end of line
        beq eol
        cmpb r0, #10            ; backspace
        beq rubout
        cmpb r0, #177           ; DEL
        beq rubout
        cmp r3, #buf+LMAX       ; buffer full: ignored
        bhis rdloop
        movb r0, (r3)+
        jsr pc, putc            ; echo
        br  rdloop
rubout: cmp r3, #buf            ; nothing to erase
        blos rdloop
        dec r3
        mov #bs, r0             ; backspace, space, backspace
        jsr pc, puts
        br  rdloop
eol:    cmp r3, #buf            ; empty line: quit
        beq quit
        clrb (r3)               ; terminate the string
        mov #hello, r0
        jsr pc, puts
        mov #buf, r0
        jsr pc, puts
        mov #bang, r0
        jsr pc, puts
        br  start
quit:   jmp @#174002

; getc: wait for a character and leave it in r0 (7 bits).
getc:   tstb @#RCSR             ; N = bit 7 = DONE
        bpl getc
        movb @#RBUF, r0         ; reading RBUF clears DONE
        bic #177600, r0         ; drop the sign extension and bit 7
        rts pc

; puts and putc as in squares.s
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

prompt: .byte 15, 12
        .asciz /What is your name? /
hello:  .byte 15, 12
        .asciz /Hello, /
bang:   .asciz /!/
bs:     .byte 10, 40, 10, 0
buf:    .blkb LMAX+1
        .even

        .end start
```

A session:

```
@ G 1000
What is your name? Ana
Hello, Ana!
What is your name? PDP-11
Hello, PDP-11!
What is your name? 
@
```

### 6.3 Line clock interrupt with WAIT

Counts five seconds. The handler only counts ticks; the main program sleeps with `WAIT` and,
every 50 ticks, prints a number. Before returning to the monitor it closes the interrupts.

```
; clock.s - Count 5 seconds with the line clock interrupt and WAIT
;
;   python tools/load.py clock.s
;
; The KW11-L gives 50 ticks per second. Each tick interrupts through vector 100;
; the main program sleeps with WAIT between ticks.

LKS  = 177546                   ; KW11-L: bit 7 MONITOR, bit 6 IE
XCSR = 177564
XBUF = 177566
HZ   = 50.                      ; ticks per second

        . = 100                 ; line clock vector
        .word tick, 340         ; handler PC and PSW (priority 7)

        . = 1000
start:  mov #15, r0
        jsr pc, putc
        mov #12, r0
        jsr pc, putc            ; CR LF
        clr r4                  ; r4 = seconds
        clr @#ticks
        mov #100, @#LKS         ; IE: one interrupt per tick
        mtps #0                 ; priority 0: the clock (BR6) can now come in
idle:   wait                    ; sleep until the next interrupt
        cmp @#ticks, #HZ
        blo idle
        sub #HZ, @#ticks        ; a single instruction: a tick cannot split it
        inc r4
        mov r4, r0
        add #'0, r0
        jsr pc, putc            ; "1", "2"...
        mov #' , r0
        jsr pc, putc
        cmp r4, #5
        blo idle
        mtps #340               ; priority 7 again
        clr @#LKS               ; no IE: the clock stops interrupting
        jmp @#174002            ; back to the monitor

; Handler: runs with the vector's PSW (priority 7, no nesting).
tick:   inc @#ticks
        rti                     ; restores PC and PSW from the stack

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

ticks:  .word 0

        .end start
```

Output (one digit per second): `1 2 3 4 5`.

Details it shows:

- The vector is loaded with the program (`. = 100`). Its PSW, `340`, makes the handler run
  at priority 7.
- `mtps #0` opens the interrupts: without it none comes in (the priority after reset is 7).
- `WAIT` wakes up with any accepted interrupt; that is why the program checks the count
  again.
- `sub #HZ,@#ticks` reads, subtracts and writes in a single instruction: the tick cannot
  arrive in the middle. With two instructions (`mov @#ticks,r0` … `mov r0,@#ticks`) one
  could be lost.

### 6.4 More examples in the repository

- [sw/examples/hello.s](../sw/examples/hello.s): "Hello" by polling, the bare minimum.
- [sw/examples/greet.s](../sw/examples/greet.s): a program with libsys (its screen and its
  keyboard by interrupts), for `as11` and `ld11` or for Asm, the assembler of the machine
  itself ([utils.md](utils.md) §6).
- [sw/examples/cachetest.s](../sw/examples/cachetest.s): test of a board's cache, to run from
  the BASIC ([tang20k.md](tang20k.md) §3).
- [sw/examples/memtest.s](../sw/examples/memtest.s): test of the 56 KB of RAM with the
  serial SRAM ([soc.md](soc.md) §6): five passes (four by word and one by bytes) that write
  and check `003000`–`016777` and `020000`–`157777`; on an error it reports the address,
  what it read and what it expected. Without the SRAM it traps to `004` when going past
  `017777`.
- [sim/soc_check.py](../sim/soc_check.py) (program `IRQ`): console output with the transmit
  interrupt, as well as the line clock.
- [sim/tests/](../sim/tests/): test programs for the core (interrupts, traps, faults, mapped
  PSW, EIS).
- [sw/monitor/monitor.s](../sw/monitor/monitor.s): reading lines, numbers in octal and
  hexadecimal, formatted output.
- [sw/c/examples/board.c](../sw/c/examples/board.c): in C, the boards' peripherals (LEDs
  with timer interrupts, the button, microSD):
  `python tools/cc.py board sw/c/examples/board.c --soc sw/socs/tang9k`.
