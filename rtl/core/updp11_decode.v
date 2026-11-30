// updp11_decode.v - ID stage: decoding and splitting into micro-ops
//
// See docs/core.md, section 4.
//
// Two sub-stages:
//
// - PD (predecode): looks at the whole instruction at the head of the fetch
//   queue (opcode and up to two extension words), classifies it, analyses
//   its operands and computes targets and constants. When the instruction
//   starts, it consumes it entirely from the queue and stores all of that in
//   registers.
// - SQ (sequencer): from those registers only, it emits the micro-ops, one
//   per cycle, into an output register with valid/ready. Each instruction is
//   described by a vector of present "phases"; each present phase emits one
//   micro-op and the last one carries u_last.
//
// PD can start an instruction in the same cycle in which SQ emits the last
// micro-op of the previous one, so in steady state no cycle is lost; the
// first micro-op comes out the cycle after the start.
//
// - Redirects the fetch unit (the cycle after the start, from a register)
//   for instructions whose target is known in ID: BR, Bxx predicted taken
//   (backward branch), SOB, JMP/JSR with an absolute or PC-relative target.
//   While the redirect is pending, PD starts nothing.
// - Injects the trap sequence for: EMT, TRAP, BPT, IOT, reserved
//   instructions (010), JMP/JSR with mode 0 (004), odd instruction address or
//   bus error on fetch (004), faults from later stages (trap_req) and
//   interrupts.
// - Interrupts are only accepted between instructions and with the pipeline
//   empty (pipe_empty), so q_pc is the architectural PC and the PSW is stable.
//
// - EIS (HAS_EIS): MUL, DIV, ASH and ASHC. The operand is handled as a source
//   (phases P_SPRE..P_SPOST) and then: [LDP] (in phase P_DLD), the
//   instruction micro-op (P_OP) and [LO] (in P_ST). Without HAS_EIS they are
//   reserved.
//
// - Halt (console mode), for the debug interface: dbg_halt requests a halt,
//   dbg_run continues, dbg_step lets a single instruction start (or the entry
//   of an interrupt). HALT and breakpoints also halt. While halted, ID starts
//   nothing and the pipeline drains; then q_pc is the PC. A breakpoint is
//   checked when the instruction starts (registered, off the critical path)
//   and the next cycle cancels it before anything is emitted and redirects
//   the fetch unit to its address. HALT and breakpoints may be on a
//   speculative path: a flush clears them, as it did with HALT before.
//
// To do: T bit (trace), MFPI/MTPI (MMU).

`include "updp11_defs.vh"

module updp11_decode #(
    parameter HAS_EIS = 1               // MUL, DIV, ASH, ASHC (otherwise, trap to 010)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        flush,           // EX/MEM: discard everything in ID

    // Fetch queue
    input  wire [2:0]  q_valid,
    input  wire [15:0] q_w0,
    input  wire [15:0] q_w1,
    input  wire [15:0] q_w2,
    input  wire [1:0]  q_len,           // instruction length (from fetch)
    input  wire [2:0]  q_err,
    input  wire [15:0] q_pc,
    output wire [1:0]  q_consume,

    // Fetch redirect from ID (registered)
    output reg         id_redirect,
    output reg  [15:0] id_redirect_pc,

    // Fault in a later stage (arrives together with flush)
    input  wire        trap_req,
    input  wire [15:0] trap_vec,
    input  wire [15:0] trap_pc,
    input  wire [15:0] trap_ipc,        // address of the faulting instruction (traces)

    // Interrupts
    input  wire        irq_req,
    input  wire [2:0]  irq_pri,
    input  wire [8:2]  irq_vec,
    output wire        irq_ack,
    input  wire [2:0]  psw_prio,
    input  wire        pipe_empty,      // no micro-ops in RR..WB

    output wire        stop,            // halt requested (HALT, breakpoint, debugger)
    output reg         waiting,

    // Debug (pulses and PC comparators)
    input  wire        dbg_halt,
    input  wire        dbg_run,
    input  wire        dbg_step,
    input  wire [1:0]  dbg_bp_en,
    input  wire [15:0] dbg_bp0,
    input  wire [15:0] dbg_bp1,
    output wire [1:0]  stop_cause,      // 0 debugger, 1 HALT, 2 breakpoint, 3 step
    output wire        idle,            // ID with no instruction in progress and no micro-op pending

    // Micro-op towards RR
    output reg         u_valid,
    input  wire        u_ready,
    output reg  [2:0]  u_kind,
    output reg  [4:0]  u_op,
    output reg         u_byte,
    output reg  [3:0]  u_rd,
    output reg  [3:0]  u_rs1,
    output reg  [3:0]  u_rs2,
    output reg         u_a_imm,
    output reg         u_b_imm,
    output reg  [15:0] u_imm,
    output reg         u_setcc,
    output reg         u_last,
    output reg  [15:0] u_next_pc,
    output reg  [15:0] u_pc
);

    localparam [3:0] ZR = `REG_ZERO, T0 = `REG_T0, T1 = `REG_T1, T2 = `REG_T2,
                     SP = `REG_SP, PC = `REG_PC, PSW = `REG_PSW;

    // Phases of the "operands" family
    localparam P_SPRE = 0, P_SACC = 1, P_SPOST = 2, P_DPRE = 3, P_DLD = 4,
               P_EA = 5, P_OP = 6, P_ST = 7, P_DPOST = 8, P_JRET = 9,
               P_JPUSH = 10, P_JSPD = 11, P_JSETR = 12, P_JUMP = 13;

    localparam C_OPER = 3'd0, C_TRAP = 3'd1, C_RTI = 3'd2, C_RTS = 3'd3,
               C_MARK = 3'd4, C_SOB = 3'd5, C_BCC = 3'd6, C_ONE = 3'd7;

    // Subclasses of C_ONE
    localparam O_CCOP = 2'd0, O_SPL = 2'd1, O_RESET = 2'd2;

    // =======================================================================
    // PD: predecode of the queue head
    // =======================================================================
    wire [15:0] c_ir = q_w0;
    wire [15:0] c_x1 = q_w1;
    wire [15:0] c_x2 = q_w2;
    wire [15:0] c_pc = q_pc;

    wire       b15  = c_ir[15];
    wire [2:0] op3  = c_ir[14:12];
    wire [5:0] op6  = c_ir[11:6];
    wire [2:0] sm   = c_ir[11:9], sr = c_ir[8:6];
    wire [2:0] dm   = c_ir[5:3],  dr = c_ir[2:0];

    wire g0     = (op3 == 3'd0);
    wire is_dop = (op3 != 3'd0) && (op3 != 3'd7);
    wire is_mov = is_dop && (op3 == 3'd1);

    wire is_halt  = (c_ir == 16'o000000);
    wire is_wait  = (c_ir == 16'o000001);
    wire is_rti   = (c_ir == 16'o000002) || (c_ir == 16'o000006);
    wire is_bpt   = (c_ir == 16'o000003);
    wire is_iot   = (c_ir == 16'o000004);
    wire is_reset = (c_ir == 16'o000005);
    wire is_jmp   = (c_ir[15:6] == 10'o0001);
    wire is_rts   = (c_ir[15:3] == 13'o00020);
    wire is_spl   = (c_ir[15:3] == 13'o00023);
    wire is_ccop  = (c_ir[15:5] == 11'o0005);
    wire is_swab  = (c_ir[15:6] == 10'o0003);
    wire is_bxx   = (c_ir[14:11] == 4'd0) && (b15 || c_ir[10:8] != 3'd0);
    wire is_br    = is_bxx && !b15 && (c_ir[10:8] == 3'd1);
    wire is_jsr   = !b15 && (c_ir[14:9] == 6'o04);
    wire is_emt   = (c_ir[15:8] == 8'o210);
    wire is_trapi = (c_ir[15:8] == 8'o211);
    wire is_sgl   = g0 && ((op6 >= 6'o50 && op6 <= 6'o63) || (!b15 && op6 == 6'o67)) || is_swab;
    wire is_mark  = !b15 && g0 && (op6 == 6'o64);
    wire is_mtps  =  b15 && g0 && (op6 == 6'o64);
    wire is_mfps  =  b15 && g0 && (op6 == 6'o67);
    wire is_xor   = !b15 && (op3 == 3'd7) && (sm == 3'd4);
    wire is_sob   = !b15 && (op3 == 3'd7) && (sm == 3'd7) && (sr != 3'd7);
    // EIS: the format (for the length) and the instruction, if present
    wire is_eisf  = !b15 && (op3 == 3'd7) && (sm < 3'd4);
    wire is_eis   = is_eisf && (HAS_EIS != 0);
    wire eis_pair = is_eis && sm[0];            // DIV, ASHC: use R:R|1
    wire eis_lo   = is_eis && (sm != 3'd2);     // MUL, DIV, ASHC: write R|1
    // With R6 or R7, R|1 is the PC (as in SIMH: it is read and written, that
    // is, it jumps). Micro-ops do not read R7 nor write the PC except in the
    // last one: the PC is read from T1 (T1 <- next_pc earlier, in phase
    // P_DPRE) and what goes to R7 is written to T1 and copied to the PC at the
    // end (phase P_DPOST).
    wire eis_pcin  = is_eis && ((sr == 3'd7) || (sr == 3'd6 && eis_pair));
    wire eis_pcout = is_eis && ((sr == 3'd7) || (sr == 3'd6 && eis_lo));
    wire [3:0] eis_rhi = (sr == 3'd7) ? T1 : {1'b0, sr};                   // R
    wire [3:0] eis_rlo = ((sr | 3'd1) == 3'd7) ? T1 : {1'b0, sr | 3'd1};   // R|1
    // Destination of the main micro-op: with R7 and a second half, the latter wins
    wire [3:0] eis_rd  = (sr == 3'd7) ? (eis_lo ? ZR : T1) : {1'b0, sr};

    wire is_known = is_halt | is_wait | is_rti | is_bpt | is_iot | is_reset |
                    is_jmp | is_rts | is_spl | is_ccop | is_bxx | is_jsr |
                    is_emt | is_trapi | is_sgl | is_mark | is_mtps | is_mfps |
                    is_xor | is_sob | is_dop | is_eis;
    // Everything else (FIS, FPU, MFPI/MTPI, MFPT, gaps) is reserved.

    // Operands
    wire a_en = is_dop | is_mtps | is_xor | is_eisf;
    wire d_en = is_dop | is_sgl | is_xor | is_mfps | is_jmp | is_jsr;
    wire [2:0] a_mode = (is_mtps | is_eisf) ? dm : is_xor ? 3'd0 : sm;
    wire [2:0] a_reg  = (is_mtps | is_eisf) ? dr : sr;
    wire       opbyte = (is_dop && b15 && op3 != 3'd6) || (is_sgl && b15) || is_mtps || is_mfps;

    wire [15:0] p1 = c_pc + 16'd2;

    wire        a_hx, a_isreg, a_isimm, a_resv, a_pre, a_post;
    wire [15:0] a_immv, a_poff, a_off;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [15:0] a_pval, d_pval;             // 1, 2, -1 or -2: 2 bits are stored
    /* verilator lint_on UNUSEDSIGNAL */
    wire [3:0]  a_pbase, a_base;
    updp11_ea ea_a (
        .mode(a_mode), .r(a_reg), .bytesz(opbyte), .is_src(1'b1), .x(c_x1), .pcb(p1),
        .has_ext(a_hx), .is_reg(a_isreg), .is_imm(a_isimm), .imm_val(a_immv), .resv(a_resv),
        .pre(a_pre), .pre_base(a_pbase), .pre_off(a_poff), .base(a_base), .off(a_off),
        .post(a_post), .post_val(a_pval)
    );
    wire a_ext = a_en & a_hx;
    wire [15:0] pa = p1 + (a_ext ? 16'd2 : 16'd0);

    wire        d_hx, d_isimm, d_resv, d_pre, d_post;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        d_isreg;                    // the destination uses d_reg0 / d_pc0
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] d_immv, d_poff, d_off;
    wire [3:0]  d_pbase, d_base;
    updp11_ea ea_d (
        .mode(dm), .r(dr), .bytesz(opbyte), .is_src(1'b0), .x(a_ext ? c_x2 : c_x1), .pcb(pa),
        .has_ext(d_hx), .is_reg(d_isreg), .is_imm(d_isimm), .imm_val(d_immv), .resv(d_resv),
        .pre(d_pre), .pre_base(d_pbase), .pre_off(d_poff), .base(d_base), .off(d_off),
        .post(d_post), .post_val(d_pval)
    );
    wire d_ext = d_en & d_hx;

    // The length arrives registered from fetch (critical path: consuming from
    // the queue); the one from the operand analysis must match
    wire [1:0]  len     = q_len;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [1:0]  len_dec = 2'd1 + {1'b0, a_ext} + {1'b0, d_ext};
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] next_pc = c_pc + {13'd0, len, 1'b0};

    wire a_mem  = a_en & ~a_isreg & ~a_isimm & ~a_resv;
    wire d_reg0 = d_en & (dm == 3'd0);                  // includes the PC
    wire d_pc0  = d_reg0 & (dr == 3'd7);
    wire d_mem  = d_en & ~d_reg0 & ~d_resv;

    // Is the destination read / written?
    wire sgl_clr = is_sgl && (op6 == 6'o50);
    wire sgl_tst = is_sgl && (op6 == 6'o57);
    wire sgl_sxt = is_sgl && (op6 == 6'o67);
    wire d_rd = (is_dop & ~is_mov) | (is_sgl & ~sgl_clr & ~sgl_sxt) | is_xor;
    wire d_wr = (is_dop & (op3 != 3'd2) & (op3 != 3'd3)) | (is_sgl & ~sgl_tst) | is_xor | is_mfps;

    // ALU operation
    reg [4:0] aluop;
    always @* begin
        aluop = `ALU_MOV;
        if (is_eisf) aluop = {3'b000, sm[1:0]};        // `EIS_MUL..`EIS_ASHC
        else if (is_dop) begin
            case (op3)
                3'd1: aluop = `ALU_MOV;
                3'd2: aluop = `ALU_CMP;
                3'd3: aluop = `ALU_BIT;
                3'd4: aluop = `ALU_BIC;
                3'd5: aluop = `ALU_BIS;
                default: aluop = b15 ? `ALU_SUB : `ALU_ADD;
            endcase
        end else if (is_swab)  aluop = `ALU_SWAB;
        else if (is_xor)       aluop = `ALU_XOR;
        else if (is_mfps)      aluop = `ALU_MOV;
        else if (is_mtps)      aluop = `SYS_MTPS;
        else if (is_sgl) begin
            case (op6)
                6'o50: aluop = `ALU_CLR;
                6'o51: aluop = `ALU_COM;
                6'o52: aluop = `ALU_INC;
                6'o53: aluop = `ALU_DEC;
                6'o54: aluop = `ALU_NEG;
                6'o55: aluop = `ALU_ADC;
                6'o56: aluop = `ALU_SBC;
                6'o57: aluop = `ALU_TST;
                6'o60: aluop = `ALU_ROR;
                6'o61: aluop = `ALU_ROL;
                6'o62: aluop = `ALU_ASR;
                6'o63: aluop = `ALU_ASL;
                default: aluop = `ALU_SXT;
            endcase
        end
    end

    // MOV: direct load into the destination register (no ALU micro-op)
    wire mov_ld  = is_mov & d_reg0 & ~d_pc0 & a_mem & ~(a_post & (a_reg == dr));
    // MOV to memory from a register: the ST sets the flags
    wire mov_st  = is_mov & d_mem & ~a_isimm;
    // Immediate source that clashes with the PC read as destination: move it to T0
    wire a_mat   = d_pc0 & d_rd & a_isimm;

    // JMP / JSR
    wire jj       = is_jmp | is_jsr;
    wire j_known  = (d_base == ZR) & ~d_pre;
    wire j_ea     = ~j_known & (is_jsr | (d_post & (d_base != T2)));
    wire jsr_pc   = (sr == 3'd7);

    // Branches
    wire [15:0] br_off  = {{7{c_ir[7]}}, c_ir[7:0], 1'b0};
    wire [15:0] br_tgt  = p1 + br_off;
    wire [15:0] sob_tgt = p1 - {9'd0, c_ir[5:0], 1'b0};
    wire [15:0] mark_sp = p1 + {9'd0, c_ir[5:0], 1'b0};
    wire        br_pred = c_ir[7];                  // backward: taken

    // Instruction traps
    // Only errors on valid queue words count (the other positions may keep
    // bits from earlier requests)
    wire fetch_bad = q_pc[0] | (q_err[0] & q_valid[0]) |
                     (q_err[1] & q_valid[1] & (len >= 2'd2)) |
                     (q_err[2] & q_valid[2] & (len == 2'd3));
    wire illegal   = jj & d_reg0;
    wire reserved  = ~is_known | ((a_en & a_resv) | (d_en & d_resv));

    reg [15:0] dvec;    // instruction trap vector
    always @* begin
        if      (is_emt)   dvec = 16'o030;
        else if (is_trapi) dvec = 16'o034;
        else if (is_bpt)   dvec = 16'o014;
        else if (is_iot)   dvec = 16'o020;
        else if (illegal)  dvec = 16'o004;
        else               dvec = 16'o010;
    end
    wire dec_trap = is_emt | is_trapi | is_bpt | is_iot | illegal | reserved;
    wire p_trap   = fetch_bad | dec_trap;

    // Class and vector of present phases
    reg [2:0]  cls;
    reg [15:0] pres;
    always @* begin
        cls  = C_OPER;
        pres = 16'd0;
        if (p_trap) begin
            cls = C_TRAP; pres = 16'b1111_1111;
        end else if (is_rti) begin
            cls = C_RTI;  pres = 16'b1111;
        end else if (is_rts) begin
            // RTS PC does not need to copy R; RTS SP leaves the loaded value
            // in SP, without the increment (as SIMH does)
            cls = C_RTS;  pres = (dr == 3'd7) ? 16'b1110 :
                                 (dr == 3'd6) ? 16'b1011 : 16'b1111;
        end else if (is_mark) begin
            cls = C_MARK; pres = 16'b1_1111;
        end else if (is_sob) begin
            cls = C_SOB;  pres = 16'b11;
        end else if (is_bxx) begin
            cls = C_BCC;  pres = is_br ? 16'd0 : 16'b1;
        end else if (is_ccop || is_spl || is_reset) begin
            cls = C_ONE;  pres = (is_ccop && c_ir[3:0] == 4'd0) ? 16'd0 : 16'b1;
        end else if (is_halt || is_wait) begin
            cls = C_ONE;  pres = 16'd0;
        end else if (jj) begin
            pres[P_DPRE]  = d_pre;
            pres[P_EA]    = j_ea;
            pres[P_DPOST] = d_post;
            pres[P_JRET]  = is_jsr & jsr_pc;
            pres[P_JPUSH] = is_jsr;
            pres[P_JSPD]  = is_jsr;
            pres[P_JSETR] = is_jsr & ~jsr_pc;
            pres[P_JUMP]  = ~j_known;
        end else begin
            pres[P_SPRE]  = a_mem & a_pre;
            pres[P_SACC]  = a_mem | a_mat;
            pres[P_SPOST] = a_mem & a_post;
            pres[P_DPRE]  = (d_mem & d_pre) | eis_pcin;    // EIS: T1 <- PC
            pres[P_DLD]   = (d_mem & d_rd) | eis_pair;     // EIS: LDP
            pres[P_OP]    = ~mov_ld & ~mov_st;
            pres[P_ST]    = (d_mem & d_wr) | eis_lo;       // EIS: LO
            pres[P_DPOST] = (d_mem & d_post) | eis_pcout;  // EIS: PC <- T1
        end
    end

    // Constants stored for the sequencer. Each operand has a single constant:
    // with a pointer pre-load (pre) it is the offset of that load, and the
    // final access is then [T2 + 0]; otherwise, the immediate or the offset of
    // the access. The same goes for the base.
    wire [15:0] a_k  = a_pre ? a_poff : a_isimm ? a_immv : a_off;
    wire [3:0]  a_rb = a_pre ? a_pbase : a_base;
    wire [15:0] d_k  = is_bxx  ? br_tgt  :
                       is_sob  ? sob_tgt :
                       is_mark ? mark_sp :
                       d_pre   ? d_poff  : d_isimm ? d_immv : d_off;
    wire [3:0]  d_rb = d_pre ? d_pbase : d_base;
    // Post-increment: 1, 2, -1 or -2
    wire [1:0]  a_pv = {a_pval[15], ~a_pval[0]};       // {negative, by 2}
    wire [1:0]  d_pv = {d_pval[15], ~d_pval[0]};

    // Operation source (A)
    wire [3:0] a_loc = (a_mem | a_mat) ? T0 : {1'b0, a_reg};

    // P_OP micro-op, already resolved (unused operands are set to the zero
    // register). If both operands are immediate, B keeps u_imm.
    wire       a_useimm = a_en & a_isimm & ~a_mat;
    wire [3:0] op_rs1   = is_mfps ? PSW : (a_en & ~a_useimm) ? a_loc : ZR;
    wire       op_aimm  = ~is_mfps & a_useimm;
    // MOV does not read the destination: with an immediate source and PC as
    // destination, B must not take u_imm away from the source
    wire       op_bimm  = d_en & ~d_mem & d_pc0 & ~is_mov;
    // EIS: B = R in MUL and ASH; destination R
    wire [3:0] op_rs2   = is_eis ? ((sm[0] == 1'b0) ? eis_rhi : ZR) :
                          (!d_en || (d_pc0 && !d_mem)) ? ZR : d_mem ? T1 : {1'b0, dr};
    wire [3:0] op_rd    = is_eis ? eis_rd : !d_wr ? ZR : d_mem ? T1 : {1'b0, dr};

    // Redirect at start
    wire rd_en = (is_bxx && (is_br || br_pred)) || is_sob || (jj && j_known);

    // Vector and return PC of an instruction trap. The address following the
    // opcode is pushed (as the real hardware does for a reserved
    // instruction); operands have no side effects.
    wire [15:0] t_vec = fetch_bad ? 16'o004 : dvec;
    wire [15:0] t_pc  = fetch_bad ? q_pc    : p1;

    // Phase vector: at most one left?
    function one_left;
        input [15:0] v;
        one_left = ((v & (v - 16'd1)) == 16'd0);
    endfunction

    // =======================================================================
    // Registers between PD and SQ
    // =======================================================================
    reg         busy;                   // micro-ops left to emit
    reg  [15:0] rem;                    // remaining phases (the lowest is the current one)
    reg         last;                   // rem has a single phase
    reg  [2:0]  s_cls;
    reg  [1:0]  s_one;                  // C_ONE subclass
    reg  [2:0]  s_sr, s_dr;
    /* verilator lint_off UNUSEDSIGNAL */
    reg  [10:0] s_ir;                   // IR[10:0] (BCC: condition and direction; CCOP, SPL)
    /* verilator lint_on UNUSEDSIGNAL */
    reg         s_b15;
    reg  [15:0] s_pc, s_npc, s_tvec;    // instruction PC, next / return PC, vector
    reg  [15:0] s_ak, s_dk;
    reg  [3:0]  s_arb, s_drb, s_aloc;
    reg  [2:0]  s_areg;
    reg  [1:0]  s_apv, s_dpv;
    reg         s_apre, s_dpre, s_amat, s_movld, s_movst, s_byte, s_jea, s_jsrpc;
    reg  [4:0]  s_aluop;
    reg         s_mtps, s_eis;
    reg  [3:0]  s_erhi, s_erlo;             // EIS: where to read R and R|1 (and write R|1)
    reg  [3:0]  s_op_rs1, s_op_rs2, s_op_rd;
    reg         s_op_aimm, s_op_bimm;

    // =======================================================================
    // SQ: generation of the micro-op for the current phase
    // =======================================================================
    function [3:0] lowest;
        input [15:0] v;
        integer n;
        begin
            lowest = 4'd0;
            for (n = 15; n >= 0; n = n - 1)
                if (v[n]) lowest = n[3:0];
        end
    endfunction

    wire [3:0]  cur   = lowest(rem);
    wire [15:0] rem_n = rem & (rem - 16'd1);    // without the current phase

    wire [15:0] a_pvv = s_apv[1] ? {15'h7FFF, ~s_apv[0]} : {14'd0, s_apv[0], ~s_apv[0]};
    wire [15:0] d_pvv = s_dpv[1] ? {15'h7FFF, ~s_dpv[0]} : {14'd0, s_dpv[0], ~s_dpv[0]};
    // Final access of each operand
    wire [3:0]  a_mb  = s_apre ? T2 : s_arb;
    wire [15:0] a_mo  = s_apre ? 16'h0000 : s_ak;
    wire [3:0]  d_mb  = s_dpre ? T2 : s_drb;
    wire [15:0] d_mo  = s_dpre ? 16'h0000 : s_dk;

    reg [2:0]  g_kind;
    reg [4:0]  g_op;
    reg        g_byte, g_a_imm, g_b_imm, g_setcc;
    reg [3:0]  g_rd, g_rs1, g_rs2;
    reg [15:0] g_imm;

    task alu;   // rd <- rs1 + imm, no flags
        input [3:0] rd, rs1;
        input [15:0] imm;
        begin
            g_kind = `UK_ALU; g_op = `ALU_ADD; g_rd = rd; g_rs1 = rs1;
            g_b_imm = 1'b1; g_imm = imm;
        end
    endtask
    task ld;
        input [3:0] rd, base;
        input [15:0] off;
        input        bsz;
        begin
            g_kind = `UK_LD; g_rd = rd; g_rs1 = base; g_b_imm = 1'b1; g_imm = off; g_byte = bsz;
        end
    endtask
    task st;
        input [3:0] base;
        input [15:0] off;
        input [3:0] data;
        input        bsz;
        begin
            g_kind = `UK_ST; g_rd = ZR; g_rs1 = base; g_rs2 = data; g_b_imm = 1'b1;
            g_imm = off; g_byte = bsz;
        end
    endtask

    always @* begin
        g_kind = `UK_ALU; g_op = `ALU_ADD; g_byte = 1'b0;
        g_rd = ZR; g_rs1 = ZR; g_rs2 = ZR;
        g_a_imm = 1'b0; g_b_imm = 1'b0; g_imm = 16'h0000; g_setcc = 1'b0;

        case (s_cls)
        // Same order as SIMH: the vector is read before pushing
        C_TRAP: case (cur)
            4'd0: alu(T1, ZR, s_npc);                       // T1 <- return PC
            4'd1: ld(T0, ZR, s_tvec, 1'b0);                 // T0 <- new PC
            4'd2: ld(`REG_T3, ZR, s_tvec + 16'd2, 1'b0);    // T3 <- new PSW
            4'd3: st(SP, 16'hFFFE, PSW, 1'b0);              // [SP-2] <- PSW
            4'd4: st(SP, 16'hFFFC, T1, 1'b0);               // [SP-4] <- PC
            4'd5: alu(SP, SP, 16'hFFFC);                    // SP <- SP-4
            4'd6: alu(PSW, `REG_T3, 16'h0000);              // PSW <- T3
            default: alu(PC, T0, 16'h0000);                 // PC <- T0
        endcase

        C_RTI: case (cur)
            4'd0: ld(T0, SP, 16'h0000, 1'b0);
            4'd1: ld(PSW, SP, 16'h0002, 1'b0);
            4'd2: alu(SP, SP, 16'h0004);
            default: alu(PC, T0, 16'h0000);
        endcase

        C_RTS: case (cur)
            4'd0: alu(T0, {1'b0, s_dr}, 16'h0000);          // T0 <- R
            4'd1: ld((s_dr == 3'd7) ? T0 : {1'b0, s_dr}, SP, 16'h0000, 1'b0);
            4'd2: alu(SP, SP, 16'h0002);
            default: alu(PC, T0, 16'h0000);
        endcase

        C_MARK: case (cur)
            4'd0: alu(SP, ZR, s_dk);                        // SP <- PC + 2N
            4'd1: alu(T0, 4'd5, 16'h0000);                  // T0 <- R5
            4'd2: ld(4'd5, SP, 16'h0000, 1'b0);             // R5 <- (SP)
            4'd3: alu(SP, SP, 16'h0002);                    // SP <- SP+2
            default: alu(PC, T0, 16'h0000);
        endcase

        C_SOB: case (cur)
            4'd0: alu({1'b0, s_sr}, {1'b0, s_sr}, 16'hFFFF); // R <- R-1, no flags
            default: begin
                g_kind = `UK_BR; g_op = {1'b1, `BR_REGNZ}; g_rs1 = {1'b0, s_sr};
                g_b_imm = 1'b1; g_imm = s_dk;
            end
        endcase

        C_BCC: begin
            g_kind = `UK_BR; g_op = {s_ir[7], s_b15, s_ir[10:8]};
            g_b_imm = 1'b1; g_imm = s_dk;
        end

        C_ONE: begin
            case (s_one)
                O_CCOP: begin
                    g_kind = `UK_ALU; g_op = `ALU_CCOP; g_a_imm = 1'b1;
                    g_imm = {11'd0, s_ir[4:0]}; g_setcc = 1'b1;
                end
                O_SPL: begin
                    g_kind = `UK_SYS; g_op = `SYS_SPL; g_imm = {13'd0, s_ir[2:0]};
                end
                default: begin
                    g_kind = `UK_SYS; g_op = `SYS_RESET;
                end
            endcase
        end

        default: case (cur)     // C_OPER
            P_SPRE:  ld(T2, s_arb, s_ak, 1'b0);
            P_SACC:  begin
                if (s_amat) alu(T0, ZR, s_ak);
                else begin
                    ld(s_movld ? {1'b0, s_dr} : T0, a_mb, a_mo, s_byte);
                    g_setcc = s_movld;
                end
            end
            P_SPOST: alu({1'b0, s_areg}, {1'b0, s_areg}, a_pvv);
            P_DPRE:  begin
                if (s_eis) alu(T1, ZR, s_npc);           // EIS: T1 <- PC
                else       ld(T2, s_drb, s_dk, 1'b0);
            end
            P_DLD:   begin
                if (s_eis) begin                         // EIS: LDP (R, R|1)
                    g_kind = `UK_EIS; g_op = `EIS_LDP;
                    g_rs1 = s_erhi; g_rs2 = s_erlo;
                end else
                    ld(T1, d_mb, d_mo, s_byte);
            end
            P_EA:    alu(T0, d_mb, d_mo);
            P_OP: begin
                g_kind  = s_mtps ? `UK_SYS : s_eis ? `UK_EIS : `UK_ALU;
                g_op    = s_aluop;
                g_byte  = s_byte;
                g_setcc = ~s_mtps;
                g_rs1   = s_op_rs1;
                g_rs2   = s_op_rs2;
                g_rd    = s_op_rd;
                g_a_imm = s_op_aimm;
                g_b_imm = s_op_bimm;
                g_imm   = s_op_bimm ? s_dk : s_op_aimm ? s_ak : 16'h0000;
            end
            P_ST: begin
                if (s_eis) begin                         // EIS: LO -> R|1
                    g_kind = `UK_EIS; g_op = `EIS_LO; g_rd = s_erlo;
                end else begin
                    st(d_mb, d_mo, s_movst ? s_aloc : T1, s_byte);
                    g_setcc = s_movst;
                end
            end
            P_DPOST: begin
                if (s_eis) alu(PC, T1, 16'h0000);        // EIS: PC <- T1
                else       alu({1'b0, s_dr}, {1'b0, s_dr}, d_pvv);
            end
            P_JRET:  alu(T1, ZR, s_npc);
            P_JPUSH: st(SP, 16'hFFFE, s_jsrpc ? T1 : {1'b0, s_sr}, 1'b0);
            P_JSPD:  alu(SP, SP, 16'hFFFE);
            P_JSETR: alu({1'b0, s_sr}, ZR, s_npc);
            default: begin       // P_JUMP
                if (s_jea) alu(PC, T0, 16'h0000);
                else       alu(PC, d_mb, d_mo);
            end
        endcase
        endcase
    end

    // =======================================================================
    // Control
    // =======================================================================
    // Halt: halted (HALT or breakpoint, speculative) and dstop (debugger)
    reg  halted, dstop;
    // Separate causes: that of halted (1 HALT, 2 breakpoint), which may be
    // speculative and cleared by a flush, and the debugger's (0, or 3 step)
    reg  [1:0] hcause, dcause;
    assign stop_cause = halted ? hcause : dcause;
    reg  credit;                        // single step: one may start
    reg  skip;                          // do not check the breakpoint on the next one
    reg  s_bpk;                         // the instruction that just started is a breakpoint
    assign stop = halted | dstop;
    wire hold_go  = stop && !credit;    // halted: start nothing
    wire bpkill   = s_bpk;
    wire bp_match = (dbg_bp_en[0] && q_pc == dbg_bp0) || (dbg_bp_en[1] && q_pc == dbg_bp1);

    wire out_free = ~u_valid | u_ready;
    wire emit     = !flush && !trap_req && busy && out_free && !bpkill;
    wire sq_free  = !busy || (emit && last);    // SQ accepts another instruction

    // With an interrupt pending at sufficient priority, ID stops starting
    // instructions so that the pipeline drains; it then decides with the PSW
    // already exact (if the priority changed meanwhile, it simply continues).
    wire irq_want = irq_req && !hold_go && (irq_pri > psw_prio);
    wire irq_take = irq_want && !busy && !u_valid && !id_redirect && pipe_empty && !bpkill;
    wire can_go   = sq_free && !hold_go && !waiting && !irq_want && !id_redirect && !bpkill &&
                    q_valid[0] && (fetch_bad || q_valid[len - 2'd1]);
    wire start    = !flush && !trap_req && can_go;

    assign q_consume = (start && !fetch_bad) ? len : 2'd0;
    assign irq_ack   = !flush && !trap_req && irq_take;
    assign idle      = !busy && !u_valid;

    always @(posedge clk) begin
        if (rst) begin
            busy        <= 1'b0;
            rem         <= 16'd0;
            last        <= 1'b1;
            halted      <= 1'b0;
            dstop       <= 1'b0;
            credit      <= 1'b0;
            skip        <= 1'b0;
            s_bpk       <= 1'b0;
            hcause      <= 2'd1;
            dcause      <= 2'd0;
            waiting     <= 1'b0;
            u_valid     <= 1'b0;
            id_redirect <= 1'b0;
        end else if (flush || trap_req) begin
            s_bpk       <= 1'b0;
            u_valid     <= 1'b0;
            id_redirect <= 1'b0;
            busy        <= trap_req;
            rem         <= 16'h00FF;
            last        <= 1'b0;
            s_cls       <= C_TRAP;
            s_tvec      <= trap_vec;
            s_npc       <= trap_pc;
            s_pc        <= trap_ipc;
            // HALT/WAIT seen on a speculative path do not count
            halted      <= 1'b0;
            waiting     <= 1'b0;
        end else begin
            if (u_ready) u_valid <= 1'b0;
            id_redirect <= 1'b0;
            s_bpk       <= 1'b0;

            // ---- Breakpoint: cancel the instruction that just started and
            // request its address again (replaces the redirect it asked for)
            if (bpkill) begin
                busy           <= 1'b0;
                halted         <= 1'b1;
                waiting        <= 1'b0;
                hcause         <= 2'd2;
                id_redirect    <= 1'b1;
                id_redirect_pc <= s_pc;
            end

            // ---- SQ: emit the micro-op of the current phase
            if (emit) begin
                u_valid   <= 1'b1;
                u_kind    <= g_kind;
                u_op      <= g_op;
                u_byte    <= g_byte;
                u_rd      <= g_rd;
                u_rs1     <= g_rs1;
                u_rs2     <= g_rs2;
                u_a_imm   <= g_a_imm;
                u_b_imm   <= g_b_imm;
                u_imm     <= g_imm;
                u_setcc   <= g_setcc;
                u_last    <= last;
                u_next_pc <= s_npc;
                u_pc      <= s_pc;
                rem       <= rem_n;
                last      <= one_left(rem_n);
                if (last) busy <= 1'b0;
            end

            // ---- PD -> SQ: start an instruction (or an interrupt)
            if (irq_take) begin
                credit   <= 1'b0;
                skip     <= 1'b0;
                busy     <= 1'b1;
                rem      <= 16'h00FF;
                last     <= 1'b0;
                s_cls    <= C_TRAP;
                s_tvec   <= {7'd0, irq_vec, 2'b00};
                s_npc    <= q_pc;
                s_pc     <= q_pc;
                waiting  <= 1'b0;
            end else if (start) begin
                credit    <= 1'b0;
                skip      <= 1'b0;
                s_bpk     <= bp_match && !skip;
                busy      <= (pres != 16'd0);
                rem       <= pres;
                last      <= one_left(pres);
                s_cls     <= cls;
                s_one     <= is_ccop ? O_CCOP : is_spl ? O_SPL : O_RESET;
                s_sr      <= sr;
                s_dr      <= dr;
                s_ir      <= c_ir[10:0];
                s_b15     <= b15;
                s_pc      <= q_pc;
                s_npc     <= p_trap ? t_pc : next_pc;
                s_tvec    <= t_vec;
                s_ak      <= a_k;
                s_dk      <= d_k;
                s_arb     <= a_rb;
                s_drb     <= d_rb;
                s_aloc    <= a_loc;
                s_areg    <= a_reg;
                s_apv     <= a_pv;
                s_dpv     <= d_pv;
                s_apre    <= a_pre;
                s_dpre    <= d_pre;
                s_amat    <= a_mat;
                s_movld   <= mov_ld;
                s_movst   <= mov_st;
                s_byte    <= opbyte;
                s_jea     <= j_ea;
                s_jsrpc   <= jsr_pc;
                s_aluop   <= aluop;
                s_mtps    <= is_mtps;
                s_eis     <= is_eis;
                s_erhi    <= eis_rhi;
                s_erlo    <= eis_rlo;
                s_op_rs1  <= op_rs1;
                s_op_rs2  <= op_rs2;
                s_op_rd   <= op_rd;
                s_op_aimm <= op_aimm;
                s_op_bimm <= op_bimm;
                if (!p_trap) begin
                    id_redirect    <= rd_en;
                    id_redirect_pc <= d_k;
                    if (is_halt) begin halted <= 1'b1; hcause <= 2'd1; end
                    if (is_wait) waiting <= 1'b1;
                end
            end
        end

        // ---- Debugger commands (also during a flush)
        if (!rst) begin
            // (a speculative halt in progress, HALT or breakpoint, does not
            // count: it may be cleared by a flush and the request would be lost)
            if (dbg_halt && !dstop) begin
                dstop  <= 1'b1;
                dcause <= 2'd0;
            end
            // (a WAIT is over: as CONTINUE on a PDP-11 halted in a WAIT, the
            // CPU goes on with the next instruction, or with the PC the
            // debugger wrote; otherwise only an interrupt would end it)
            if (dbg_run) begin
                dstop   <= 1'b0;
                halted  <= 1'b0;
                waiting <= 1'b0;
                credit  <= 1'b0;
                skip    <= 1'b1;
            end else if (dbg_step) begin
                dstop      <= 1'b1;
                halted     <= 1'b0;
                waiting    <= 1'b0;
                credit     <= 1'b1;
                skip       <= 1'b1;
                dcause     <= 2'd3;
            end
        end
    end

`ifdef SIMULATION
    always @(posedge clk)
        if (!rst && q_valid[0] && len_dec != q_len)
            $display("FAIL: updp11_decode: q_len=%0d but the operand analysis gives %0d (instruction %o, t=%0t)",
                     q_len, len_dec, q_w0, $time);
`endif

endmodule
