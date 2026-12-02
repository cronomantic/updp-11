// updp11_psram_phy.v - The pins of a HyperBus PSRAM, for updp11_psram
//
// Two clocks from the same PLL: clk (the controller's, 63 MHz) and clk90 (the
// same, 90 degrees later). CK runs at clk and comes from clk90, so its edges
// fall in the middle of the bytes that leave on clk (centre aligned, as the
// PSRAM wants commands, addresses and write data). In every cycle n of clk the
// controller gives two bytes, A and B (the first and the second half of a CK
// cycle):
//
//   ck_en       CK runs in that cycle (CK = clk90 while enabled: high from a
//               quarter to three quarters of the cycle)
//   cs_n        CS# for the cycle
//   dq_a, dq_b  the two bytes on DQ, with dq_oe (DQ driven in the cycle)
//   rwds_a, _b  RWDS (the write mask: 0 = written), with rwds_oe
//
// What the controller sets at the rising edge n reaches the pins from n + 3 (the
// ODDR takes it at n + 1 and puts it out in cycle n + 3); CK the same, through
// a register on the falling edge of clk to cross to clk90 with room: CK rises
// at n + 3.25 and falls at n + 3.75, in the middle of A and of B. The inputs
// (DQ and RWDS) go through an IODELAY each (0 to 127 steps of about 25 ps, the same for all: dly_up and dly_tick move it one step, dly_set
// brings it back to 0) and an IDDR on clk: in cycle m, q_r (DQ) and rwds_r are
// what was on the pins at the rising edge m - 1, q_f and rwds_f at the falling
// edge m - 0.5.
//
// With GOWIN defined, the Gowin primitives (ODDR, IDDR, IODELAY, IOBUF; CK and
// CK# from an ODDR each, CK# inverted, not from a differential buffer: the
// placer put the ELVDS_OBUF of die 0 on package pins 85/86 instead of the
// PSRAM's own); without it, models with the timing of Gowin's prim_sim.v, for
// the simulations.

`timescale 1ns/1ps                      // (the IODELAY model's delay is in ns)

module updp11_psram_phy (
    input  wire       clk,
    input  wire       clk90,

    input  wire       ck_en,
    input  wire       cs_n,
    input  wire [7:0] dq_a,
    input  wire [7:0] dq_b,
    input  wire       dq_oe,
    input  wire       rwds_a,
    input  wire       rwds_b,
    input  wire       rwds_oe,
    output wire [7:0] q_r,
    output wire [7:0] q_f,
    output wire       rwds_r,
    output wire       rwds_f,
    input  wire       dly_set,          // 1: the delay goes to 0
    input  wire       dly_up,           // direction of the next step: 1 more delay
    input  wire       dly_tick,         // 1 for a cycle: one step (on its falling edge)

    output wire       psram_ck,
    output wire       psram_ck_n,
    output wire       psram_cs_n,
    inout  wire [7:0] psram_dq,
    inout  wire       psram_rwds
);

    // CK: ck_en through the falling edge of clk, then the ODDR on clk90
    reg ck_en_n = 1'b0;
    always @(negedge clk)
        ck_en_n <= ck_en;

    wire [7:0] dq_q, dq_oen, dq_in, dq_dl;
    wire       rw_q, rw_oen, rw_in, rw_dl;
    wire       ck_q1, ckn_q1, cs_q1;        // (q1: tristate outputs, unused)
    wire [8:0] df;                          // (IODELAY at a limit: unused)
    wire       sdtap = ~dly_set;            // 0: the static delay (0); 1: steps

`ifdef GOWIN
    ODDR #(.INIT(1'b0)) o_ck  (.Q0(psram_ck), .Q1(ck_q1), .D0(ck_en_n), .D1(1'b0), .TX(1'b0),
                               .CLK(clk90));
    ODDR #(.INIT(1'b1)) o_ckn (.Q0(psram_ck_n), .Q1(ckn_q1), .D0(~ck_en_n), .D1(1'b1), .TX(1'b0),
                               .CLK(clk90));
    ODDR #(.INIT(1'b1)) o_cs (.Q0(psram_cs_n), .Q1(cs_q1), .D0(cs_n), .D1(cs_n), .TX(1'b0), .CLK(clk));
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_dq
        ODDR    o (.Q0(dq_q[i]), .Q1(dq_oen[i]), .D0(dq_a[i]), .D1(dq_b[i]), .TX(~dq_oe), .CLK(clk));
        IOBUF   b (.O(dq_in[i]), .IO(psram_dq[i]), .I(dq_q[i]), .OEN(dq_oen[i]));
        IODELAY #(.C_STATIC_DLY(0)) d (.DI(dq_in[i]), .SDTAP(sdtap), .SETN(~dly_up), .VALUE(dly_tick),
                                       .DO(dq_dl[i]), .DF(df[i]));
        IDDR    n (.Q0(q_r[i]), .Q1(q_f[i]), .D(dq_dl[i]), .CLK(clk));
    end endgenerate
    ODDR    o_rw (.Q0(rw_q), .Q1(rw_oen), .D0(rwds_a), .D1(rwds_b), .TX(~rwds_oe), .CLK(clk));
    IOBUF   b_rw (.O(rw_in), .IO(psram_rwds), .I(rw_q), .OEN(rw_oen));
    IODELAY #(.C_STATIC_DLY(0)) d_rw (.DI(rw_in), .SDTAP(sdtap), .SETN(~dly_up), .VALUE(dly_tick),
                                      .DO(rw_dl), .DF(df[8]));
    IDDR    n_rw (.Q0(rwds_r), .Q1(rwds_f), .D(rw_dl), .CLK(clk));
`else
    updp11_psram_oddr #(.INIT(1'b0)) o_ck  (.clk(clk90), .d0(ck_en_n), .d1(1'b0), .tx(1'b0),
                                            .q0(psram_ck), .q1(ck_q1));
    updp11_psram_oddr #(.INIT(1'b1)) o_ckn (.clk(clk90), .d0(~ck_en_n), .d1(1'b1), .tx(1'b0),
                                            .q0(psram_ck_n), .q1(ckn_q1));
    updp11_psram_oddr #(.INIT(1'b1)) o_cs (.clk(clk), .d0(cs_n), .d1(cs_n), .tx(1'b0),
                                           .q0(psram_cs_n), .q1(cs_q1));
    reg [6:0] dly = 7'd0;                   // the IODELAYs' setting (all the same)
    always @(negedge dly_tick or negedge sdtap)
        if (!sdtap)
            dly <= 7'd0;
        else if (dly_up && dly != 7'd127)
            dly <= dly + 7'd1;
        else if (!dly_up && dly != 7'd0)
            dly <= dly - 7'd1;
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_dq
        updp11_psram_oddr #(.INIT(1'b0)) o (.clk(clk), .d0(dq_a[i]), .d1(dq_b[i]), .tx(~dq_oe),
                                            .q0(dq_q[i]), .q1(dq_oen[i]));
        assign psram_dq[i] = dq_oen[i] ? 1'bz : dq_q[i];
        assign dq_in[i] = psram_dq[i];
        assign #(0.025 * dly) dq_dl[i] = dq_in[i];
        updp11_psram_iddr n (.clk(clk), .d(dq_dl[i]), .q0(q_r[i]), .q1(q_f[i]));
    end endgenerate
    updp11_psram_oddr #(.INIT(1'b0)) o_rw (.clk(clk), .d0(rwds_a), .d1(rwds_b), .tx(~rwds_oe),
                                           .q0(rw_q), .q1(rw_oen));
    assign psram_rwds = rw_oen ? 1'bz : rw_q;
    assign rw_in = psram_rwds;
    assign #(0.025 * dly) rw_dl = rw_in;
    updp11_psram_iddr n_rw (.clk(clk), .d(rw_dl), .q0(rwds_r), .q1(rwds_f));
    assign df = 9'd0;
`endif

endmodule

`ifndef GOWIN
// The Gowin ODDR (prim_sim.v): d0 and d1 sampled at the rising edge n leave in
// the high and the low half of cycle n + 2; q1 (the tristate: 1 = off) is tx
// of n from n + 2
module updp11_psram_oddr #(parameter INIT = 1'b0) (
    input  wire clk,
    input  wire d0,
    input  wire d1,
    input  wire tx,
    output wire q0,
    output wire q1
);
    reg a0 = INIT, a1 = INIT, b0 = INIT, b1 = INIT, c0 = INIT, c1 = INIT;
    reg t0 = 1'b1, t1 = 1'b1, u0 = 1'b1, u1 = 1'b1;
    always @(posedge clk) begin
        a0 <= d0;
        a1 <= d1;
        b0 <= a0;
        b1 <= a1;
        c1 <= b1;
        t0 <= tx;
        t1 <= t0;
        u0 <= u1;
    end
    always @(negedge clk) begin
        c0 <= b0;
        u1 <= t1;
    end
    assign q0 = clk ? c0 : c1;
    assign q1 = u0;
endmodule

// The Gowin IDDR: in cycle m, q0 = the input at the rising edge m - 1, q1 =
// at the falling edge m - 0.5
module updp11_psram_iddr (
    input  wire clk,
    input  wire d,
    output reg  q0,
    output reg  q1
);
    reg r0, r1;
    always @(posedge clk) begin
        r0 <= d;
        q0 <= r0;
        q1 <= r1;
    end
    always @(negedge clk)
        r1 <= d;
endmodule
`endif
