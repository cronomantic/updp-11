// updp11_defs.vh - Shared constants of the uPDP-11 core
// See docs/core.md

`ifndef UPDP11_DEFS_VH
`define UPDP11_DEFS_VH

// ---------------------------------------------------------------------------
// ALU operations (5 bits). Convention: a = source, b = destination.
// ---------------------------------------------------------------------------
`define ALU_ADD   5'd0    // b + a
`define ALU_SUB   5'd1    // b - a
`define ALU_CMP   5'd2    // a - b (flags only)
`define ALU_BIT   5'd3    // a & b (flags only)
`define ALU_BIC   5'd4    // b & ~a
`define ALU_BIS   5'd5    // b | a
`define ALU_XOR   5'd6    // b ^ a
`define ALU_MOV   5'd7    // a (byte: sign extension)
`define ALU_CLR   5'd8
`define ALU_COM   5'd9
`define ALU_INC   5'd10
`define ALU_DEC   5'd11
`define ALU_NEG   5'd12
`define ALU_ADC   5'd13
`define ALU_SBC   5'd14
`define ALU_TST   5'd15   // b (flags only)
`define ALU_ROR   5'd16
`define ALU_ROL   5'd17
`define ALU_ASR   5'd18
`define ALU_ASL   5'd19
`define ALU_SWAB  5'd20   // word only
`define ALU_SXT   5'd21   // word only
`define ALU_CCOP  5'd22   // a[4] = set/clear, a[3:0] = NZVC mask

// ---------------------------------------------------------------------------
// Flags within an {N,Z,V,C} vector
// ---------------------------------------------------------------------------
`define CC_N 3
`define CC_Z 2
`define CC_V 1
`define CC_C 0

// ---------------------------------------------------------------------------
// Registers visible to the micro-ops (4 bits)
// ---------------------------------------------------------------------------
`define REG_R0   4'd0
`define REG_SP   4'd6
`define REG_PC   4'd7     // destination only
`define REG_T0   4'd8
`define REG_T1   4'd9
`define REG_T2   4'd10
`define REG_T3   4'd11
`define REG_PSW  4'd12
`define REG_ZERO 4'd15

// ---------------------------------------------------------------------------
// Micro-op kinds (3 bits)
// ---------------------------------------------------------------------------
`define UK_ALU   3'd0
`define UK_LD    3'd1
`define UK_ST    3'd2
`define UK_BR    3'd3
`define UK_EIS   3'd4
`define UK_SYS   3'd5

// ---------------------------------------------------------------------------
// Subcodes of the SYS micro-ops (in the aluop field)
// ---------------------------------------------------------------------------
`define SYS_MTPS  5'd0    // PSW = {PSW[15:8], a[7:5], PSW[4], a[3:0]}
`define SYS_SPL   5'd1    // PSW[7:5] = imm[2:0]
`define SYS_RESET 5'd2    // bus reset pulse

// ---------------------------------------------------------------------------
// EIS micro-ops (in the aluop field). The four instructions match IR[10:9].
// LDP stores the pair R:R|1 (A, B) in the unit; LO writes to rd the second
// half of the last result (R|1 of MUL, DIV and ASHC).
// ---------------------------------------------------------------------------
`define EIS_MUL   5'd0    // A = operand, B = R -> rd = high
`define EIS_DIV   5'd1    // A = divisor, stored pair -> rd = quotient
`define EIS_ASH   5'd2    // A = count, B = R -> rd
`define EIS_ASHC  5'd3    // A = count, stored pair -> rd = high
`define EIS_LDP   5'd4
`define EIS_LO    5'd5

// ---------------------------------------------------------------------------
// BR micro-ops: aluop = {pred, cond[3:0]}
//   cond = {IR[15], IR[10:8]} of the branch instruction (1..15),
//   cond 0 = "rs1 != 0" (SOB). pred = 1 if ID already redirected to the target.
//   imm = target; if taken and pred=0, or not taken and pred=1, EX redirects.
// ---------------------------------------------------------------------------
`define BR_REGNZ  4'd0

`endif
