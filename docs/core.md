# updp11 — The core

*[Español](es/core.md)*

Living document of the **core**: the PDP-11 compatible CPU and nothing else. Everything around
the core (memories, interconnect, memory map, peripherals) is in [soc.md](soc.md).

Language: **Verilog-2005** (synthesizable with Gowin and, before, with Efinity; simulatable with
Icarus and Verilator).

**Notation:** the PDP-11's own numbers are given in octal, as in DEC's documentation,
with the hexadecimal in parentheses: `177776 (FFFE)`. Opcodes are given in octal because their
mode and register fields are octal digits.

---

## 1. Scope

**The core implements the PDP-11 architecture:** registers R0–R7, PSW, instruction set,
addressing modes, traps and vectored interrupts and, if enabled, the memory-mapped
PSW.

**The core knows nothing about the system:** it does not know the memory map, which
peripherals exist, or whether the instruction and data memories are the same. The only
addresses it handles are the ones the architecture itself imposes:

- the trap and interrupt vectors (`000`–`776`, `00`–`1FE`);
- the address of the mapped PSW, which is a parameter and can be disabled.

The same core serves for a "classic PDP-11" SoC or for a home microcomputer (as on the
Tang boards).

---

## 2. Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `RESET_PC` | `000000 (0000)` | PC after reset (set by the SoC) |
| `RESET_PSW` | `000340 (00E0)` | PSW after reset (priority 7) |
| `HAS_PSW_MMIO` | 1 | The PSW answers data accesses at `PSW_ADDR` |
| `PSW_ADDR` | `177776 (FFFE)` | Address of the mapped PSW |
| `HAS_EIS` | 1 | MUL, DIV, ASH, ASHC (otherwise they are reserved: trap to `010`) |
| `EIS_MUL_HW` | 1 | MUL with an FPGA multiplier (1) or iterative, 1 bit/cycle (0) |
| `EIS_DIV_BITS` | 1 | DIV: quotient bits per cycle (1 or 2) |
| `EIS_SHIFT_BARREL` | 0 | ASH/ASHC in one cycle (1) or 1 bit/cycle (0) |

Planned, not yet implemented: `RESET_FROM_VECTOR` / `RESET_VECTOR` (start with the PC and PSW
read from vector `024 (14)`, like the LSI-11), `HAS_MMU` and an address width `AW` larger than
16 bits (KT11, 18/22 bits, separate I/D).

---

## 3. Interfaces

Signals synchronous to `clk`; synchronous reset `rst`, active high.

### 3.1 Buses: two Wishbone B4 *pipelined* masters (Harvard)

The core has **two independent master ports**: `ibus` for instruction fetches
and `dbus` for data. Optionally they are merged into one with the core's arbiter
(§3.2). Which memories the ports go to is decided by the SoC (see [soc.md](soc.md) §3).

| Signal | Dir. | `ibus` | `dbus` | Description |
|---|---|---|---|---|
| `x_cyc_o` | core→ | yes | yes | Bus cycle active (high while there are pending requests or responses) |
| `x_stb_o` | core→ | yes | yes | Valid request |
| `x_we_o` | core→ | — | yes | 1 = write |
| `x_adr_o[15:1]` | core→ | yes | yes | Word address (byte address without bit 0) |
| `x_sel_o[1:0]` | core→ | — (`11`) | yes | Byte enables: `01` even byte, `10` odd byte, `11` word |
| `x_dat_o[15:0]` | core→ | — | yes | Data to write (a byte is replicated in both halves) |
| `x_dat_i[15:0]` | →core | yes | yes | Data read, valid with `ack` |
| `x_ack_i` | →core | yes | yes | End of a transaction |
| `x_err_i` | →core | yes | yes | End with error (non-existent address, timeout) → trap to `004 (04)` |
| `x_stall_i` | →core | yes | yes | The slave does not accept the request this cycle |

Rules (Wishbone B4, *pipelined* mode):

1. A request is accepted on the edge where `cyc && stb && !stall`.
2. While `stall=1`, the core keeps `stb` and the request signals stable.
3. Each accepted request ends with exactly one `ack` or one `err`, in order of acceptance.
4. Transactions in flight: `ibus` up to 2, `dbus` 1. Both give 1 access per cycle with block
   RAM (`dbus` issues the next request in the same cycle in which the previous response
   arrives).
5. When the fetch is redirected, the core **does not abort** the cycle: the pending responses
   are marked as dead and discarded. That way it works with any slave, even one that does not
   implement abort through `cyc` properly.

### 3.2 Optional unified bus: the `updp11_wb_arb2` arbiter

The core includes, as an **option**, a 2-master to 1-slave Wishbone B4 pipelined arbiter
([rtl/core/updp11_wb_arb2.v](../rtl/core/updp11_wb_arb2.v)). It merges `dbus` and `ibus` into a
single master port, with the same signals as `dbus`. Without the option, the core comes out as
Harvard with the two ports.

- Fixed priority `m0 > m1` (in the core: `dbus > ibus`, because a wait on data stalls the
  whole pipeline while the prefetch queue absorbs those of the fetch).
- Arbitration **per transaction**, not per bus cycle: fetch and data are interleaved without
  one blocking the other for a whole `cyc`.
- While the slave asserts `stall`, the selection stays locked: the slave sees the request
  stable even if the higher-priority master arrives.
- Up to `MAX_OUT` transactions in flight; a FIFO of identifiers routes each `ack`/`err`
  to its master. With `MAX_OUT ≥ 2` and block RAM, 1 access per cycle.
- If a master drops `cyc` (abort), its pending responses are discarded and never reach it,
  even if it raises `cyc` again. Towards the slave the cycle is held until what is pending
  drains. If it had a request stalled by `stall`, it is withdrawn.
- It is a generic block: the SoC reuses it (chained) to add more masters.
- With zero-wait memory, sharing the bus costs little: in the directed tests, between 4 %
  and 8 % more cycles than Harvard.

**How it is chosen:** by instantiating one module or the other.

| Module | Bus ports | Contents |
|---|---|---|
| `updp11_core` | `ibus_*` + `dbus_*` (Harvard) | The CPU |
| `updp11_core_unified` | `bus_*` (one, same signals as `dbus`) | `updp11_core` + `updp11_wb_arb2` (`m0 = dbus`, `m1 = ibus`); extra parameter `MAX_OUT` (transactions in flight on the bus, default 2) |

A wrapper was preferred over a parameter so that each module has only the ports it uses
(no `ibus` ports left dangling in unified mode) and so that the core carries no conditional
logic.

### 3.3 Interrupts

The core does not know which devices exist. It sees **one already arbitrated request**:

| Signal | Dir. | Description |
|---|---|---|
| `irq_req` | →core | There is a pending interrupt |
| `irq_pri[2:0]` | →core | Priority (BR4..BR7 → 4..7; any 1..7 is valid) |
| `irq_vec[8:2]` | →core | Vector (address `000`..`774`, `00`..`1FC`, multiple of 4) |
| `irq_ack` | core→ | Pulse: the core has accepted that interrupt |

It is accepted between instructions, with the pipeline empty, if `irq_pri > PSW[7:5]`. Who
generates the request (an interrupt controller, a single peripheral…) is up to the SoC.

### 3.4 Status

| Signal | Dir. | Description |
|---|---|---|
| `halted` | core→ | HALT was executed and the pipeline is empty |
| `waiting` | core→ | WAIT was executed: the core is waiting for an interrupt |
| `bus_init_o` | core→ | One-cycle pulse when a `RESET` instruction retires (like the Unibus INIT signal) |

### 3.5 Debug port

Generic: the core knows nothing about UARTs or protocols (that belongs to the SoC, see
[soc.md](soc.md) §7). Without a debugger, all inputs at 0 and the core behaves as
before, except that HALT is no longer final if someone asks to continue.

| Signal | Dir. | Meaning |
|---|---|---|
| `dbg_halt_i` | in | Pulse: halt. ID stops starting instructions and the pipeline drains |
| `dbg_run_i` | in | Pulse: continue (also after HALT or a breakpoint) |
| `dbg_step_i` | in | Pulse: execute one instruction (or the entry into an interrupt) and halt |
| `halted` | out | Halted with the pipeline empty: the architectural state is exact |
| `dbg_cause_o[1:0]` | out | Why it halted: 0 debugger, 1 HALT, 2 breakpoint, 3 step |
| `dbg_bp_en_i[1:0]`, `dbg_bp0_i`, `dbg_bp1_i` | in | Two PC breakpoints |
| `dbg_reg_i[3:0]` | in | Register: 0–7 R0–R7 (7 = PC), 8 = PSW |
| `dbg_rdat_o` | out | Its value (valid with `halted`) |
| `dbg_we_i`, `dbg_wdat_i` | in | Write it (only with `halted`); writing the PC redirects the fetch |

- **Halt**: as with HALT, ID stops starting instructions; while halted, no interrupts are
  accepted. The PC is the address of the next instruction (after HALT, the one following
  the HALT, as on a real PDP-11).
- **Breakpoints**: the comparison with the PC is done when the instruction starts, in
  parallel and registered (off the critical path of ID); in the next cycle the instruction
  is cancelled before it issues any micro-op and the fetch returns to its address. When
  continuing from a breakpoint, it does not halt on it again. Like HALT, a breakpoint on a
  speculative path is forgotten if that path is flushed.
- **Step**: lets a single instruction start; if there is a pending interrupt, the step is
  its entry and the CPU halts at the first instruction of the handler.
- **WAIT**: a halt in a WAIT ends it, as CONTINUE does on a real PDP-11: run and step go on
  with the next instruction (or with the PC the debugger wrote), even when no interrupt
  could end it (priority 7).
- Reading registers uses a third read port of the register file; writing uses the WB one,
  free while the CPU is halted.

---

## 4. Microarchitecture: micro-operation pipeline

The PDP-11 is CISC: an instruction can read two operands from memory with indirect and
autoincrement modes, and write the result to memory. A direct pipeline over that is
unmanageable. The modern technique (that of any x86 since the Pentium Pro) is to **split
each instruction into RISC-like micro-ops** (load, store, ALU) and execute them in a
classic pipeline with *forwarding*.

```
 IF        ID            RR             EX                MEM          WB
 fetch --> decode    --> register   --> ALU / AGU /    --> request --> response,
 + prefetch + split      read           branches / flags    on dbus     registers and PSW
 queue     into uops                    mapped PSW
   |                                                        |             |
  ibus                                                     dbus ---------+
```

| Stage | Module | Function |
|---|---|---|
| **IF** | `updp11_fetch` | Requests words on `ibus` in sequence (up to 2 in flight); 4-word prefetch queue. ID sees the first 3 at once and retires 0 to 3 per cycle. Each word enters with the length of the instruction that would start at it (`updp11_ilen.vh`), which ID receives registered. It receives redirections from ID (branches with a known or predicted target) and from EX (mispredictions, writes to the PC). Each request in flight carries a "live" bit that the redirection clears. |
| **ID** | `updp11_decode`, `updp11_ea` | Two substages. **PD** (predecode) analyzes the complete instruction at the head of the queue (opcode and extensions), retires it and stores in registers its class, its phases and its precomputed constants. **SQ** (sequencer) issues from those registers **1 micro-op per cycle**; the first one comes out the cycle after the start, and PD starts the next instruction in the same cycle in which SQ issues the last micro-op of the previous one. It resolves the PC modes (`#n`, `@#a`, `X(PC)`) by turning them into immediates: **micro-ops never read R7**. It injects the trap/interrupt sequences. Its output register is the RR stage. |
| **RR** | `updp11_core` | Reads the register file (2 ports) and the PSW, with forwarding of the value that WB writes in that same cycle; leaves the immediates in the operand registers and decides where EX will take each operand from (§4.4). |
| **EX** | `updp11_core`, `updp11_alu` | ALU (result and NZVC); its own adder for the LD/ST addresses; branch conditions, writes to R7 → redirection, mapped PSW (§4.5), odd address (trap to `004`), self-modifying code (§4.4). |
| **MEM** | `updp11_core` | Request on `dbus` (byte enables, data replicated in bytes). It is issued only if WB is not waiting for a response, or if that response arrives in the same cycle without error. |
| **WB** | `updp11_core` | Response from `dbus` (byte selection, sign extension); writes registers and PSW, including the flags of the loads (`MOV (R1),R2` sets N and Z). A bus `err` flushes what comes behind and generates the trap to `004`. |

Ideal throughput: 1 micro-op/cycle. `MOV R1,R2` = 1 uop; `ADD R1,(R2)` = 3 uops (LD, ADD, ST);
`MOV @X(R1),@Y(R2)` ≈ 4 uops.

### 4.1 Registers visible to the micro-ops (4-bit index)

| Index | Register |
|---|---|
| 0–6 | R0–R6 (R6 = current SP) |
| 7 | R7/PC — only as a **destination** (causes a redirection). Never read. |
| 8–11 | T0–T3, internal temporaries of the sequence |
| 12 | PSW (full read/write: MTPS, MFPS, RTI, traps) |
| 13–14 | Reserved (kernel/user SP with MMU) |
| 15 | Zero (reads 0, writes ignored) |

### 4.2 Micro-op format

| Field | Bits | Description |
|---|---|---|
| `kind` | 3 | `ALU`, `LD`, `ST`, `BR` (conditional branch), `EIS`, `SYS` |
| `aluop` | 5 | ALU operation (§5), SYS subcode or `{pred, cond}` in BR |
| `byte` | 1 | Byte operation/access |
| `rd` | 4 | Destination register (`wen` implied if `rd != 15`) |
| `rs1` | 4 | Source A (address base in LD/ST) |
| `rs2` | 4 | Source B (data to write in ST) |
| `a_imm` | 1 | ALU A = `imm` instead of `rs1` (immediate source `#n`) |
| `b_imm` | 1 | ALU B = `imm` instead of `rs2` (offsets, constants) |
| `imm` | 16 | Immediate (offset, constant, resolved PC, branch target) |
| `setcc` | 1 | Update the PSW NZVC with the flags the operation affects |
| `last` | 1 | Last micro-op of the instruction (interrupt point, trap boundary) |
| `next_pc` | 16 | PC of the next instruction (for branches not taken, traps and faults) |

A and B are never both immediate (ID puts the source in T0 if needed). Unused operands point
to the zero register.

- **ALU**: `rd <- f(A, B)`. With `rd = PC` it redirects the fetch (it is always the last one of
  its instruction). With `rd = PSW` it writes the whole PSW.
- **LD**: `rd <- mem[rs1 + imm]`. Bytes are sign-extended. With `setcc` it applies the
  MOV rules (N, Z, V=0). With `rd = PSW` it loads the whole PSW (RTI). It never loads the PC.
- **ST**: `mem[rs1 + imm] <- rs2`. With `setcc` it sets the MOV flags from the data.
- **BR**: `aluop = {pred, cond}`; `cond = {IR[15], IR[10:8]}` of the branch (1..15) or 0 = `rs1 != 0`
  (SOB). `imm` = target. If the result does not match `pred` (ID already redirected when
  `pred = 1`), EX redirects to `imm` or to `next_pc`.
- **SYS**: `MTPS` (PSW[7:5] and NZVC from A; T bit and high byte untouched), `SPL` (PSW[7:5] =
  `imm`), `RESET` (`bus_init_o` pulse on retiring).
- **EIS** (§4.12): `LDP` (the unit stores A:B as the pair R:R\|1), `MUL` (A = operand, B = R),
  `DIV`, `ASH` (A = count, B = R), `ASHC` (A = count, with the stored pair) write to `rd`
  the high part or the result; `LO` writes to `rd` the second half (R\|1).

MOVB to a register sign-extends; the other byte operations on a register keep the high byte.
The exact semantics of each micro-op is in `model/uop_interp.py`.

### 4.3 Splitting of the addressing modes

Source operand in mode *m* on Rn (`inc` = 1 for bytes, 2 for words or if Rn is SP/PC):

| Mode | Syntax | Micro-ops | Value |
|---|---|---|---|
| 0 | `Rn` | — | Rn |
| 1 | `(Rn)` | `LD T0,[Rn+0]` | T0 |
| 2 | `(Rn)+` | `LD T0,[Rn+0]`; `ADD Rn,Rn,#inc` | T0 |
| 3 | `@(Rn)+` | `LD T2,[Rn+0]`; `LD T0,[T2+0]`; `ADD Rn,Rn,#2` | T0 |
| 4 | `-(Rn)` | `LD T0,[Rn-inc]`; `ADD Rn,Rn,#-inc` | T0 |
| 5 | `@-(Rn)` | `LD T2,[Rn-2]`; `LD T0,[T2+0]`; `ADD Rn,Rn,#-2` | T0 |
| 6 | `X(Rn)` | `LD T0,[Rn+X]` | T0 |
| 7 | `@X(Rn)` | `LD T2,[Rn+X]`; `LD T0,[T2+0]` | T0 |
| 2, PC | `#n` | — | immediate *n* |
| 3, PC | `@#a` | `LD T0,[Z+a]` | T0 |
| 6, PC | `a` (relative) | `LD T0,[Z+(PC+X)]` | T0 |
| 7, PC | `@a` | `LD T2,[Z+(PC+X)]`; `LD T0,[T2+0]` | T0 |

The register update (autoincrement/decrement) always goes **after** the access,
with the address already adjusted; the effect is the same and it simplifies the splitting.

Read-modify-write destination operand: it is loaded into T1, operated on and written
with `ST` recomputing the same address; the register update goes at the end. This gives
the semantics of the PDP-11/34/40/45/70: in `OPR R,(R)+` and `OPR R,-(R)` the source is the
**initial** value of R. Write-only destinations (MOV, CLR) skip the LD; read-only ones
(CMP, BIT, TST) skip the ST. `MOV` from memory to a register loads directly into the register,
and `MOV` from a register to memory sets the flags in the `ST` itself.

Every write to R7 is the **last** micro-op of its instruction (JMP, RTS, `MOV x,PC`…),
so the redirection never discards micro-ops of the instruction itself.

### 4.4 Hazards, forwarding and flushes

- **Forwarding to EX**: each operand can come from the M or the W stage, but only from values
  already registered (ALU results). The data of a load is not forwarded to the ALU: EX waits
  and picks it up in its operand registers in the cycle in which WB writes it. **RR** takes
  the value that WB writes in that same cycle. Where each operand will come from is decided
  by RR, when the micro-op enters EX (the producer that is in EX will be in M; the one in M,
  in M or in W), so EX only has a three-input multiplexer per operand with a registered
  selection. The immediates arrive already in the operand registers.
- **The PSW** is forwarded as an implicit input (flags, branch conditions, MTPS, SPL, RTI,
  mapped PSW), so none of that flushes the pipeline. As an *operand* (MFPS, the PSW that
  a trap pushes) it is not forwarded: EX waits until nothing that writes it is left in M or W.
- **Load-use**: if the micro-op in EX needs the result or the flags of a load (in M or in
  W), it waits: 2 bubble cycles with zero-wait memory. An LD/ST always counts as a use
  of the PSW (it could go to the mapped PSW), so that the wait does not depend on the
  computed address.
- If WB is waiting for the `dbus` response, EX does not advance either. While EX waits, its
  operands are refreshed, so as not to lose values from producers that retire.
- **Registered flushes**: the redirections (write to the PC, misprediction, self-modifying
  code) and the faults (odd address in EX, bus error in WB) are decided in one cycle and
  applied in the next one from registers: ID is flushed, the fetch is redirected or the trap
  is requested. Whatever would enter EX in the cycle of the decision is discarded. That way
  neither the ALU nor the bus reach the fetch and the decoder combinationally.
- **One-entry (skid) buffer between ID and RR**: the decoder sees a registered "ready";
  if EX does not accept a micro-op, it waits in the buffer.
- **Self-modifying code**: if an `ST` writes to the 16 words following its
  instruction, when that instruction finishes in EX what comes behind is flushed and read
  again from `next_pc`; the fetch requests nothing until the store has reached memory
  (M and W empty). A store over code already fetched along the path of a taken branch
  (the target of a predicted `BR`) is not detected. It only makes sense if `ibus` and `dbus`
  see the same memory.

### 4.5 Mapped PSW

With `HAS_PSW_MMIO = 1`, data LD/ST to `PSW_ADDR` (and to `PSW_ADDR+1` for bytes) are
resolved by EX without going out to the bus: a read returns the forwarded PSW and a write
replaces it, except for the T bit. If the instruction sets flags (MOV), the flags are applied
first and then the data on top, as in SIMH: writing the high byte leaves the MOV flags in the
low one. The fetch does not see the mapped PSW.

### 4.6 Branches

- `BR`, `SOB`, backward `Bxx` (predicted taken) and `JMP`/`JSR` with an absolute or
  PC-relative target redirect the fetch from ID, from a register, the cycle after the
  instruction starts (meanwhile PD starts nothing).
- Conditional branches are resolved in EX; on a misprediction, EX redirects and ID and RR are
  flushed. Later on: a small BHT.

### 4.7 Traps, interrupts and faults

A trap sequence is injected by ID as normal micro-ops. As in SIMH, the vector is
read before pushing:

```
ADD T1,Z,#pc_ret ; LD T0,[Z+vec] ; LD T3,[Z+vec+2]
ST  [SP-2],PSW   ; ST [SP-4],T1  ; ADD SP,SP,#-4
ADD PSW,T3,#0    ; ADD PC,T0,#0  (last)
```

| Vector | Cause |
|---|---|
| `004 (04)` | Odd address in a data access or in the fetch, bus error, JMP/JSR with mode 0 |
| `010 (08)` | Reserved instruction or mode |
| `014 (0C)` | BPT |
| `020 (10)` | IOT |
| `030 (18)` | EMT |
| `034 (1C)` | TRAP |

- **Interrupts**: only between instructions and with the pipeline empty, if `irq_pri > PSW.prio`.
  While there is a request of sufficient priority (according to the architectural PSW), ID
  starts no new instructions, so that the pipeline drains. It is accepted at most 5
  instructions after it becomes acceptable.
- **Instruction traps**: ID knows them when decoding.
- **Data faults** (odd address in EX, `err` in WB): what comes behind is flushed, the
  faulting micro-op is not completed and ID injects the trap to `004` with the `next_pc` of
  that instruction. Side effects already done (autoincrements) are not undone, as in
  most real models.
- A HALT or WAIT decoded on a path that is later flushed has no effect.

### 4.8 Chosen semantics and deviations

The reference is a PDP-11/40 with SIMH semantics (`model/pdp11_isa.py`). Differences and
doubtful cases, decided as follows:

| Case | Behaviour |
|---|---|
| `OPR R,(R)+`, `OPR R,-(R)` | The source is the **initial** value of R (11/34/40/45/70) |
| `-(PC)`, `@-(PC)` | Reserved mode: trap to `010` |
| `SOB PC,…` | Reserved: trap to `010` |
| Instruction trap (EMT, TRAP, BPT, IOT, reserved, JMP/JSR mode 0) | No operand side effects; pushes the address following the opcode |
| Instruction at an odd address or bus error in the fetch | Trap to `004` pushing the address of the instruction |
| `RTS SP` | SP is left with the value popped from the stack, without `+2` (as in SIMH) |
| `MTPS` | Changes PSW[7:5] and NZVC; does not touch the T bit or the high byte (there are no modes: always kernel) |
| Write to the mapped PSW | Does not change the T bit; the MOV flags are applied before the data |
| `MOV` to memory whose store fails (odd or bus error) | The flags do not change (SIMH does leave those of the MOV); the other operations have already set them before the store |
| EIS (MUL, DIV, ASH, ASHC) | As in SIMH (J11, 11/70): DIV by zero sets Z, V and C and does not change the registers; a quotient that does not fit sets V (and N according to the sign) and does not change them either. With R6 or R7, R\|1 is the PC: it is read and written (jumps), as in SIMH |
| MFPI, MTPI, MFPD, MTPD, MFPT, FIS, FPU | Reserved: trap to `010` |
| T bit (trace) | Pending: currently ignored |
| Fault inside a trap sequence (odd stack) | Pending: today it repeats the trap; real hardware halts |

### 4.9 Resources (Efinity, Trion T8F81)

Measured with Efinity (mapping only) on the Trion T8F81 of the Efinix Xyloni, the first
board; its support, and the script that made these figures, have since been removed. The
Gowin figures of each board are in its document ([tang9k.md](tang9k.md),
[tang20k.md](tang20k.md)).

| Block | LUT4 | ADD | FF | RAM 5K |
|---|---|---|---|---|
| full `updp11_core` | 2870 | 189 | 1000 | 0 |
| `updp11_core_unified` (core + arbiter) | 2989 | 189 | 940 | 0 |
| of which: decoder | 955 | 107 | 153 | 0 |
| of which: fetch | 396 | 29 | 143 | 0 |
| of which: ALU | 441 | 20 | 0 | 0 |
| of which: register file | 15 | 0 | 192 | 0 |
| of which: RR/EX/MEM/WB and forwarding | 1007 | 17 | 259 | 0 |

About 3,000 LEs out of 7,384 (41 %). The per-block breakdown is from an earlier synthesis;
since then the PC of each micro-op travels down to WB (to report faults and, later on,
for debugging) and the registered flush and the buffer between ID and RR (§4.4) were added,
about 250 more FFs. Inside the Xyloni's SoC the core met timing at 33.33 MHz (§4.11); with EIS and the debug interface that SoC ran at 31.25 MHz. The register file is in **flip-flops**
(`syn_ramstyle = "registers"`): its read multiplexers end up in the core's logic.
If Efinity infers it in block RAM it takes 2 blocks and saves about 346 LUT4 and 191 FF; it
was decided to leave all the RAM blocks for the SoC's memory.

### 4.10 An Efinity synthesis bug (2026.1)

Efinity synthesizes the sum `pcb + 16'd2 + x` (the PC-relative target in
`updp11_ea.v`) wrongly: in the netlist bit 0 of the result comes out inverted for ~3 % of the
inputs (3,177 out of 100,000; the same if the sum is split into two signals). On the board,
the monitor's `JSR PC,puts` jumped to an odd address, the trap to `004` led into empty RAM and
the CPU ended up in `HALT`. The RTL simulation could not see it.

It is avoided by writing the sum over the high bits only (`pcb` is even):
`{pcb[15:1] + x[15:1] + 15'd1, x[0]}`, which gives 0 differences.

That is why Efinity's netlists were also verified while that board was supported (see
[plan.md](plan.md)): the decoder's with
the semantic verification, the ALU's with its vectors, the fetch's with its testbench and the
whole board's with a simulated serial console.

### 4.11 Frequency: what was done to reach 33 MHz

On the Trion T8 routing weighs more than logic (from 1.3 to 4.5 ns per net versus 0 ns per
LUT in the report), so every LUT level counts. From the first SoC at 22.92 MHz (maximum
23.8) it went to 33.33 MHz (maximum 34.80, tested on the board) with these changes:

| Path | Before | Now |
|---|---|---|
| Decoder: class → phases → next phase, with the "stored instruction or from the queue" multiplexer | All in one cycle | PD and SQ (§4, table); SQ only reads registers; the redirection from ID comes out of a register |
| Consuming from the queue: instruction length → queue enable | Computed in ID | Stored with each word in the fetch (`updp11_ilen.vh`); the decision to request another word does not wait for the consumption |
| Forwarding: compare `rd` of M and W with `rs` in EX, plus the PSW and the immediate | 5 levels | Selection decided in RR (§4.4); immediates already in `x_a`/`x_b`; PSW as an operand with a wait |
| Flags: sum → result → Z → flag multiplexer → PSW | In series | Z of the sum without carry propagation; V and C of INC/DEC/NEG/ADC/SBC from the operand; the adder flags are chosen in the last multiplexer (`cc_add` / `cc_log`) |
| Mapped PSW and self-modifying code: address → comparison | Adder and then comparison | Comparison of the sum without carry propagation (`sum_hi_eq`) |
| Unified bus: data request → arbiter → "same slave?" → `stall` → fetch | Address comparison in the `stall` | The SoC decoder separates fixed- and variable-latency slaves (`VAR_LAT`, [soc.md](soc.md) §4.1): its `stall` comes out of a register |

Cost in cycles: one more micro-op of latency at the start of each instruction after a flush or
a branch resolved in ID (in steady state PD and SQ overlap), and the wait for MFPS or for
the pushed PSW if the previous instruction has just changed the flags.

### 4.12 EIS: MUL, DIV, ASH, ASHC

With `HAS_EIS = 1`, ID treats the operand of the instruction as a source (the operand A
phases, with their autoincrements before reading the registers, as in SIMH) and adds:

| Instruction | Micro-ops |
|---|---|
| `MUL src,R` | `MUL R←(src, R)`; `LO R\|1` |
| `DIV src,R` | `LDP (R, R\|1)`; `DIV R←src`; `LO R\|1` |
| `ASH src,R` | `ASH R←(src, R)` |
| `ASHC src,R` | `LDP (R, R\|1)`; `ASHC R←src`; `LO R\|1` |

If R is odd, R\|1 is the same register and the last write (the low part) is the one that
stays, as in SIMH. With R6 or R7, R\|1 is the PC: ID reads the PC from T1 (`T1 ← next_pc`
before) and what goes to R7 is written to T1 and copied to the PC with a last ALU micro-op, so
that micro-ops do not read R7 and only the last one writes the PC.

**The unit** (`updp11_eis.v`) is multicycle and sits in EX: the `MUL`, `DIV`, `ASH` or
`ASHC` micro-op starts it as soon as its operands are good (no pending hazards) and waits in
EX until it finishes; `LDP` and `LO` go through in one cycle. Its inputs and outputs are
registers, so it does not lengthen the EX paths. When DIV fails, the unit returns the
original pair: the writes of `DIV` and `LO` are always unconditional and the normal forwarding
still holds.

| Implementation | Cycles in EX (max.) |
|---|---|
| MUL with the FPGA multiplier (`EIS_MUL_HW = 1`; the Trion T8 has 8 of 18×18) | 3 |
| Iterative MUL, 1 bit/cycle | 20 |
| DIV, 1 bit/cycle / 2 bits/cycle | 21 / 13 |
| ASH, ASHC, 1 bit/cycle (up to 32 positions) / in one cycle | 36 / 4 |

The semantics follows SIMH (`pdp11_cpu.c`; see §4.8) and is in `eis_calc` in
`model/pdp11_isa.py`, which is used by the ISA model, the micro-op interpreter and the unit's
vectors.

---

## 5. ALU

Inputs `a` (source), `b` (destination), input NZVC and `byte`. Outputs `y`, NZVC and the mask
of the flags the operation modifies. Flag semantics identical to SIMH (`pdp11_cpu.c`).
In byte mode the sign bit is bit 7 and `y[15:8] = b[15:8]` (except MOV, which sign-extends).

| Op | Result | N Z V C |
|---|---|---|
| ADD | b + a | NZ, V=overflow, C=carry |
| SUB | b − a | NZ, V=overflow, C=borrow |
| CMP | a − b | NZ, V, C=borrow (no write) |
| BIT / BIC / BIS / XOR | a&b / b&~a / b\|a / b^a | NZ, V=0, C= |
| MOV | a (byte: extended) | NZ, V=0, C= |
| CLR | 0 | N=0 Z=1 V=0 C=0 |
| COM | ~b | NZ, V=0, C=1 |
| INC / DEC | b±1 | NZ, V=(y==100000 (8000) / 077777 (7FFF)), C= |
| NEG | −b | NZ, V=(y==100000 (8000)), C=(y≠0) |
| ADC / SBC | b±C | NZ, V=C∧(y==8000 / 7FFF), C=C∧(y==0 / FFFF) |
| TST | b | NZ, V=0, C=0 |
| ROR / ROL / ASR / ASL | shifts | NZ, C=bit shifted out, V=N⊕C |
| SWAB | bytes swapped | N,Z of the low byte, V=0, C=0 |
| SXT | N ? 177777 (FFFF) : 0 | Z=¬N, V=0 (N, C =) |
| CCOP | — | Set/clear of the flags in the mask (`SEC`, `CLV`, `SCC`…) |
