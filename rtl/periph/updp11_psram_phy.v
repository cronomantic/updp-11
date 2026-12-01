// updp11_psram_phy.v - The pins of a HyperBus PSRAM, for updp11_psram
//
// One clock (clk, the system's) for everything: CK runs at half of it and
// the data changes on the falling edges of clk, so the CK edges (on the
// rising edges of clk) fall in the middle of each byte, as the PSRAM wants
// commands, addresses and write data. What the controller gives in cycle n
// reaches the pins three cycles later (the output registers of the I/O
// cells, as the ODDR has them):
//
//   ck      the CK level from n + 3 to n + 4 (CK# its complement)
//   cs_n    CS# from n + 3
//   dq_o    a byte on DQ from the falling edge n + 3.5 to n + 4.5
//   dq_oe   DQ driven from n + 3 to n + 4 (a byte needs it in n and n + 1)
//   rwds_oe RWDS driven low, the same way
//   dq_i, rwds_i  in cycle m: DQ and RWDS as they were at m - 0.5 (sampled
//           on the falling edge of clk: the middle of the byte the PSRAM gave
//           after the CK edge at m - 1)
//
// With GOWIN defined, the Gowin I/O primitives (ODDR, IDDR, IOBUF; CK and CK#
// as a pair through ELVDS_OBUF, as Gowin's own PSRAM controller has them);
// without it, models of them with the same timing (Gowin's prim_sim.v), for
// the simulations.

module updp11_psram_phy (
    input  wire       clk,

    input  wire       ck,
    input  wire       cs_n,
    input  wire [7:0] dq_o,
    input  wire       dq_oe,
    input  wire       rwds_oe,
    output wire [7:0] dq_i,
    output wire       rwds_i,

    output wire       psram_ck,
    output wire       psram_ck_n,
    output wire       psram_cs_n,
    inout  wire [7:0] psram_dq,
    inout  wire       psram_rwds
);

    // A byte goes out in the second half of cycle n (D1) and the first half of
    // n + 1 (D0): the ODDR's D0 is the byte of the cycle before
    reg  [7:0] dq_h = 8'd0;
    always @(posedge clk)
        dq_h <= dq_o;

    wire [7:0] dq_q, dq_oen, dq_in, dq_i0;
    wire       rw_q, rw_oen, rw_in, rw_i0;
    wire       ck_q, ck_q1, ckn_q1, cs_q1;      // (q1: tristate outputs, unused)

`ifdef GOWIN
    ODDR #(.INIT(1'b0)) o_ck  (.Q0(ck_q),       .Q1(ck_q1),  .D0(ck),   .D1(ck),   .TX(1'b0), .CLK(clk));
    ELVDS_OBUF          b_ck  (.I(ck_q), .O(psram_ck), .OB(psram_ck_n));
    ODDR #(.INIT(1'b1)) o_cs  (.Q0(psram_cs_n), .Q1(cs_q1),  .D0(cs_n), .D1(cs_n), .TX(1'b0), .CLK(clk));
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_dq
        ODDR  o (.Q0(dq_q[i]), .Q1(dq_oen[i]), .D0(dq_h[i]), .D1(dq_o[i]), .TX(~dq_oe), .CLK(clk));
        IOBUF b (.O(dq_in[i]), .IO(psram_dq[i]), .I(dq_q[i]), .OEN(dq_oen[i]));
        IDDR  n (.Q0(dq_i0[i]), .Q1(dq_i[i]), .D(dq_in[i]), .CLK(clk));
    end endgenerate
    ODDR  o_rw (.Q0(rw_q), .Q1(rw_oen), .D0(1'b0), .D1(1'b0), .TX(~rwds_oe), .CLK(clk));
    IOBUF b_rw (.O(rw_in), .IO(psram_rwds), .I(rw_q), .OEN(rw_oen));
    IDDR  n_rw (.Q0(rw_i0), .Q1(rwds_i), .D(rw_in), .CLK(clk));
`else
    updp11_psram_oddr #(.INIT(1'b0)) o_ck  (.clk(clk), .d0(ck),   .d1(ck),   .tx(1'b0), .q0(psram_ck),   .q1(ck_q1));
    updp11_psram_oddr #(.INIT(1'b1)) o_ckn (.clk(clk), .d0(~ck),  .d1(~ck),  .tx(1'b0), .q0(psram_ck_n), .q1(ckn_q1));
    updp11_psram_oddr #(.INIT(1'b1)) o_cs  (.clk(clk), .d0(cs_n), .d1(cs_n), .tx(1'b0), .q0(psram_cs_n), .q1(cs_q1));
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_dq
        updp11_psram_oddr #(.INIT(1'b0)) o (.clk(clk), .d0(dq_h[i]), .d1(dq_o[i]), .tx(~dq_oe),
                                            .q0(dq_q[i]), .q1(dq_oen[i]));
        assign psram_dq[i] = dq_oen[i] ? 1'bz : dq_q[i];
        assign dq_in[i] = psram_dq[i];
        updp11_psram_iddr n (.clk(clk), .d(dq_in[i]), .q0(dq_i0[i]), .q1(dq_i[i]));
    end endgenerate
    updp11_psram_oddr #(.INIT(1'b0)) o_rw (.clk(clk), .d0(1'b0), .d1(1'b0), .tx(~rwds_oe),
                                           .q0(rw_q), .q1(rw_oen));
    assign psram_rwds = rw_oen ? 1'bz : rw_q;
    assign rw_in = psram_rwds;
    updp11_psram_iddr n_rw (.clk(clk), .d(rw_in), .q0(rw_i0), .q1(rwds_i));
`endif

endmodule

`ifndef GOWIN
// The Gowin ODDR as its model has it: d0 and d1 of cycle n go out in the first
// and the second half of cycle n + 3; q1 (the tristate: 1 = off) is tx of n
// from n + 3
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

// The Gowin IDDR: in cycle m, q1 = the input at m - 0.5, q0 = at m - 1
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
