// updp11_ddr3_phy.v - The pins of a x16 DDR3 at a 1:4 ratio, with Gowin's
// memory IO primitives (GW2A): the Tang Primer 20K's DDR3
//
// pclk is a quarter of fclk (the memory clock, 405 MHz), in phase with it (the
// same rPLL). Each pclk cycle carries four memory clocks:
//   - commands: four slots (cmd_*[4k +: ...] is slot k, slot 0 first), each one
//     memory clock long, through OSER8 (each bit twice); CK comes from an OSER8
//     too (0, 1, 0, 1...), so a command is centred on its CK rising edge;
//   - write data: eight beats of 16 bits (wd[16k +: 16] is beat k, beat 0 first)
//     and their byte masks (wm[2k +: 2], 1 = keep), through OSER8_MEM on each
//     lane's DQSW270 (90 degrees after its DQS: the edges centred in DQ's eye);
//     dq_oe[4L + k] drives lane L's DQ during memory clock k (the controller
//     moves each lane's DQ by whole beats against its DQS: see updp11_ddr3);
//     DQS from an OSER8_MEM on DQSW0,
//     its eight half clocks in dqs_d, driven while dqs_oe[k];
//   - read data: each DQ through an IDES8_MEM on its lane's DQSR90 (DQS, gated
//     and shifted by 90 degrees), eight beats in rd (as wd); the read gate is
//     READ (rd_gate[4L +: 4] for lane L, one bit per memory clock) with RCLKSEL
//     (rclksel[3L +: 3]), and RBURST (rburst[L]) says a whole burst came in;
//   - write leveling: WSTEP (wstep[8L +: 8]) moves DQS and DQ of lane L together.
// The DLL gives the 90 degrees (DLLSTEP) to both DQS blocks. HOLD (hold[L])
// resets a lane's FIFO pointers. rst resets the IO logic; lane_rst only the
// lanes' (DQS, DQ, DM: not the commands' nor CK's, so CKE stays as it is): the
// controller applies each new read gate phase (RCLKSEL) and WSTEP with the
// lanes in reset, as these move the clocks the lanes' counters run on (on the
// fly, they may skip or gain a clock). Both from pclk registers, as in Gowin's
// design (fabric flip-flops on fclk, 405 MHz, are past their pulse width).
//
// Lane 0: DQ7-0, DM0, DQS0; lane 1: DQ15-8, DM1, DQS1. Every primitive is
// Gowin's: the simulation uses its models (simlib/gw2a/prim_sim.v).

module updp11_ddr3_phy #(
    parameter DLL_FAST = 0                  // 1: the DLL's fast lock (2100 clocks, not 33600)
) (
    input  wire         pclk,
    input  wire         fclk,
    input  wire         dll_rst,            // the DLL's reset
    input  wire         rst,                // (pclk) the IO logic's reset (until the DLL locks)
    input  wire         lane_rst,           // (pclk) the lanes' IO logic's reset

    // commands, 4 slots
    input  wire [3:0]   cmd_cs_n,
    input  wire [3:0]   cmd_ras_n,
    input  wire [3:0]   cmd_cas_n,
    input  wire [3:0]   cmd_we_n,
    input  wire [55:0]  cmd_a,              // 4 x 14
    input  wire [11:0]  cmd_ba,             // 4 x 3
    input  wire         cke,
    input  wire         odt,
    input  wire         reset_n,

    // write
    input  wire [127:0] wd,
    input  wire [15:0]  wm,                 // 1: keep the byte (DM high)
    input  wire [7:0]   dq_oe,              // 4 bits per lane
    input  wire [7:0]   dqs_d,
    input  wire [3:0]   dqs_oe,

    // read
    output wire [127:0] rd,
    input  wire [7:0]   rd_gate,            // READ, 4 bits per lane
    input  wire [5:0]   rclksel,
    input  wire [15:0]  wstep,
    input  wire [1:0]   hold,
    output wire [1:0]   rburst,
    output wire [1:0]   rvalid,
    output wire         dll_lock,
    output wire [7:0]   dll_step,

    // the DDR3
    output wire         ddr_ck,
    output wire         ddr_ck_n,
    output wire         ddr_cke,
    output wire         ddr_cs_n,
    output wire         ddr_ras_n,
    output wire         ddr_cas_n,
    output wire         ddr_we_n,
    output wire [13:0]  ddr_a,
    output wire [2:0]   ddr_ba,
    output wire         ddr_odt,
    output wire         ddr_reset_n,
    output wire [1:0]   ddr_dm,
    inout  wire [15:0]  ddr_dq,
    inout  wire [1:0]   ddr_dqs,
    inout  wire [1:0]   ddr_dqs_n
);

    // ---- The DLL: the 90 degrees of the DQS blocks
    wire [7:0] step;
    DLL #(.SCAL_EN("true"), .CODESCAL("101"), .DIV_SEL(DLL_FAST ? 1'b1 : 1'b0)) dll (
        .CLKIN(fclk), .STOP(1'b0), .RESET(dll_rst), .UPDNCNTL(1'b0), .STEP(step), .LOCK(dll_lock)
    );
    assign dll_step = step;

    // ---- The IO logic's resets
    reg ln_r = 1'b1;
    always @(posedge pclk) ln_r <= rst | lane_rst;
    wire io_rst = rst;
    wire ln_rst = ln_r;

    // ---- Commands and CK: OSER8, each slot twice (D0 = D1 = slot 0...)
    function [7:0] twice(input [3:0] s);
        twice = {s[3], s[3], s[2], s[2], s[1], s[1], s[0], s[0]};
    endfunction

    wire ck_q;
    OSER8 #(.HWL("false"), .TXCLK_POL(1'b0)) o_ck (
        .Q0(ck_q), .Q1(), .D0(1'b0), .D1(1'b1), .D2(1'b0), .D3(1'b1), .D4(1'b0), .D5(1'b1),
        .D6(1'b0), .D7(1'b1), .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
        .PCLK(pclk), .FCLK(fclk), .RESET(io_rst)
    );
    ELVDS_OBUF b_ck (.I(ck_q), .O(ddr_ck), .OB(ddr_ck_n));

    // the command pins: 0 cs_n, 1 ras_n, 2 cas_n, 3 we_n, 4-17 A, 18-20 BA, 21 cke, 22 odt
    wire [22:0] pin_q;
    genvar g, b;
    generate for (g = 0; g < 23; g = g + 1) begin : c
        wire [3:0] s = (g == 0) ? cmd_cs_n : (g == 1) ? cmd_ras_n : (g == 2) ? cmd_cas_n :
                       (g == 3) ? cmd_we_n :
                       (g < 18) ? {cmd_a[42 + g - 4], cmd_a[28 + g - 4], cmd_a[14 + g - 4], cmd_a[g - 4]} :
                       (g < 21) ? {cmd_ba[9 + g - 18], cmd_ba[6 + g - 18], cmd_ba[3 + g - 18], cmd_ba[g - 18]} :
                       (g == 21) ? {4{cke}} : {4{odt}};
        wire [7:0] d = twice(s);
        OSER8 #(.HWL("false"), .TXCLK_POL(1'b0)) o (
            .Q0(pin_q[g]), .Q1(), .D0(d[0]), .D1(d[1]), .D2(d[2]), .D3(d[3]), .D4(d[4]), .D5(d[5]),
            .D6(d[6]), .D7(d[7]), .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
            .PCLK(pclk), .FCLK(fclk), .RESET(io_rst)
        );
    end endgenerate
    assign ddr_cs_n  = pin_q[0];
    assign ddr_ras_n = pin_q[1];
    assign ddr_cas_n = pin_q[2];
    assign ddr_we_n  = pin_q[3];
    assign ddr_a     = pin_q[17:4];
    assign ddr_ba    = pin_q[20:18];
    assign ddr_cke   = pin_q[21];
    assign ddr_odt   = pin_q[22];
    reg rn = 1'b0;
    always @(posedge pclk) rn <= reset_n;
    assign ddr_reset_n = rn;

    // ---- The two lanes
    generate for (g = 0; g < 2; g = g + 1) begin : l
        wire dqsr90, dqsw0, dqsw270;
        wire [2:0] rpoint, wpoint;
        wire dqs_in, dqs_q, dqs_t;

        DQS #(.FIFO_MODE_SEL(1'b0), .RD_PNTR(3'b000), .DQS_MODE("X4"), .HWL("false"),
              .GSREN("false")) dqs (
            .DQSIN(dqs_in), .PCLK(pclk), .FCLK(fclk), .RESET(ln_rst),
            .READ(rd_gate[4 * g +: 4]), .RCLKSEL(rclksel[3 * g +: 3]), .DLLSTEP(step),
            .WSTEP(wstep[8 * g +: 8]), .RLOADN(1'b0), .RMOVE(1'b0), .RDIR(1'b0),
            .WLOADN(1'b0), .WMOVE(1'b0), .WDIR(1'b0), .HOLD(hold[g]),
            .DQSR90(dqsr90), .DQSW0(dqsw0), .DQSW270(dqsw270), .RPOINT(rpoint), .WPOINT(wpoint),
            .RVALID(rvalid[g]), .RBURST(rburst[g]), .RFLAG(), .WFLAG()
        );

        // DQS out: its eight half clocks, on DQSW0
        OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW"), .TXCLK_POL(1'b0)) o_dqs (
            .Q0(dqs_q), .Q1(dqs_t), .D0(dqs_d[0]), .D1(dqs_d[1]), .D2(dqs_d[2]), .D3(dqs_d[3]),
            .D4(dqs_d[4]), .D5(dqs_d[5]), .D6(dqs_d[6]), .D7(dqs_d[7]),
            .TX0(~dqs_oe[0]), .TX1(~dqs_oe[1]), .TX2(~dqs_oe[2]), .TX3(~dqs_oe[3]),
            .PCLK(pclk), .FCLK(fclk), .TCLK(dqsw0), .RESET(ln_rst)
        );
        // DQS's buffer: inferred from a plain inout (the .cst's SSTL15D pair makes it
        // differential, as in nand2mario's controller; an ELVDS_IOBUF here reads DQS
        // wrong on the board). ddr_dqs_n is for the simulations' DDR3 model only.
        assign ddr_dqs[g]   = dqs_t ? 1'bz : dqs_q;
        assign ddr_dqs_n[g] = dqs_t ? 1'bz : ~dqs_q;
        assign dqs_in       = ddr_dqs[g];

        // DM: on DQSW270, always driven
        wire dm_q;
        OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW270"), .TXCLK_POL(1'b0)) o_dm (
            .Q0(dm_q), .Q1(), .D0(wm[2 * 0 + g]), .D1(wm[2 * 1 + g]), .D2(wm[2 * 2 + g]),
            .D3(wm[2 * 3 + g]), .D4(wm[2 * 4 + g]), .D5(wm[2 * 5 + g]), .D6(wm[2 * 6 + g]),
            .D7(wm[2 * 7 + g]), .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
            .PCLK(pclk), .FCLK(fclk), .TCLK(dqsw270), .RESET(ln_rst)
        );
        OBUF b_dm (.I(dm_q), .O(ddr_dm[g]));

        // DQ: out on DQSW270, in through IDES8_MEM on DQSR90
        for (b = 0; b < 8; b = b + 1) begin : q
            localparam integer n = 8 * g + b;
            wire dq_q, dq_t, dq_in;
            OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW270"), .TXCLK_POL(1'b0)) o (
                .Q0(dq_q), .Q1(dq_t), .D0(wd[n]), .D1(wd[16 + n]), .D2(wd[32 + n]),
                .D3(wd[48 + n]), .D4(wd[64 + n]), .D5(wd[80 + n]), .D6(wd[96 + n]),
                .D7(wd[112 + n]), .TX0(~dq_oe[4 * g]), .TX1(~dq_oe[4 * g + 1]),
                .TX2(~dq_oe[4 * g + 2]), .TX3(~dq_oe[4 * g + 3]), .PCLK(pclk), .FCLK(fclk),
                .TCLK(dqsw270), .RESET(ln_rst)
            );
            IOBUF b_dq (.O(dq_in), .IO(ddr_dq[n]), .I(dq_q), .OEN(dq_t));
            IDES8_MEM i (
                .Q0(rd[n]), .Q1(rd[16 + n]), .Q2(rd[32 + n]), .Q3(rd[48 + n]), .Q4(rd[64 + n]),
                .Q5(rd[80 + n]), .Q6(rd[96 + n]), .Q7(rd[112 + n]), .D(dq_in), .ICLK(dqsr90),
                .FCLK(fclk), .PCLK(pclk), .WADDR(wpoint), .RADDR(rpoint), .CALIB(1'b0),
                .RESET(ln_rst)
            );
        end
    end endgenerate

endmodule
