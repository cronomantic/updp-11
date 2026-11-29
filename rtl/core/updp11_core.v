// updp11_core.v - CPU uPDP-11: pipeline IF / ID / RR / EX / MEM / WB
//
// See docs/core.md. Harvard ports: ibus (instructions) and dbus (data), both
// Wishbone B4 pipelined masters. For a single port, use updp11_core_unified.
//
//   IF   updp11_fetch    prefetch queue
//   ID   updp11_decode   split into micro-ops; its output register (u_*)
//                        is the RR stage
//   RR   register file read + forwarding from WB, load-use hazard
//   EX   ALU, addresses, branches, mapped PSW, odd address, self-modifying
//        code
//   MEM  request on dbus (at most one response pending, in WB)
//   WB   dbus response, register and PSW write, bus error
//
// Forwarding: EX takes the values of M and W; RR takes those of W in the same
// cycle they are written. The PSW is forwarded just like a register.
// A load (or a load that sets flags) followed by its consumer inserts a
// bubble: the consumer waits in EX until the load moves from M to W.
//
// EIS (HAS_EIS): multicycle unit in EX (updp11_eis); the micro-op waits in EX
// until it finishes.
//
// To do: T bit, RESET_FROM_VECTOR, debug interface, double fault (fault
// inside a trap sequence).

`include "updp11_defs.vh"

module updp11_core #(
    parameter [15:0] RESET_PC     = 16'o000000,
    parameter [15:0] RESET_PSW    = 16'o000340,
    parameter        HAS_PSW_MMIO = 1,
    parameter [15:0] PSW_ADDR     = 16'o177776,
    // EIS (MUL, DIV, ASH, ASHC) and how it is implemented (see updp11_eis.v)
    parameter        HAS_EIS      = 1,
    parameter        EIS_MUL_HW   = 1,          // 1: FPGA multiplier; 0: iterative
    parameter        EIS_DIV_BITS = 1,          // quotient bits per cycle: 1 or 2
    parameter        EIS_SHIFT_BARREL = 0       // 1: single-cycle shift; 0: 1 bit/cycle
) (
    input  wire        clk,
    input  wire        rst,

    // ibus: instructions (Wishbone B4 pipelined, read only)
    output wire        ibus_cyc_o,
    output wire        ibus_stb_o,
    output wire [15:1] ibus_adr_o,
    input  wire [15:0] ibus_dat_i,
    input  wire        ibus_ack_i,
    input  wire        ibus_err_i,
    input  wire        ibus_stall_i,

    // dbus: data (Wishbone B4 pipelined)
    output wire        dbus_cyc_o,
    output wire        dbus_stb_o,
    output wire        dbus_we_o,
    output wire [15:1] dbus_adr_o,
    output wire [1:0]  dbus_sel_o,
    output wire [15:0] dbus_dat_o,
    input  wire [15:0] dbus_dat_i,
    input  wire        dbus_ack_i,
    input  wire        dbus_err_i,
    input  wire        dbus_stall_i,

    // Interrupts (request already arbitrated)
    input  wire        irq_req,
    input  wire [2:0]  irq_pri,
    input  wire [8:2]  irq_vec,
    output wire        irq_ack,

    // Status
    output wire        halted,          // halted (console mode): pipeline empty
    output wire        waiting,
    output wire        bus_init_o,      // one-cycle pulse: RESET instruction

    // Debug port (see docs/core.md, section 3.5). Without a debugger: all 0.
    input  wire        dbg_halt_i,      // pulse: halt
    input  wire        dbg_run_i,       // pulse: continue
    input  wire        dbg_step_i,      // pulse: execute one instruction and halt
    output wire [1:0]  dbg_cause_o,     // why it halted: 0 debugger, 1 HALT, 2 breakpoint, 3 step
    input  wire [1:0]  dbg_bp_en_i,     // PC breakpoints
    input  wire [15:0] dbg_bp0_i,
    input  wire [15:0] dbg_bp1_i,
    input  wire [3:0]  dbg_reg_i,       // 0-7 R0-R7 (7 = PC), 8 = PSW
    output reg  [15:0] dbg_rdat_o,      // register value (valid while halted)
    input  wire        dbg_we_i,        // write dbg_wdat_i to the register (halted only)
    input  wire [15:0] dbg_wdat_i
);

    localparam [3:0] PSWI = `REG_PSW, PCI = `REG_PC;

    function is_gpr;            // registers stored in the register file
        input [3:0] r;
        is_gpr = (r < 4'd12) && (r != PCI);
    endfunction

    function [15:0] sext8;
        input [7:0] v;
        sext8 = {{8{v[7]}}, v};
    endfunction

    // PSW with the MOV flags of a data value (N, Z, V=0, C unchanged)
    /* verilator lint_off UNUSEDSIGNAL */
    function [15:0] mov_cc;
        input [15:0] psw;
        input [15:0] d;
        input        bsz;
        mov_cc = {psw[15:4], bsz ? d[7] : d[15],
                  bsz ? (d[7:0] == 8'h00) : (d == 16'h0000), 1'b0, psw[0]};
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // (a + b)[15:lo] == c[15:lo]? without carry propagation: each bit checks
    // that the carry it needs to produce c is the one the previous bit would
    // produce if it also matched c; cin is the actual carry into bit lo.
    function sum_hi_eq;
        input [15:0] a, b, c;
        input [3:0]  lo;
        input        cin;
        integer i, l;
        reg ok, need, prod;
        begin
            ok = 1'b1;
            l  = {28'd0, lo};
            for (i = 1; i < 16; i = i + 1)
                if (i >= l) begin
                    need = a[i] ^ b[i] ^ c[i];
                    prod = (i == l) ? cin
                         : (a[i-1] & b[i-1]) | ((a[i-1] ^ b[i-1]) & ~c[i-1]);
                    ok = ok & (need == prod);
                end
            sum_hi_eq = ok;
        end
    endfunction

    // =======================================================================
    // Signals that cross stages
    // =======================================================================
    reg  [15:0] psw_q;                  // architectural PSW (written in WB)
    reg         booted;

    // Redirects and faults are decided in EX (or in WB, the bus error) and
    // applied the next cycle from registers (fl_*): that way neither the ALU
    // nor the bus reach the fetch unit and the decoder combinationally.
    wire        fault_w;                // bus error in WB (this cycle)
    reg         fl_q;                   // flush applied this cycle
    reg         fl_redir, fl_trap, fl_smc;
    reg  [15:0] fl_pc, fl_tpc, fl_tipc;
    wire        id_flush = fl_q;

    // =======================================================================
    // IF
    // =======================================================================
    wire        id_redirect;
    wire [15:0] id_redirect_pc;
    wire [2:0]  q_valid, q_err;
    wire [15:0] q_w0, q_w1, q_w2, q_pc;
    wire [1:0]  q_consume, q_len;

    // PC write from the debugger (halted only): redirects the fetch unit
    wire        dbg_pc_we     = dbg_we_i & halted & (dbg_reg_i == 4'd7);
    wire        f_redirect    = !booted | (fl_q & fl_redir) | (id_redirect & ~id_flush) | dbg_pc_we;
    wire [15:0] f_redirect_pc = !booted ? RESET_PC : (fl_q & fl_redir) ? fl_pc :
                                dbg_pc_we ? dbg_wdat_i : id_redirect_pc;

    // After a self-modifying-code flush, the fetch unit waits for the store to
    // reach memory (M and W empty) before reading again.
    reg         smc_hold;
    wire        smc_flush = fl_q & fl_smc;  // self-modifying-code flush

    updp11_fetch fetch (
        .clk(clk), .rst(rst),
        .redirect(f_redirect), .redirect_pc(f_redirect_pc), .hold(smc_hold | smc_flush),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2), .q_len(q_len),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .ibus_cyc_o(ibus_cyc_o), .ibus_stb_o(ibus_stb_o), .ibus_adr_o(ibus_adr_o),
        .ibus_dat_i(ibus_dat_i), .ibus_ack_i(ibus_ack_i), .ibus_err_i(ibus_err_i),
        .ibus_stall_i(ibus_stall_i)
    );

    // =======================================================================
    // ID and one-entry (skid) buffer towards RR
    // =======================================================================
    // The decoder sees a registered "ready" (buffer empty): that way an EX
    // stall does not reach the decoder or the fetch unit combinationally. If
    // EX does not accept the micro-op, it stays in the buffer. RR takes the
    // one in the buffer or the decoder's (u_*).
    wire        d_valid;
    wire [2:0]  d_kind;
    wire [4:0]  d_op;
    wire        d_byte, d_a_imm, d_b_imm, d_setcc, d_last;
    wire [3:0]  d_rd, d_rs1, d_rs2;
    wire [15:0] d_imm, d_next_pc, d_pc;
    wire        id_stop, id_idle;
    wire        pipe_empty;

    reg         sk_valid;
    reg  [2:0]  sk_kind;
    reg  [4:0]  sk_op;
    reg         sk_byte, sk_a_imm, sk_b_imm, sk_setcc, sk_last;
    reg  [3:0]  sk_rd, sk_rs1, sk_rs2;
    reg  [15:0] sk_imm, sk_next_pc, sk_pc;

    updp11_decode #(.HAS_EIS(HAS_EIS)) dec (
        .clk(clk), .rst(rst | !booted), .flush(id_flush),
        .q_valid(q_valid), .q_w0(q_w0), .q_w1(q_w1), .q_w2(q_w2), .q_len(q_len),
        .q_err(q_err), .q_pc(q_pc), .q_consume(q_consume),
        .id_redirect(id_redirect), .id_redirect_pc(id_redirect_pc),
        .trap_req(fl_q & fl_trap), .trap_vec(16'o000004), .trap_pc(fl_tpc),
        .trap_ipc(fl_tipc),
        .irq_req(irq_req), .irq_pri(irq_pri), .irq_vec(irq_vec), .irq_ack(irq_ack),
        .psw_prio(psw_q[7:5]), .pipe_empty(pipe_empty),
        .stop(id_stop), .waiting(waiting), .idle(id_idle),
        .dbg_halt(dbg_halt_i), .dbg_run(dbg_run_i), .dbg_step(dbg_step_i),
        .dbg_bp_en(dbg_bp_en_i), .dbg_bp0(dbg_bp0_i), .dbg_bp1(dbg_bp1_i),
        .stop_cause(dbg_cause_o),
        .u_valid(d_valid), .u_ready(~sk_valid), .u_kind(d_kind), .u_op(d_op),
        .u_byte(d_byte), .u_rd(d_rd), .u_rs1(d_rs1), .u_rs2(d_rs2),
        .u_a_imm(d_a_imm), .u_b_imm(d_b_imm), .u_imm(d_imm), .u_setcc(d_setcc),
        .u_last(d_last), .u_next_pc(d_next_pc), .u_pc(d_pc)
    );

    // Micro-op seen by RR
    wire        u_valid   = sk_valid | d_valid;
    wire        u_ready;
    wire [2:0]  u_kind    = sk_valid ? sk_kind    : d_kind;
    wire [4:0]  u_op      = sk_valid ? sk_op      : d_op;
    wire        u_byte    = sk_valid ? sk_byte    : d_byte;
    wire        u_a_imm   = sk_valid ? sk_a_imm   : d_a_imm;
    wire        u_b_imm   = sk_valid ? sk_b_imm   : d_b_imm;
    wire        u_setcc   = sk_valid ? sk_setcc   : d_setcc;
    wire        u_last    = sk_valid ? sk_last    : d_last;
    wire [3:0]  u_rd      = sk_valid ? sk_rd      : d_rd;
    wire [3:0]  u_rs1     = sk_valid ? sk_rs1     : d_rs1;
    wire [3:0]  u_rs2     = sk_valid ? sk_rs2     : d_rs2;
    wire [15:0] u_imm     = sk_valid ? sk_imm     : d_imm;
    wire [15:0] u_next_pc = sk_valid ? sk_next_pc : d_next_pc;
    wire [15:0] u_pc      = sk_valid ? sk_pc      : d_pc;

    always @(posedge clk) begin
        if (rst || id_flush)
            sk_valid <= 1'b0;
        else if (sk_valid) begin
            if (u_ready) sk_valid <= 1'b0;
        end else if (d_valid && !u_ready) begin
            sk_valid <= 1'b1;
            sk_kind <= d_kind; sk_op <= d_op; sk_byte <= d_byte; sk_a_imm <= d_a_imm;
            sk_b_imm <= d_b_imm; sk_setcc <= d_setcc; sk_last <= d_last; sk_rd <= d_rd;
            sk_rs1 <= d_rs1; sk_rs2 <= d_rs2; sk_imm <= d_imm; sk_next_pc <= d_next_pc;
            sk_pc <= d_pc;
        end
    end

    assign halted = id_stop & id_idle & pipe_empty & ~id_redirect;

    // =======================================================================
    // Stage registers X (EX input), M (MEM) and W (WB)
    // =======================================================================
    // X
    reg         x_valid;
    reg  [2:0]  x_kind;
    reg  [4:0]  x_op;
    reg         x_byte, x_a_imm, x_b_imm, x_setcc, x_last;
    reg  [3:0]  x_rd, x_rs1, x_rs2;
    reg  [15:0] x_imm, x_next_pc, x_pc;
    reg  [15:0] x_a, x_b, x_psw;        // values read in RR
    // Forwarding selection, decided in RR (see EX): each operand comes from
    // M (m_res), from W (w_res) or from the value read in RR (x_a / x_b, which
    // already hold the immediate or the PSW)
    reg         sa_m, sa_w, sa_x;
    reg         sb_m, sb_w, sb_x;
    reg         x_psw_op;               // some operand is the PSW
    reg  [4:0]  x_alu_op;               // ALU operation (ADD if not UK_ALU)
    reg         x_alu_byte;
    reg         x_cc_alu;               // ALU op that sets flags (and does not write the PSW)
    reg         x_eis_op;               // MUL, DIV, ASH or ASHC: waits for the EIS unit
    reg  [15:0] x_smc_k;                // imm - next_pc (self-modifying-code detection)
    reg         x_smc;                  // self-modifying store in this instruction

    // M
    reg         m_valid, m_ld, m_st, m_byte, m_gpr_we, m_psw_we, m_ld_psw, m_last, m_reset;
    reg  [3:0]  m_rd;
    reg  [15:0] m_res, m_sd, m_psw, m_pc, m_next_pc;

    // W
    reg         w_valid, w_ld, w_bus, w_byte, w_gpr_we, w_psw_we, w_ld_psw, w_reset;
    reg  [3:0]  w_rd;
    reg  [15:0] w_res, w_psw, w_next_pc;
    // Only for traces and debugging (testbench): PC and end of instruction in WB
    /* verilator lint_off UNUSEDSIGNAL */
    reg  [15:0] w_pc;
    reg         w_last_q;
    /* verilator lint_on UNUSEDSIGNAL */

    wire        m_fire;                 // M advances this cycle (defined in MEM)

    // EIS unit outputs (defined after EX)
    wire        eis_done;
    wire [15:0] eis_hi, eis_lo;
    wire [3:0]  eis_cc;

    assign pipe_empty = !sk_valid && !x_valid && !m_valid && !w_valid;

    // =======================================================================
    // WB
    // =======================================================================
    wire        w_wait   = w_valid & w_bus & ~dbus_ack_i & ~dbus_err_i;
    assign      fault_w  = w_valid & w_bus & dbus_err_i;
    wire        w_fire   = w_valid & (~w_bus | dbus_ack_i);
    wire        w_free   = ~w_valid | w_fire;           // W accepts a micro-op this cycle

    wire [7:0]  ld_b     = w_res[0] ? dbus_dat_i[15:8] : dbus_dat_i[7:0];
    wire [15:0] ld_val   = w_byte ? sext8(ld_b) : dbus_dat_i;
    wire [15:0] w_val    = w_ld ? ld_val : w_res;
    wire [15:0] w_psw_v  = !w_ld_psw ? w_psw :
                           (w_rd == PSWI) ? ld_val : mov_cc(psw_q, ld_val, w_byte);
    wire        w_psw_wr = w_psw_we | w_ld_psw;

    wire        wb_gpr   = w_fire & w_gpr_we;
    wire        wb_psw   = w_fire & w_psw_wr;

    // =======================================================================
    // RR
    // =======================================================================
    wire [15:0] rf_rd1, rf_rd2, dbg_rf;
    wire        dbg_gpr_we = dbg_we_i & halted & (dbg_reg_i < 4'd7);
    always @* begin
        if (dbg_reg_i < 4'd7)        dbg_rdat_o = dbg_rf;
        else if (dbg_reg_i == 4'd7)  dbg_rdat_o = q_pc;
        else                         dbg_rdat_o = psw_q;
    end
    updp11_regfile rf (
        .clk(clk),
        .ra1(u_rs1), .rd1(rf_rd1), .ra2(u_rs2), .rd2(rf_rd2),
        .ra3(dbg_reg_i), .rd3(dbg_rf),
        // While halted there are no WB writes: the write port is left to the debugger
        .we(wb_gpr | dbg_gpr_we), .wa(wb_gpr ? w_rd : dbg_reg_i), .wd(wb_gpr ? w_val : dbg_wdat_i)
    );

    wire [15:0] psw_rr = wb_psw ? w_psw_v : psw_q;

    // (Explicit logic, not functions: a function that reads signals that are
    // not arguments is not re-evaluated correctly in simulation.)
    reg  [15:0] rr_a, rr_b;
    always @* begin
        if (u_rs1 == PSWI)                  rr_a = psw_rr;
        else if (wb_gpr && w_rd == u_rs1)   rr_a = w_val;
        else                                rr_a = rf_rd1;
        if (u_rs2 == PSWI)                  rr_b = psw_rr;
        else if (wb_gpr && w_rd == u_rs2)   rr_b = w_val;
        else                                rr_b = rf_rd2;
    end


    // =======================================================================
    // EX
    // =======================================================================
    // Forwarding from M and W, only of values already registered: the data of
    // a load (in M, or arriving from the bus in W) is not forwarded to the
    // ALU; EX waits (ld_haz) and picks it up in its operand registers when WB
    // writes it.
    //
    // RR leaves in x_a / x_b the micro-op immediate (except the offset of an
    // ST, which goes separately in x_imm) or the PSW read. Where each operand
    // comes from is decided in RR, when the micro-op enters X (sa_*, sb_*):
    // the producer that was in X will be in M, and the one that was in M will
    // be in M or in W depending on whether it advanced. What was in W is
    // already forwarded by RR. If EX waits, the operands are refreshed (ref_*)
    // with whatever is in M and W at that time, and from the next cycle on
    // x_a and x_b are used. If the producer is a load, the selection does not
    // matter: EX waits.
    //
    // The PSW as an operand (MFPS, the trap sequence) is not forwarded: EX
    // waits until nothing left in M or W writes it (psw_haz).
    wire m_fwd = m_valid & ~m_ld;

    wire m_psw_fwd = m_valid && m_psw_we && !m_ld_psw;
    wire [15:0] psw_x   = m_psw_fwd ? m_psw : (w_valid && w_psw_we && !w_ld_psw) ? w_psw : x_psw;
    wire [15:0] psw_ref = m_psw_fwd ? m_psw : wb_psw ? w_psw_v : x_psw;

    reg  [15:0] ref_a, ref_b;           // operand refresh while EX waits
    always @* begin
        if (x_rs1 == PSWI)                             ref_a = psw_ref;
        else if (m_fwd && m_gpr_we && m_rd == x_rs1)   ref_a = m_res;
        else if (wb_gpr && w_rd == x_rs1)              ref_a = w_val;
        else                                           ref_a = x_a;
        if (x_rs2 == PSWI)                             ref_b = psw_ref;
        else if (m_fwd && m_gpr_we && m_rd == x_rs2)   ref_b = m_res;
        else if (wb_gpr && w_rd == x_rs2)              ref_b = w_val;
        else                                           ref_b = x_b;
    end

    // Mutually exclusive selections: one AND-OR per bit
    wire [15:0] ea = ({16{sa_m}} & m_res) | ({16{sa_w}} & w_res) | ({16{sa_x}} & x_a);
    wire [15:0] eb = ({16{sb_m}} & m_res) | ({16{sb_w}} & w_res) | ({16{sb_x}} & x_b);
    // LD, ST and BR have no immediate in A: their base (or the SOB register)
    // is ea. The data of an ST is eb (x_b does not hold its offset).
    wire [15:0] fa = ea;
    wire [15:0] fb = eb;

    wire        x_mem = (x_kind == `UK_LD) || (x_kind == `UK_ST);
    wire [15:0] alu_y;
    wire [3:0]  alu_cc_add, alu_cc_log;
    wire        alu_is_add;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [3:0]  alu_cc, alu_we;         // flags come out already merged per branch
    /* verilator lint_on UNUSEDSIGNAL */
    updp11_alu alu (
        .op(x_alu_op), .byte_op(x_alu_byte),
        .a(ea), .b(eb), .cc_in(psw_x[3:0]),
        .y(alu_y), .cc_out(alu_cc), .cc_we(alu_we),
        .is_add(alu_is_add), .cc_add(alu_cc_add), .cc_log(alu_cc_log)
    );
    // Flags of an adder operation: selected in the last multiplexer before
    // m_psw (they are the last to arrive)
    wire alu_late = x_cc_alu & alu_is_add;

    // LD/ST address with its own adder (base + offset), bypassing the ALU
    // multiplexers
    wire [15:0] addr    = fa + x_imm;
    // Comparisons on the address do not wait for the adder (sum_hi_eq)
    wire        mmio    = (HAS_PSW_MMIO != 0) && x_mem &&
                          sum_hi_eq(fa, x_imm, PSW_ADDR, 4'd1, fa[0] & x_imm[0]);
    wire        odd     = x_mem && !x_byte && (fa[0] ^ x_imm[0]);
    // Store into the area of the following instructions (possibly already
    // fetched): addr - x_next_pc = fa + x_smc_k < 32
    /* verilator lint_off UNUSEDSIGNAL */
    wire [5:0]  smc_lo  = {1'b0, fa[4:0]} + {1'b0, x_smc_k[4:0]};   // carry only
    /* verilator lint_on UNUSEDSIGNAL */
    wire        smc_now = (x_kind == `UK_ST) && !mmio &&
                          sum_hi_eq(fa, x_smc_k, 16'h0000, 4'd5, smc_lo[5]);

    // Branch condition
    wire pn = psw_x[3], pz = psw_x[2], pv = psw_x[1], pc_ = psw_x[0];
    reg  br_cond;
    always @* begin
        case (x_op[3:0])
            4'd0:  br_cond = (fa != 16'h0000);              // SOB
            4'd1:  br_cond = 1'b1;
            4'd2:  br_cond = !pz;
            4'd3:  br_cond = pz;
            4'd4:  br_cond = !(pn ^ pv);
            4'd5:  br_cond = pn ^ pv;
            4'd6:  br_cond = !(pz | (pn ^ pv));
            4'd7:  br_cond = pz | (pn ^ pv);
            4'd8:  br_cond = !pn;
            4'd9:  br_cond = pn;
            4'd10: br_cond = !(pc_ | pz);
            4'd11: br_cond = pc_ | pz;
            4'd12: br_cond = !pv;
            4'd13: br_cond = pv;
            4'd14: br_cond = !pc_;
            default: br_cond = pc_;
        endcase
    end

    // Mapped PSW read/write
    wire [15:0] mmio_rd = x_byte ? sext8(addr[0] ? psw_x[15:8] : psw_x[7:0]) : psw_x;
    // Write: first the MOV flags (if any) and then the data on top, as SIMH
    // does. Writing the high byte leaves the MOV flags in the low byte.
    wire [15:0] mmio_base = x_setcc ? mov_cc(psw_x, fb, x_byte) : psw_x;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [15:0] mmio_wr0 = x_byte ? (addr[0] ? {fb[7:0], mmio_base[7:0]} : {mmio_base[15:8], fb[7:0]}) : fb;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [15:0] mmio_wr = {mmio_wr0[15:5], psw_x[4], mmio_wr0[3:0]};   // the T bit is not written

    // EX result towards M
    reg         e_ld, e_st, e_gpr_we, e_psw_we, e_ld_psw, e_reset;
    reg  [15:0] e_res, e_psw;
    always @* begin
        e_ld = 1'b0; e_st = 1'b0; e_gpr_we = 1'b0; e_psw_we = 1'b0; e_ld_psw = 1'b0;
        e_reset = 1'b0; e_res = x_mem ? addr : alu_y; e_psw = psw_x;
        case (x_kind)
            `UK_ALU: begin
                e_gpr_we = is_gpr(x_rd);
                if (x_rd == PSWI)  begin e_psw_we = 1'b1; e_psw = alu_y; end
                else if (x_setcc)  begin e_psw_we = 1'b1; e_psw = {psw_x[15:4], alu_cc_log}; end
            end
            `UK_LD: begin
                e_gpr_we = is_gpr(x_rd);
                if (mmio) begin
                    e_res = mmio_rd;
                    if (x_rd == PSWI)  begin e_psw_we = 1'b1; e_psw = mmio_rd; end
                    else if (x_setcc)  begin e_psw_we = 1'b1; e_psw = mov_cc(psw_x, mmio_rd, x_byte); end
                end else begin
                    e_ld = 1'b1;
                    e_ld_psw = x_setcc || x_rd == PSWI;
                end
            end
            `UK_ST: begin
                if (mmio) begin e_psw_we = 1'b1; e_psw = mmio_wr; end
                else begin
                    e_st = 1'b1;
                    if (x_setcc) begin e_psw_we = 1'b1; e_psw = mov_cc(psw_x, fb, x_byte); end
                end
            end
            `UK_SYS: begin
                case (x_op)
                    `SYS_MTPS: begin e_psw_we = 1'b1; e_psw = {psw_x[15:8], ea[7:5], psw_x[4], ea[3:0]}; end
                    `SYS_SPL:  begin e_psw_we = 1'b1; e_psw = {psw_x[15:8], x_imm[2:0], psw_x[4:0]}; end
                    default:   e_reset = 1'b1;
                endcase
            end
            `UK_EIS: begin
                e_gpr_we = is_gpr(x_rd);
                e_res    = (x_op == `EIS_LO) ? eis_lo : eis_hi;
                if (x_setcc) begin e_psw_we = 1'b1; e_psw = {psw_x[15:4], eis_cc}; end
            end
            default: ;          // BR: writes nothing
        endcase
    end

    // Load-use hazard: the EX micro-op needs the result (or the flags) of a
    // load that is in M or in W. It waits until WB writes it.
    wire x_use1    = !x_a_imm && (x_rs1 != `REG_ZERO);
    wire x_use2    = (!x_b_imm || x_kind == `UK_ST) && (x_rs2 != `REG_ZERO);
    // (An LD/ST may go to the mapped PSW: it counts as a use of the PSW
    // without looking at the address, so that the wait does not depend on
    // the ALU.)
    wire x_use_psw = x_setcc || x_kind == `UK_BR || x_kind == `UK_SYS ||
                     (x_mem && HAS_PSW_MMIO != 0) || x_rs1 == PSWI || x_rs2 == PSWI;
    wire ld_haz    = (m_valid && m_ld &&
                      ((x_use1 && m_gpr_we && m_rd == x_rs1) ||
                       (x_use2 && m_gpr_we && m_rd == x_rs2) ||
                       (x_use_psw && m_ld_psw))) ||
                     (w_valid && w_ld &&
                      ((x_use1 && w_gpr_we && w_rd == x_rs1) ||
                       (x_use2 && w_gpr_we && w_rd == x_rs2) ||
                       (x_use_psw && w_ld_psw)));

    // EX control: waits if M does not advance, on load-use, or if W is waiting
    // for a dbus response (its values cannot be forwarded yet)
    wire m_free     = ~m_valid | m_fire;
    wire psw_haz    = x_psw_op && ((m_valid && (m_psw_we || m_ld_psw)) ||
                                   (w_valid && (w_psw_we || w_ld_psw)));
    // EIS: the MUL, DIV, ASH or ASHC micro-op starts the unit as soon as its
    // operands are valid and waits in EX until it finishes
    wire x_eis_run  = x_valid && x_eis_op;          // (decoded in RR)
    reg  eis_go;                        // the unit is working for the EX micro-op
    wire eis_start  = x_eis_run && !eis_go && !ld_haz && !psw_haz;
    wire eis_wait   = x_eis_run && !(eis_go && eis_done);
    wire x_hold     = x_valid & (~m_free | ld_haz | psw_haz | w_wait | eis_wait);
    wire x_fire     = x_valid & ~x_hold & ~fault_w;

    wire fault_x    = x_fire & odd;
    wire x_pass     = x_fire & ~odd;                    // moves to M

    wire br_taken   = br_cond;
    wire br_redir   = (x_kind == `UK_BR) && (br_taken != x_op[4]);
    wire pc_write   = (x_kind == `UK_ALU) && (x_rd == PCI);
    wire smc_redir  = x_last && (x_smc || smc_now);
    wire ex_redir   = x_pass & (pc_write | br_redir | smc_redir);
    wire ex_req     = ex_redir | fault_x;               // EX requests a flush (next cycle)

    // RR -> EX. If EX requests a flush, whatever would enter X is not needed.
    wire x_free  = ~x_valid | x_fire;
    assign u_ready = x_free & ~fault_w;

    // Forwarding selection for the micro-op entering X this cycle.
    // B is a register unless immediate; the data of an ST always is.
    wire u_b_val  = !u_b_imm || (u_kind == `UK_ST);
    wire x_wr_gpr = x_valid && (x_kind == `UK_ALU || x_kind == `UK_LD || x_kind == `UK_EIS) &&
                    is_gpr(x_rd);
    wire a_fx = x_wr_gpr && (x_rd == u_rs1);                // will be in M
    wire a_fm = !a_fx && m_valid && m_gpr_we && (m_rd == u_rs1);
    wire b_fx = x_wr_gpr && (x_rd == u_rs2);
    wire b_fm = !b_fx && m_valid && m_gpr_we && (m_rd == u_rs2);
    // The producer in M moves to W if M advances this cycle
    wire a_m  = a_fx || (a_fm && !m_fire);
    wire a_w  = a_fm && m_fire;
    wire b_m  = b_fx || (b_fm && !m_fire);
    wire b_w  = b_fm && m_fire;

    // =======================================================================
    // EIS unit
    // =======================================================================
    generate
        if (HAS_EIS != 0) begin : g_eis
            updp11_eis #(
                .MUL_HW(EIS_MUL_HW), .DIV_BITS(EIS_DIV_BITS), .SHIFT_BARREL(EIS_SHIFT_BARREL)
            ) eis (
                .clk(clk), .rst(rst), .abort(fault_w),
                .ldp(x_fire && x_kind == `UK_EIS && x_op == `EIS_LDP), .ldp_hi(ea), .ldp_lo(eb),
                .start(eis_start), .op(x_op[1:0]), .a(ea), .b(eb),
                .done(eis_done), .res_hi(eis_hi), .res_lo(eis_lo), .cc(eis_cc)
            );
        end else begin : g_no_eis
            assign eis_done = 1'b0;
            assign eis_hi   = 16'h0000;
            assign eis_lo   = 16'h0000;
            assign eis_cc   = 4'h0;
        end
    endgenerate

    // =======================================================================
    // MEM
    // =======================================================================
    wire   m_bus  = m_ld | m_st;
    // W free and no error pending: the next request can be issued
    wire   w_ok   = ~w_valid | (w_fire & ~dbus_err_i);
    assign dbus_stb_o = m_valid & m_bus & w_ok;
    assign m_fire = m_valid & w_ok & (~m_bus | ~dbus_stall_i);

    // cyc depends only on registers (not on ack): that way there is no
    // combinational loop with an arbiter that filters responses by cyc
    assign dbus_cyc_o = (m_valid & m_bus) | (w_valid & w_bus);
    assign dbus_we_o  = m_st;
    assign dbus_adr_o = m_res[15:1];
    assign dbus_sel_o = !m_byte ? 2'b11 : m_res[0] ? 2'b10 : 2'b01;
    assign dbus_dat_o = m_byte ? {m_sd[7:0], m_sd[7:0]} : m_sd;

    assign bus_init_o = w_fire & w_reset;

    // =======================================================================
    // Registers
    // =======================================================================
    always @(posedge clk) begin
        if (rst) begin
            booted  <= 1'b0;
            psw_q   <= RESET_PSW;
            smc_hold <= 1'b0;
            fl_q    <= 1'b0;
            x_valid <= 1'b0;
            x_smc   <= 1'b0;
            eis_go  <= 1'b0;
            m_valid <= 1'b0;
            w_valid <= 1'b0;
        end else begin
            booted <= 1'b1;

            // ---- Registered flush: the bus error (older) first
            fl_q <= fault_w | ex_req;
            if (fault_w) begin
                fl_redir <= 1'b0; fl_trap <= 1'b1; fl_smc <= 1'b0;
                fl_tpc <= w_next_pc; fl_tipc <= w_pc;
            end else begin
                fl_redir <= ex_redir;
                fl_trap  <= fault_x;
                fl_smc   <= ex_redir & smc_redir & ~pc_write & ~br_redir;
                fl_pc    <= pc_write ? alu_y : br_redir ? (br_taken ? eb : x_next_pc) : x_next_pc;
                fl_tpc   <= x_next_pc; fl_tipc <= x_pc;
            end

            // Fetch wait after a self-modifying-code flush
            if (smc_flush)                    smc_hold <= 1'b1;
            else if (!m_valid && !w_valid)    smc_hold <= 1'b0;

            // ---- WB
            if (wb_psw) psw_q <= w_psw_v;
            else if (dbg_we_i && halted && dbg_reg_i == 4'd8) psw_q <= dbg_wdat_i;

            // ---- W <- M
            if (fault_w)       w_valid <= 1'b0;
            else if (w_free) begin
                w_valid <= m_fire;
                if (m_fire) begin
                    w_ld <= m_ld;  w_bus <= m_bus; w_byte <= m_byte; w_rd <= m_rd;
                    w_gpr_we <= m_gpr_we; w_psw_we <= m_psw_we; w_ld_psw <= m_ld_psw;
                    w_res <= m_res; w_psw <= m_psw; w_last_q <= m_last; w_pc <= m_pc;
                    w_next_pc <= m_next_pc; w_reset <= m_reset;
                end
            end

            // ---- M <- X
            if (fault_w)       m_valid <= 1'b0;
            else if (m_free) begin
                m_valid <= x_pass;
                if (x_pass) begin
                    m_ld <= e_ld; m_st <= e_st; m_byte <= x_byte; m_rd <= x_rd;
                    m_gpr_we <= e_gpr_we; m_psw_we <= e_psw_we; m_ld_psw <= e_ld_psw;
                    m_res <= e_res; m_sd <= fb; m_last <= x_last;
                    m_psw <= alu_late ? {psw_x[15:4], alu_cc_add} : e_psw;
                    m_pc <= x_pc; m_next_pc <= x_next_pc; m_reset <= e_reset;
                end
            end

            // ---- EIS unit: works for the EX micro-op until it leaves
            if (fault_w || x_fire) eis_go <= 1'b0;
            else if (eis_start)    eis_go <= 1'b1;

            // ---- X <- RR: valid bit (faults cancel the micro-op)
            if (fault_w || fault_x) begin
                x_valid <= 1'b0;
                x_smc   <= 1'b0;
            end else if (!x_hold) begin
                if (x_fire) x_smc <= (x_smc | smc_now) & ~x_last;
                x_valid <= u_valid & u_ready & ~id_flush & ~ex_req;
            end
            // X data: loading it does not depend on the faults (which come
            // from the computed address); if the micro-op is cancelled, the
            // data is simply unused
            if (x_hold) begin
                // Refresh operands: producers keep advancing (and the data of
                // a load that WB writes now comes in here)
                x_a   <= ref_a;
                x_b   <= ref_b;
                x_psw <= psw_ref;
                // From now on, the refreshed values
                sa_m <= 1'b0; sa_w <= 1'b0; sa_x <= 1'b1;
                sb_m <= 1'b0; sb_w <= 1'b0; sb_x <= 1'b1;
            end else if (u_valid && u_ready) begin
                // (an immediate or the PSW carry rs = ZR or PSW: they never
                // match a producer in M and stay in x_a / x_b)
                sa_m   <= a_m;
                sa_w   <= a_w;
                sa_x   <= ~a_m & ~a_w;
                sb_m   <= u_b_val & b_m;
                sb_w   <= u_b_val & b_w;
                sb_x   <= ~(u_b_val & (b_m | b_w));
                x_psw_op <= (~u_a_imm & (u_rs1 == PSWI)) | (u_b_val & (u_rs2 == PSWI));
                x_alu_op   <= (u_kind == `UK_ALU) ? u_op : `ALU_ADD;
                x_alu_byte <= (u_kind == `UK_ALU) ? u_byte : 1'b0;
                x_eis_op   <= (u_kind == `UK_EIS) && (u_op[4:2] == 3'd0) && (HAS_EIS != 0);
                x_cc_alu   <= (u_kind == `UK_ALU) && (u_rd != PSWI) && u_setcc;
                x_smc_k    <= u_imm - u_next_pc;
                x_kind <= u_kind; x_op <= u_op; x_byte <= u_byte; x_rd <= u_rd;
                x_rs1 <= u_rs1; x_rs2 <= u_rs2; x_a_imm <= u_a_imm; x_b_imm <= u_b_imm;
                x_imm <= u_imm; x_setcc <= u_setcc; x_last <= u_last;
                x_next_pc <= u_next_pc; x_pc <= u_pc;
                x_a <= u_a_imm ? u_imm : rr_a;
                x_b <= u_b_val ? rr_b : u_imm;
                x_psw <= psw_rr;
            end
        end
    end

endmodule
