# uPDP-11 — Architecture and instruction set

*[Español](es/isa.md)*

The programmer's view of the `updp11` CPU: registers, PSW, memory, addressing modes, every
instruction with its flags, traps and interrupts. It describes **this implementation**; where
it departs from DEC's PDP-11 it says so (§8). The executable reference is the model
`model/pdp11_isa.py` (with the ALU in `model/alu_ref.py`): the semantics of a PDP-11/40 as
SIMH implements it. The RTL is verified against that model ([plan.md](plan.md)).

How the core is built inside: [core.md](core.md). The concrete system (memory map,
peripherals, monitor) and how to program it: [programming.md](programming.md).

**Notation:** numbers in octal, as at DEC, with the hexadecimal in parentheses:
`177776 (FFFE)`. In the instruction formats, each letter is one octal digit:

| Letters | Meaning |
|---|---|
| `SS` | Source operand: mode (3 bits) and register (3 bits) |
| `DD` | Destination operand: mode and register |
| `R` | Register (0–7) |
| `XXX` | 8-bit branch offset (signed) |
| `NN` | 6-bit number (SOB, MARK) |

In the flag tables: `*` = set from the result, `0` / `1` = set to that value, `–` =
unchanged. The hexadecimal of each code is in the summary table (§9).

---

## 1. Programming model

### 1.1 Registers

Eight 16-bit registers, all general purpose as far as the instructions are concerned:

| Register | Name | Use |
|---|---|---|
| R0–R5 | — | General. `JSR`/`RTS` and `MARK` usually use R5 as the link; MUL, DIV, ASHC use pairs (R, R\|1) |
| R6 | SP | Stack pointer. Traps, interrupts, `JSR` and `RTS` use it. It grows downwards; `-(SP)` pushes, `(SP)+` pops |
| R7 | PC | Program counter. Always even. Reading a word with `(PC)+` reads the next word of the code: that is how the immediate and absolute modes work (§2.2) |

There are no spare registers and no separate kernel and user stacks: a single SP.

### 1.2 PSW (processor status word)

| Bits | Name | Meaning |
|---|---|---|
| 15–8 | — | No function in this implementation (there are no processor modes). `MTPS` does not change them |
| 7–5 | Priority | 0–7. An interrupt is taken only if its priority is **higher** than this (§6.3) |
| 4 | T | Trace bit. It exists but **has no effect**: there is no trace trap (§8) |
| 3 | N | Negative: sign bit of the result |
| 2 | Z | Zero: the result is 0 |
| 1 | V | Arithmetic overflow |
| 0 | C | Carry (or borrow in subtractions and comparisons) |

After reset the PSW is `000340 (00E0)`: priority 7, interrupts locked out. The PSW can also be
read and written as memory at `177776 (FFFE)` (§6.4).

### 1.3 Memory

- A **64 KB** space of byte addresses, `000000`–`177777` (`0000`–`FFFF`).
- **Word** = 16 bits = 2 bytes, in *little-endian* order: the low byte at the even address,
  the high byte at the next, odd one. The word `012700 (15C0)` at `001000` leaves `300 (C0)` at
  `001000` and `025 (15)` at `001001`.
- Words must be at an **even address**. A word access to an odd address, or fetching an
  instruction from an odd address, causes a trap to `004 (04)`. Byte accesses can go to any
  address.
- What lives at each address is up to the SoC. An access where there is nothing ends in a bus
  error: trap to `004`. Memory map of the boards' system: [programming.md](programming.md) §1.
- `000000`–`000777` (`0000`–`01FF`): trap and interrupt vector area (§6.2); it must be RAM.

---

## 2. Addressing modes

Each operand takes 6 bits: the **mode** (3 high bits) and the **register** (3 low bits). In
octal it reads directly: operand `27` is mode 2 with R7.

### 2.1 The eight modes

| Mode | Syntax | Name | Effective address and effect | Extension |
|---|---|---|---|---|
| 0 | `Rn` | Register | The operand is the register itself (there is no address) | — |
| 1 | `(Rn)` | Register deferred | Rn | — |
| 2 | `(Rn)+` | Autoincrement | Rn; then Rn += 1 (byte) or 2 (word) | — |
| 3 | `@(Rn)+` | Autoincrement deferred | The word at Rn; then Rn += 2 | — |
| 4 | `-(Rn)` | Autodecrement | First Rn −= 1 (byte) or 2 (word); then Rn | — |
| 5 | `@-(Rn)` | Autodecrement deferred | First Rn −= 2; then the word at Rn | — |
| 6 | `X(Rn)` | Index | Rn + X | X |
| 7 | `@X(Rn)` | Index deferred | The word at Rn + X | X |

- **Byte increment:** in byte instructions, modes 2 and 4 change Rn by 1, except with **SP and
  PC, which always change by 2** (the stack and the code stay aligned). Modes 3 and 5 always
  change by 2: what is in memory is an address.
- **Extension words:** modes 6 and 7 (and the PC forms in §2.2) read a word from the code,
  right after the opcode. If both operands have an extension, the source's comes first. An
  instruction takes 1 to 3 words.
- The assembler accepts `@(Rn)` as `@0(Rn)` (mode 7 with X = 0).

### 2.2 PC modes

With R7, modes 2, 3, 6 and 7 give the usual forms for constants and variables. They follow
the same rule as §2.1, because the PC already points to the next word:

| Code | Syntax | Name | Operand | Extension |
|---|---|---|---|---|
| `27` | `#n` | Immediate | The extension word is the operand | n |
| `37` | `@#a` | Absolute | The word at address a | a |
| `67` | `a` | Relative | The word at a, with a = PC + X | X = a − (address of the extension + 2) |
| `77` | `@a` | Relative deferred | The word whose address is at a | X, as in `67` |

- Relative mode produces code that works at any address (position independent); `@#a`
  always goes to the same address. I/O registers use `@#`: `tstb @#177564`.
- `#n` in a byte instruction also takes a whole word (the PC advances by 2); the low byte is
  used.
- `-(PC)` (`47`) and `@-(PC)` (`57`) are **reserved modes**: trap to `010 (08)` before doing
  anything (§8).
- `PC` in mode 0 (`MOV PC,R0`) reads the address of the next word the processor was going to
  read from the code.

### 2.3 Evaluation order

- The source is evaluated completely (with its autoincrement or autodecrement) before the
  destination.
- In `OPR R,(R)+` and `OPR R,-(R)` the source is the **initial** value of R, as on the
  PDP-11/34/40/45/70: `MOV R0,(R0)+` stores in memory the R0 from before the increment.
- Read-modify-write instructions (`ADD`, `INC`, `BIC`…) compute the destination address once
  and write the result to it.

---

## 3. Double-operand instructions

Format `BOSSDD`: bit 15 = B (byte), bits 14–12 = code, `SS` source, `DD` destination.

| Code | Syntax | Operation | N | Z | V | C |
|---|---|---|---|---|---|---|
| `01SSDD` | `MOV src,dst` | dst ← src | * | * | 0 | – |
| `11SSDD` | `MOVB src,dst` | dst ← src (byte) | * | * | 0 | – |
| `02SSDD` | `CMP src,dst` | src − dst; flags only | * | * | * | * |
| `12SSDD` | `CMPB src,dst` | same, byte | * | * | * | * |
| `03SSDD` | `BIT src,dst` | src AND dst; flags only | * | * | 0 | – |
| `13SSDD` | `BITB src,dst` | same, byte | * | * | 0 | – |
| `04SSDD` | `BIC src,dst` | dst ← dst AND NOT src (clears bits) | * | * | 0 | – |
| `14SSDD` | `BICB src,dst` | same, byte | * | * | 0 | – |
| `05SSDD` | `BIS src,dst` | dst ← dst OR src (sets bits) | * | * | 0 | – |
| `15SSDD` | `BISB src,dst` | same, byte | * | * | 0 | – |
| `06SSDD` | `ADD src,dst` | dst ← dst + src | * | * | * | * |
| `16SSDD` | `SUB src,dst` | dst ← dst − src | * | * | * | * |

`ADD` and `SUB` exist only as word instructions (`16` is `SUB`, not an "ADDB"). `XOR` (§7.3)
has two operands but its source is a register.

Arithmetic flags:

| Instruction | V = 1 if… | C = 1 if… |
|---|---|---|
| `ADD` | both operands have the same sign and the result the opposite one | there is a carry out of bit 15 (unsigned sum ≥ 2¹⁶) |
| `SUB` (dst − src) | the operands have different signs and the result has the sign of src | there is a borrow: dst < src unsigned |
| `CMP` (src − dst) | the operands have different signs and the result has the sign of dst | there is a borrow: src < dst unsigned |

Mind the order: `SUB` subtracts the source from the destination; `CMP` subtracts the
destination from the source. So `CMP A,B` followed by `BGT` branches if A > B (§5).

**Byte:** byte instructions operate on the low byte of a register or on the addressed memory
byte; N is bit 7 of the result and C/V are computed on 8 bits. In a register, the high byte
does not change, **except with `MOVB` to a register, which sign-extends**: `MOVB #200,R0`
leaves `177600 (FF80)` in R0.

---

## 4. Single-operand instructions

Format `BOOODD`: bit 15 = B (byte), `DD` the operand. The byte ones (`…B`) are the same with
`10` in front: `CLR` = `0050DD`, `CLRB` = `1050DD`.

| Code | Syntax | Operation | N | Z | V | C |
|---|---|---|---|---|---|---|
| `0050DD` | `CLR(B) dst` | dst ← 0 | 0 | 1 | 0 | 0 |
| `0051DD` | `COM(B) dst` | dst ← NOT dst | * | * | 0 | 1 |
| `0052DD` | `INC(B) dst` | dst ← dst + 1 | * | * | (a) | – |
| `0053DD` | `DEC(B) dst` | dst ← dst − 1 | * | * | (b) | – |
| `0054DD` | `NEG(B) dst` | dst ← −dst (two's complement) | * | * | (a) | (c) |
| `0055DD` | `ADC(B) dst` | dst ← dst + C | * | * | (d) | (e) |
| `0056DD` | `SBC(B) dst` | dst ← dst − C | * | * | (f) | (g) |
| `0057DD` | `TST(B) dst` | flags of the operand only | * | * | 0 | 0 |
| `0060DD` | `ROR(B) dst` | rotate right through C | * | * | N⊕C | bit 0 shifted out |
| `0061DD` | `ROL(B) dst` | rotate left through C | * | * | N⊕C | bit 15 (7) shifted out |
| `0062DD` | `ASR(B) dst` | shift right; the sign bit is kept | * | * | N⊕C | bit 0 shifted out |
| `0063DD` | `ASL(B) dst` | shift left; a 0 comes in | * | * | N⊕C | bit 15 (7) shifted out |
| `0003DD` | `SWAB dst` | swap the two bytes of the word | (h) | (h) | 0 | 0 |
| `0067DD` | `SXT dst` | dst ← 177777 (FFFF) if N = 1; 0 if N = 0 | – | ¬N | 0 | – |

The letters refer to these notes. For bytes the sign bit is bit 7 and the limit values are
the byte ones (in parentheses):

- (a) V = 1 if the result is `100000 (8000)` (byte: `200 (80)`): INC of 077777 or NEG of 100000.
- (b) V = 1 if the result is `077777 (7FFF)` (byte: `177 (7F)`): DEC of 100000.
- (c) C = 1 if the result is not 0.
- (d) V = 1 if C was 1 and the result is `100000 (8000)` (byte `200`).
- (e) C = 1 if C was 1 and the result is 0 (the sum overflowed).
- (f) V = 1 if C was 1 and the result is `077777 (7FFF)` (byte `177`).
- (g) C = 1 if C was 1 and the result is `177777 (FFFF)` (byte `377`): the operand was 0.
- (h) N and Z of the **low byte** of the result (the one that was the high byte).
- In `ROR`, `ROL`, `ASR` and `ASL`, V = N ⊕ C with the values already computed.
- `SWAB` and `SXT` exist only as word instructions. `SXT` is used after a signed operation to
  extend N to a whole word (e.g. the high part of a dividend).
- `ADC` and `SBC` chain the carry in multi-word arithmetic:
  `ADD A0,B0 / ADC B1 / ADD A1,B1` adds two 32-bit numbers.

---

## 5. Conditional branches and SOB

The code in the table carries the offset `XXX` in its low 8 bits, signed and in words. The
target is `PC + 2 × XXX`, with the PC already pointing to the next instruction: from −128 to
+127 words from it. The assembler computes the offset and reports an error if it does not
reach. No branch changes the flags.

| Code | Syntax | Branches if | After `CMP A,B`, branches if |
|---|---|---|---|
| `000400` | `BR addr` | always | — |
| `001000` | `BNE addr` | Z = 0 | A ≠ B |
| `001400` | `BEQ addr` | Z = 1 | A = B |
| `002000` | `BGE addr` | N ⊕ V = 0 | A ≥ B (signed) |
| `002400` | `BLT addr` | N ⊕ V = 1 | A < B (signed) |
| `003000` | `BGT addr` | Z ∨ (N ⊕ V) = 0 | A > B (signed) |
| `003400` | `BLE addr` | Z ∨ (N ⊕ V) = 1 | A ≤ B (signed) |
| `100000` | `BPL addr` | N = 0 | — |
| `100400` | `BMI addr` | N = 1 | — |
| `101000` | `BHI addr` | C ∨ Z = 0 | A > B (unsigned) |
| `101400` | `BLOS addr` | C ∨ Z = 1 | A ≤ B (unsigned) |
| `102000` | `BVC addr` | V = 0 | — |
| `102400` | `BVS addr` | V = 1 | — |
| `103000` | `BCC addr` = `BHIS addr` | C = 0 | A ≥ B (unsigned) |
| `103400` | `BCS addr` = `BLO addr` | C = 1 | A < B (unsigned) |

The code is the one in the table plus the offset: `BR .` (branch to itself) is `000777 (01FF)`.

**SOB** (`077RNN`, `SOB R,addr`): R ← R − 1; if R ≠ 0, PC ← PC − 2 × NN. It only branches
backwards, up to 63 words from the next instruction. It does not change the flags. `SOB PC,…`
is reserved (trap to `010`).

```
        mov #10., r1
loop:   ...                     ; repeated 10 times
        sob r1, loop
```

---

## 6. Subroutines, traps and interrupts

### 6.1 JMP, JSR, RTS, MARK

| Code | Syntax | Operation | Flags |
|---|---|---|---|
| `0001DD` | `JMP dst` | PC ← address of dst | – |
| `004RDD` | `JSR R,dst` | push R; R ← PC; PC ← address of dst | – |
| `00020R` | `RTS R` | PC ← R; R ← pop | – |
| `0064NN` | `MARK NN` | SP ← PC + 2 × NN; PC ← R5; R5 ← pop | – |

- `JMP` and `JSR` jump to the **address** of the operand: `JMP (R1)` jumps to R1, `JMP @#1000`
  to 001000, `JMP 1000` (relative) also to 001000, `JMP @(SP)+` to the address at the top of
  the stack. With mode 0 (`JMP R1`) there is no address: trap to `004 (04)`.
- With `R = PC` it is the normal call: `JSR PC,sub` pushes the return address and `RTS PC`
  returns.
- With another register (`JSR R5,sub`), R5 points to what follows the call: the subroutine
  can read in-line arguments with `(R5)+` and returns with `RTS R5`.
- `MARK NN` is for DEC's calling convention with arguments on the stack: the caller pushes
  R5, the NN arguments and the `MARK NN` instruction itself, does `MOV SP,R5` and
  `JSR PC,sub`. The subroutine returns with `RTS R5`, which jumps to the `MARK` on the stack;
  it removes the arguments, returns to the caller and restores R5.
- `RTS SP` leaves in SP the value popped from the stack, without adding 2 (as SIMH does).

### 6.2 Traps: sequence and vectors

A **vector** is two words in low memory: the address of the handler and the PSW it runs with.
A trap or an interrupt does, in this order:

1. Reads the new PC from `vector` and the new PSW from `vector + 2`.
2. Pushes the old PSW (at SP − 2) and then the return PC (at SP − 4); SP ← SP − 4.
3. Loads the new PC and the new PSW (the whole PSW: priority and flags come from the vector).

On entry to the handler the stack looks like this:

| Address | Contents |
|---|---|
| `0(SP)` | Return PC |
| `2(SP)` | Old PSW |

`RTI` undoes steps 2 and 3. The stack limit is not checked.

| Vector | Cause | Stacked PC |
|---|---|---|
| `004 (04)` | Word data at an odd address, or access to an address with no memory or peripheral (bus error) | That of the next instruction (effects already done remain; §8) |
| `004 (04)` | Instruction or extension word at an odd address or with no memory | The address of the instruction itself |
| `004 (04)` | `JMP` or `JSR` with mode 0 | Address following the opcode |
| `010 (08)` | Reserved instruction or reserved mode (§8) | Address following the opcode |
| `014 (0C)` | `BPT` | Address following the opcode |
| `020 (10)` | `IOT` | Address following the opcode |
| `030 (18)` | `EMT` | Address following the opcode |
| `034 (1C)` | `TRAP` | Address following the opcode |

Instruction traps (`004` for mode 0, `010` to `034`) happen **before any side effect**: no
autoincrements are applied and nothing is written. The interrupt vectors are set by the SoC
([programming.md](programming.md) §2.3).

### 6.3 Interrupts

- A peripheral requests an interrupt with a **priority** (BR4–BR7 at DEC; here 1–7) and a
  **vector**. The SoC picks the highest-priority request and presents it to the CPU.
- The CPU accepts it **between instructions**, never in the middle of one, if its priority is
  **higher** than that of the PSW (bits 7–5). With priority 7 in the PSW none gets in; with 0,
  all of them. A request with the same priority as the PSW waits.
- Once the request is acceptable it is taken at most 5 instructions later.
- On accepting it the CPU runs the sequence of §6.2 with the peripheral's vector, pushing the
  address of the next instruction. The vector's PSW usually has priority 7 (`340`) so that
  the handler is not interrupted, or the device's own priority to let higher-priority ones
  in.
- An instruction that reads, modifies and writes memory (`INC @#count`, `SUB #50.,@#ticks`)
  cannot be split by an interrupt.
- To raise or lower the priority: `SPL n`, `MTPS #n` or a write to the mapped PSW.

### 6.4 PSW mapped at 177776

The PSW is read and written as a memory word at `177776 (FFFE)` (and as bytes at `177776` and
`177777`):

- A read returns the current PSW. `MOV @#177776,R0` saves the state; `BIC #340,@#177776`
  lowers the priority to 0.
- A write changes the PSW **except the T bit**.
- If the instruction doing the write sets flags (`MOV`), the flags are applied first and then
  the data on top: `MOV #340,@#177776` leaves exactly `000340` in the low byte. Writing only
  the high byte (`MOVB R0,@#177777`) leaves the `MOVB` flags in the low byte.
- Instruction fetch does not see the PSW: code cannot be executed at `177776`.
- In the core it is a parameter (`HAS_PSW_MMIO`, `PSW_ADDR`); in the boards' SoCs it is enabled.

---

## 7. Other instructions

### 7.1 Condition codes

`00024M` clears and `00026M` sets the flags in mask M (1 = C, 2 = V, 4 = Z, 10 = N). They can
be combined; the assembler knows these names (other combinations, with `.word`):

| Code | Name | Effect | | Code | Name | Effect |
|---|---|---|---|---|---|---|
| `000240` | `NOP` | nothing | | `000260` | — | nothing |
| `000241` | `CLC` | C ← 0 | | `000261` | `SEC` | C ← 1 |
| `000242` | `CLV` | V ← 0 | | `000262` | `SEV` | V ← 1 |
| `000244` | `CLZ` | Z ← 0 | | `000264` | `SEZ` | Z ← 1 |
| `000250` | `CLN` | N ← 0 | | `000270` | `SEN` | N ← 1 |
| `000257` | `CCC` | NZVC ← 0 | | `000277` | `SCC` | NZVC ← 1 |

### 7.2 PSW: SPL, MTPS, MFPS

| Code | Syntax | Operation | N | Z | V | C |
|---|---|---|---|---|---|---|
| `00023N` | `SPL N` | priority (PSW 7–5) ← N | – | – | – | – |
| `1064SS` | `MTPS src` | PSW 7–5 and NZVC ← byte src (bits 7–5 and 3–0) | (src) | (src) | (src) | (src) |
| `1067DD` | `MFPS dst` | dst ← low byte of the PSW | * | * | 0 | – |

- `MTPS` reads a **byte**: `MTPS #0` lowers the priority to 0 and clears the flags; `MTPS #340`
  raises it to 7. It does not change the T bit or the high byte of the PSW.
- `MFPS` to a register sign-extends, like `MOVB`; to memory it writes a byte.

### 7.3 XOR

| Code | Syntax | Operation | N | Z | V | C |
|---|---|---|---|---|---|---|
| `074RDD` | `XOR R,dst` | dst ← dst XOR R (word) | * | * | 0 | – |

The source is always a register, with its value from before the destination is evaluated.

### 7.4 EIS: MUL, DIV, ASH, ASHC

Format `07xRSS`: R is the register (or the first of the pair R, R\|1, where R\|1 is R with bit
0 set: R0/R1, R2/R3, R4/R5) and `SS` the source operand, which is always read as a word.
Assembler syntax: **the source first**, `MUL src,R`. In the pair, R holds the high part and
R\|1 the low part. If R is odd, R\|1 is the same register: the high part is written first and
then the low part, and **the low part remains**.

| Code | Syntax | Operation |
|---|---|---|
| `070RSS` | `MUL src,R` | R:R\|1 ← R × src (signed, 32-bit product) |
| `071RSS` | `DIV src,R` | R ← quotient, R\|1 ← remainder of R:R\|1 ÷ src (signed) |
| `072RSS` | `ASH src,R` | R ← R shifted by src (bits 5–0) positions |
| `073RSS` | `ASHC src,R` | R:R\|1 ← R:R\|1 shifted by src (bits 5–0) positions |

**MUL**: N = 1 if the product is negative, Z = 1 if it is 0, V = 0, C = 1 if the product does
not fit in 16 signed bits (outside −32768…32767). With an even R you get all 32 bits; with an
odd R, only the low 16 (`MUL R4,R1`: R1 ← R1 × R4).

**DIV**: divides the 32-bit number R:R\|1 by src. The quotient is truncated towards zero and
the remainder has the sign of the dividend (−7 ÷ 2 = −3, remainder −1). R must be even for
normal use.

| Case | R, R\|1 | N | Z | V | C |
|---|---|---|---|---|---|
| Normal | quotient, remainder | quotient < 0 | quotient = 0 | 0 | 0 |
| Divisor 0 | **unchanged** | 0 | 1 | 1 | 1 |
| Dividend `100000 000000` (−2³¹) and divisor −1 | unchanged | 0 | 0 | 1 | 0 |
| The quotient does not fit in 16 signed bits | unchanged | sign of the quotient | 0 | 1 | 0 |

**ASH and ASHC**: the count is bits 5–0 of src, a signed number from −32 to +31; the rest of
src is ignored. Positive: shift left (zeros come in). Negative: shift right, arithmetic (the
sign is replicated). In octal, count `77` is −1 and `40` is −32. `ASH` works on R (16 bits,
it does not touch R\|1); `ASHC` on R:R\|1 (32 bits). N is the sign bit of the result (bit 15
of R) and Z = 1 if the result (16 or 32 bits) is 0.

| Count (bits 5–0) | Result | V | C |
|---|---|---|---|
| 0 | unchanged | 0 | 0 |
| 1…15 (`ASH`), 1…31 (`ASHC`) | left | 1 if the sign changed at any step (result ≠ value × 2ⁿ) | last bit shifted out |
| 16 (`ASH`) | 0 | 1 if R ≠ 0 | bit 0 of R |
| 17…31 (`ASH`) | 0 | 1 if R ≠ 0 | 0 |
| 32 (−32) | all sign: `177777` or 0 | 0 | sign bit |
| 33…63 (−31…−1) | right, 64 − count positions | 0 | last bit shifted out |

With R6 or R7 as R, R\|1 is the PC: it is read and written (it jumps), as in SIMH.

### 7.5 Program traps: EMT, TRAP, BPT, IOT

| Code | Syntax | Vector | Flags |
|---|---|---|---|
| `104000`–`104377` | `EMT n` | `030 (18)` | from the vector's PSW |
| `104400`–`104777` | `TRAP n` | `034 (1C)` | from the vector's PSW |
| `000003` | `BPT` | `014 (0C)` | from the vector's PSW |
| `000004` | `IOT` | `020 (10)` | from the vector's PSW |

The low byte of `EMT` and `TRAP` (n, from 0 to 377) is not used by the CPU; the handler reads
it from the opcode, which is right before the stacked PC:

```
emtvec: mov r0, -(sp)
        mov 2(sp), r0           ; stacked PC (the stack has R0 on top)
        mov -2(r0), r0          ; the EMT n opcode
        bic #177400, r0         ; r0 = n
        ...
```

### 7.6 Control: HALT, WAIT, RESET, RTI, RTT

| Code | Syntax | Operation |
|---|---|---|
| `000000` | `HALT` | Stops the CPU until the next reset. An interrupt does not wake it up |
| `000001` | `WAIT` | Waits until an interrupt is accepted (priority higher than the PSW's); the stacked PC is that of the next instruction |
| `000005` | `RESET` | Resets the peripherals (the Unibus INIT signal); the CPU keeps its registers and its PSW |
| `000002` | `RTI` | PC ← pop; PSW ← pop (the whole PSW) |
| `000006` | `RTT` | Same as `RTI` (there is no trace trap to avoid) |

- A `WAIT` with the PSW priority equal to or higher than that of every source that can
  request never ends.
- `RTI` can lower the priority and let a pending interrupt in right afterwards.
- What `RESET` resets in the boards' SoCs: [programming.md](programming.md) §2.4.

---

## 8. Not implemented and deviations

Everything reserved causes a trap to `010 (08)` before any side effect.

| Case | Behaviour here |
|---|---|
| FIS (`075xxx`), `076xxx`, FPU (`170000`–`177777`) | Reserved |
| `MFPI`, `MTPI` (`0065SS`, `0066DD`), `MFPD`, `MTPD` (`1065SS`, `1066DD`) | Reserved (there is no MMU) |
| `MFPT` (`000007`) | Reserved |
| Other free codes: `000010`–`000077`, `000210`–`000227`, `007000`–`007777`, `107000`–`107777` | Reserved |
| `MUL`, `DIV`, `ASH`, `ASHC` with the core without EIS (`HAS_EIS = 0`) | Reserved. In the boards' SoCs EIS is enabled |
| `-(PC)`, `@-(PC)` | Reserved mode |
| `SOB PC,…` | Reserved |
| `JMP` / `JSR` with mode 0 | Trap to `004` |
| Instruction trap (EMT, TRAP, BPT, IOT, reserved, JMP/JSR mode 0) | No side effects; pushes the address following the opcode |
| Instruction at an odd address or bus error on fetch | Trap to `004` pushing the address of the instruction |
| Data at an odd address or with no memory | Trap to `004` pushing the address following the complete instruction; autoincrements already done are **not** undone |
| `MOV` to memory whose store fails (odd or bus error) | In the core the flags do not change; the model, like SIMH, leaves those of the `MOV`. The other instructions have already set them before the store |
| `OPR R,(R)+`, `OPR R,-(R)` | The source is the initial value of R (11/34/40/45/70) |
| `RTS SP` | SP is left with the value popped from the stack, without `+2` (as SIMH does) |
| T bit | Stored, but there is no trace trap; `MTPS` and writes to the mapped PSW do not change it; `RTI`, `RTT` and the vectors do load it. `RTT` = `RTI` |
| `MTPS` | Changes PSW 7–5 and NZVC; does not touch the T bit or the high byte (there are no modes: always kernel) |
| EIS with R6 or R7 | R\|1 is the PC: it is read and written (it jumps), as in SIMH |
| Fault inside a trap sequence (odd stack or no memory) | Pending: today it repeats the trap; real hardware halts |
| `HALT` | Stops until reset; there is no panel console to continue (planned) |
| MMU, kernel/user modes, second register set, stack limit | Do not exist |

Sources: [core.md](core.md) §4.8 and the header of `model/pdp11_isa.py`.

---

## 9. Opcode summary table

Sorted by code. The ranges include all combinations of operands and offsets; "—" = reserved
(trap to `010`).

| Octal | Hex | Instruction | Group |
|---|---|---|---|
| `000000` | `0000` | HALT | Control |
| `000001` | `0001` | WAIT | Control |
| `000002` | `0002` | RTI | Control |
| `000003` | `0003` | BPT | Trap to 014 |
| `000004` | `0004` | IOT | Trap to 020 |
| `000005` | `0005` | RESET | Control |
| `000006` | `0006` | RTT | Control |
| `000007`–`000077` | `0007`–`003F` | — | Reserved (000007 = MFPT) |
| `000100`–`000177` | `0040`–`007F` | JMP dst | Jump |
| `000200`–`000207` | `0080`–`0087` | RTS R | Subroutine |
| `000210`–`000227` | `0088`–`0097` | — | Reserved |
| `000230`–`000237` | `0098`–`009F` | SPL n | PSW |
| `000240`–`000277` | `00A0`–`00BF` | NOP, CLC… SCC | Condition codes |
| `000300`–`000377` | `00C0`–`00FF` | SWAB dst | Single operand |
| `000400`–`000777` | `0100`–`01FF` | BR | Branch |
| `001000`–`001377` | `0200`–`02FF` | BNE | Branch |
| `001400`–`001777` | `0300`–`03FF` | BEQ | Branch |
| `002000`–`002377` | `0400`–`04FF` | BGE | Branch |
| `002400`–`002777` | `0500`–`05FF` | BLT | Branch |
| `003000`–`003377` | `0600`–`06FF` | BGT | Branch |
| `003400`–`003777` | `0700`–`07FF` | BLE | Branch |
| `004000`–`004777` | `0800`–`09FF` | JSR R,dst | Subroutine |
| `005000`–`005077` | `0A00`–`0A3F` | CLR dst | Single operand |
| `005100`–`005177` | `0A40`–`0A7F` | COM dst | Single operand |
| `005200`–`005277` | `0A80`–`0ABF` | INC dst | Single operand |
| `005300`–`005377` | `0AC0`–`0AFF` | DEC dst | Single operand |
| `005400`–`005477` | `0B00`–`0B3F` | NEG dst | Single operand |
| `005500`–`005577` | `0B40`–`0B7F` | ADC dst | Single operand |
| `005600`–`005677` | `0B80`–`0BBF` | SBC dst | Single operand |
| `005700`–`005777` | `0BC0`–`0BFF` | TST dst | Single operand |
| `006000`–`006077` | `0C00`–`0C3F` | ROR dst | Single operand |
| `006100`–`006177` | `0C40`–`0C7F` | ROL dst | Single operand |
| `006200`–`006277` | `0C80`–`0CBF` | ASR dst | Single operand |
| `006300`–`006377` | `0CC0`–`0CFF` | ASL dst | Single operand |
| `006400`–`006477` | `0D00`–`0D3F` | MARK n | Subroutine |
| `006500`–`006677` | `0D40`–`0DBF` | — | Reserved (MFPI, MTPI) |
| `006700`–`006777` | `0DC0`–`0DFF` | SXT dst | Single operand |
| `007000`–`007777` | `0E00`–`0FFF` | — | Reserved |
| `010000`–`017777` | `1000`–`1FFF` | MOV src,dst | Double operand |
| `020000`–`027777` | `2000`–`2FFF` | CMP src,dst | Double operand |
| `030000`–`037777` | `3000`–`3FFF` | BIT src,dst | Double operand |
| `040000`–`047777` | `4000`–`4FFF` | BIC src,dst | Double operand |
| `050000`–`057777` | `5000`–`5FFF` | BIS src,dst | Double operand |
| `060000`–`067777` | `6000`–`6FFF` | ADD src,dst | Double operand |
| `070000`–`070777` | `7000`–`71FF` | MUL src,R | EIS |
| `071000`–`071777` | `7200`–`73FF` | DIV src,R | EIS |
| `072000`–`072777` | `7400`–`75FF` | ASH src,R | EIS |
| `073000`–`073777` | `7600`–`77FF` | ASHC src,R | EIS |
| `074000`–`074777` | `7800`–`79FF` | XOR R,dst | Double operand (source in a register) |
| `075000`–`076777` | `7A00`–`7DFF` | — | Reserved (FIS, 076) |
| `077000`–`077777` | `7E00`–`7FFF` | SOB R,addr | Branch |
| `100000`–`100377` | `8000`–`80FF` | BPL | Branch |
| `100400`–`100777` | `8100`–`81FF` | BMI | Branch |
| `101000`–`101377` | `8200`–`82FF` | BHI | Branch |
| `101400`–`101777` | `8300`–`83FF` | BLOS | Branch |
| `102000`–`102377` | `8400`–`84FF` | BVC | Branch |
| `102400`–`102777` | `8500`–`85FF` | BVS | Branch |
| `103000`–`103377` | `8600`–`86FF` | BCC = BHIS | Branch |
| `103400`–`103777` | `8700`–`87FF` | BCS = BLO | Branch |
| `104000`–`104377` | `8800`–`88FF` | EMT n | Trap to 030 |
| `104400`–`104777` | `8900`–`89FF` | TRAP n | Trap to 034 |
| `105000`–`105077` | `8A00`–`8A3F` | CLRB dst | Single operand (byte) |
| `105100`–`105177` | `8A40`–`8A7F` | COMB dst | Single operand (byte) |
| `105200`–`105277` | `8A80`–`8ABF` | INCB dst | Single operand (byte) |
| `105300`–`105377` | `8AC0`–`8AFF` | DECB dst | Single operand (byte) |
| `105400`–`105477` | `8B00`–`8B3F` | NEGB dst | Single operand (byte) |
| `105500`–`105577` | `8B40`–`8B7F` | ADCB dst | Single operand (byte) |
| `105600`–`105677` | `8B80`–`8BBF` | SBCB dst | Single operand (byte) |
| `105700`–`105777` | `8BC0`–`8BFF` | TSTB dst | Single operand (byte) |
| `106000`–`106077` | `8C00`–`8C3F` | RORB dst | Single operand (byte) |
| `106100`–`106177` | `8C40`–`8C7F` | ROLB dst | Single operand (byte) |
| `106200`–`106277` | `8C80`–`8CBF` | ASRB dst | Single operand (byte) |
| `106300`–`106377` | `8CC0`–`8CFF` | ASLB dst | Single operand (byte) |
| `106400`–`106477` | `8D00`–`8D3F` | MTPS src | PSW |
| `106500`–`106677` | `8D40`–`8DBF` | — | Reserved (MFPD, MTPD) |
| `106700`–`106777` | `8DC0`–`8DFF` | MFPS dst | PSW |
| `107000`–`107777` | `8E00`–`8FFF` | — | Reserved |
| `110000`–`117777` | `9000`–`9FFF` | MOVB src,dst | Double operand (byte) |
| `120000`–`127777` | `A000`–`AFFF` | CMPB src,dst | Double operand (byte) |
| `130000`–`137777` | `B000`–`BFFF` | BITB src,dst | Double operand (byte) |
| `140000`–`147777` | `C000`–`CFFF` | BICB src,dst | Double operand (byte) |
| `150000`–`157777` | `D000`–`DFFF` | BISB src,dst | Double operand (byte) |
| `160000`–`167777` | `E000`–`EFFF` | SUB src,dst | Double operand |
| `170000`–`177777` | `F000`–`FFFF` | — | Reserved (FPU) |
