// ddr3_gw2a_phy.v - The pins of a DDR3 SDRAM at a 1:4 clock ratio, with the memory IO
// primitives of Gowin's GW2A FPGAs (GW2A-18, GW2AR-18, GW2A-55)
//
// Part of the generic DDR3 controller of rtl/ddr3 (see README.md there). Everything here
// is one of Gowin's primitives or a register on pclk; ddr3_ctrl drives it.
//
// Clocks: fclk is the memory clock (CK), pclk a quarter of it, in phase with it (both
// from the same PLL: fclk from CLKOUT, pclk from CLKOUTD). Each pclk cycle carries four
// memory clocks ("slots", slot 0 first) and eight beats of data (beat 0 first).
//
//   - Commands and addresses: an OSER8 per pin, each slot's bit twice; CK an OSER8 with
//     0, 1, 0, 1... so a command is centred on CK's rising edge. All of them through an
//     IODELAY of CMD_DLY taps (CK and the commands alike: they keep their timing, and CK
//     comes later than the lanes' DQS for write leveling to find, as in Gowin's own PHY).
//   - Per byte lane (L): a DQS block, DQS out through an OSER8_MEM on its DQSW0, DQ and
//     DM out through OSER8_MEM on its DQSW270 (90 degrees later: DQS's edges in the
//     middle of DQ's eye), DQ in through an IODELAY of DQ_DLY taps into an IDES8_MEM on
//     DQSR90 (DQS, gated by the read gate, 90 degrees later).
//       wd[DW*k +: DW]   beat k of the eight to write (all lanes), wm[LN*k + L] its byte
//                        mask (1: the DDR3 keeps that byte: DM high), dq_oe[4*L + c]
//                        drives lane L's DQ and DM during memory clock c;
//       dqs_d[8*L + h]   lane L's DQS during half clock h, driven while dqs_oe[4*L + c];
//       rd[DW*k +: DW]   beat k read (the IDES8_MEM's Q0..Q7);
//       gate[4*L + c]    the DQS block's READ (the read gate, one bit per memory clock),
//       rclksel[3*L +: 3], wstep[8*L +: 8]: its RCLKSEL and WSTEP;
//       hold             all DQS blocks' HOLD (resets their FIFO pointers, and stops the
//                        DQSW clocks for four memory clocks: only with no data moving);
//       lane_rst[L]      resets a lane's IO logic (the DQS block and the lane's OSER8_MEM
//                        and IDES8_MEM): a new WSTEP or RCLKSEL is applied this way, as
//                        they move the clocks the lane's counters run on;
//       dq_in[DW]        the DQ pins as they are (write leveling's answer), unregistered.
//   - The DLL gives the DQS blocks their 90 degrees (DLLSTEP).
//
// Buffers as in Gowin's PHY: ELVDS_OBUF for CK, ELVDS_IOBUF for DQS (the .cst gives
// them as SSTL15D pairs), IOBUF for DQ, OBUF for the rest.

module ddr3_gw2a_phy #(
    parameter DW       = 16,                // DQ bits (8 per lane)
    parameter AW       = 14,                // address pins
    parameter BW       = 3,                 // bank pins
    parameter CMD_DLY  = 40,                // IODELAY taps on CK and the commands (0-127)
    parameter DQ_DLY   = 6,                 // IODELAY taps on DQ in (0-127; as Gowin's PHY)
    parameter DLL_CODE = "101",             // the DLL's phase (CODESCAL: 101 68 degrees, 000 101,
                                            // 100 79...; "90": 90 degrees, SCAL_EN false)
    parameter DLL_FAST = 0                  // simulation: the DLL's fast lock
) (
    input  wire              pclk,
    input  wire              fclk,
    input  wire              dll_rst,
    output wire              dll_lock,
    output wire [7:0]        dll_step,
    input  wire              rst,           // (pclk) all the IO logic
    input  wire [DW/8-1:0]     lane_rst,      // (pclk) a lane's IO logic

    // commands: 4 slots
    input  wire [3:0]        cs_n,
    input  wire [3:0]        ras_n,
    input  wire [3:0]        cas_n,
    input  wire [3:0]        we_n,
    input  wire [4*AW-1:0]   a,
    input  wire [4*BW-1:0]   ba,
    input  wire              cke,
    input  wire              odt,
    input  wire              reset_n,

    // write
    input  wire [8*DW-1:0]   wd,
    input  wire [8*(DW/8)-1:0]   wm,
    input  wire [4*(DW/8)-1:0]   dq_oe,
    input  wire [8*(DW/8)-1:0]   dqs_d,
    input  wire [4*(DW/8)-1:0]   dqs_oe,

    // read
    output wire [8*DW-1:0]   rd,
    input  wire [4*(DW/8)-1:0]   gate,
    input  wire [3*(DW/8)-1:0]   rclksel,
    input  wire [8*(DW/8)-1:0]   wstep,
    input  wire              hold,
    input  wire [DW/8-1:0]   rloadn,        // the DQS blocks' read delay (DQSR90's): load the DLL's step,
    input  wire [DW/8-1:0]   rmove,         //   a step at each falling edge,
    input  wire [DW/8-1:0]   rdir,          //   down (1) or up
    output wire [DW/8-1:0]     rburst,
    output wire [DW-1:0]     dq_in,

    // the DDR3
    output wire              ddr_ck,
    output wire              ddr_ck_n,
    output wire              ddr_cke,
    output wire              ddr_cs_n,
    output wire              ddr_ras_n,
    output wire              ddr_cas_n,
    output wire              ddr_we_n,
    output wire [AW-1:0]     ddr_a,
    output wire [BW-1:0]     ddr_ba,
    output wire              ddr_odt,
    output wire              ddr_reset_n,
    output wire [DW/8-1:0]     ddr_dm,
    inout  wire [DW-1:0]     ddr_dq,
    inout  wire [DW/8-1:0]     ddr_dqs,
    inout  wire [DW/8-1:0]     ddr_dqs_n
);
    localparam LN = DW / 8;

    // ---- The DLL
    DLL #(.SCAL_EN(DLL_CODE == "90" ? "false" : "true"), .CODESCAL(DLL_CODE == "90" ? "000" : DLL_CODE),
          .DIV_SEL(DLL_FAST ? 1'b1 : 1'b0)) dll (
        .CLKIN(fclk), .STOP(1'b0), .RESET(dll_rst), .UPDNCNTL(1'b0), .STEP(dll_step), .LOCK(dll_lock)
    );

    // ---- Resets: registers on pclk (fclk flip-flops in the fabric are too fast)
    reg          io_rst = 1'b1;
    reg [LN-1:0] ln_rst = {LN{1'b1}};
    always @(posedge pclk) begin
        io_rst <= rst;
        ln_rst <= lane_rst | {LN{rst}};
    end

    // ---- An output pin through OSER8 (each slot twice) and IODELAY
    // pins: 0 cs_n, 1 ras_n, 2 cas_n, 3 we_n, 4 cke, 5 odt, then A, then BA
    localparam NP = 6 + AW + BW;
    wire [4*NP-1:0] slots;
    genvar g, b;
    generate for (g = 0; g < 4; g = g + 1) begin : sl
        assign slots[NP * g +: NP] = {ba[BW * g +: BW], a[AW * g +: AW], odt, cke,
                                      we_n[g], cas_n[g], ras_n[g], cs_n[g]};
    end endgenerate

    wire [NP-1:0] pin_q, pin_d;
    generate for (g = 0; g < NP; g = g + 1) begin : c
        OSER8 #(.HWL("false"), .TXCLK_POL(1'b0)) o (
            .Q0(pin_q[g]), .Q1(),
            .D0(slots[g]), .D1(slots[g]), .D2(slots[NP + g]), .D3(slots[NP + g]),
            .D4(slots[2 * NP + g]), .D5(slots[2 * NP + g]), .D6(slots[3 * NP + g]),
            .D7(slots[3 * NP + g]), .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
            .PCLK(pclk), .FCLK(fclk), .RESET(io_rst)
        );
        if (CMD_DLY > 0) begin : d
            IODELAY #(.C_STATIC_DLY(CMD_DLY)) dl (
                .DI(pin_q[g]), .SDTAP(1'b0), .SETN(1'b0), .VALUE(1'b0), .DO(pin_d[g]), .DF()
            );
        end else begin : nd
            assign pin_d[g] = pin_q[g];
        end
    end endgenerate
    OBUF b_cs  (.I(pin_d[0]), .O(ddr_cs_n));
    OBUF b_ras (.I(pin_d[1]), .O(ddr_ras_n));
    OBUF b_cas (.I(pin_d[2]), .O(ddr_cas_n));
    OBUF b_we  (.I(pin_d[3]), .O(ddr_we_n));
    OBUF b_cke (.I(pin_d[4]), .O(ddr_cke));
    OBUF b_odt (.I(pin_d[5]), .O(ddr_odt));
    generate for (g = 0; g < AW; g = g + 1) begin : ba_
        OBUF b (.I(pin_d[6 + g]), .O(ddr_a[g]));
    end endgenerate
    generate for (g = 0; g < BW; g = g + 1) begin : bb_
        OBUF b (.I(pin_d[6 + AW + g]), .O(ddr_ba[g]));
    end endgenerate

    // CK: 0, 1, 0, 1... (rising in the middle of each slot)
    wire ck_q, ck_d;
    OSER8 #(.HWL("false"), .TXCLK_POL(1'b0)) o_ck (
        .Q0(ck_q), .Q1(), .D0(1'b0), .D1(1'b1), .D2(1'b0), .D3(1'b1), .D4(1'b0), .D5(1'b1),
        .D6(1'b0), .D7(1'b1), .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
        .PCLK(pclk), .FCLK(fclk), .RESET(io_rst)
    );
    generate if (CMD_DLY > 0) begin : ckd
        IODELAY #(.C_STATIC_DLY(CMD_DLY)) dl (
            .DI(ck_q), .SDTAP(1'b0), .SETN(1'b0), .VALUE(1'b0), .DO(ck_d), .DF()
        );
    end else begin : ckn
        assign ck_d = ck_q;
    end endgenerate
    ELVDS_OBUF b_ck (.I(ck_d), .O(ddr_ck), .OB(ddr_ck_n));

    // RESET#: a plain register (it changes once, slowly)
    reg rn = 1'b0;
    always @(posedge pclk) rn <= reset_n;
    OBUF b_rst (.I(rn), .O(ddr_reset_n));

    // ---- The lanes
    generate for (g = 0; g < LN; g = g + 1) begin : l
        wire dqsr90, dqsw0, dqsw270, dqs_in, dqs_q, dqs_t;
        wire [2:0] rpoint, wpoint;

        DQS #(.FIFO_MODE_SEL(1'b0), .RD_PNTR(3'b000), .DQS_MODE("X4"), .HWL("false"),
              .GSREN("false")) dqs (
            .DQSIN(dqs_in), .PCLK(pclk), .FCLK(fclk), .RESET(ln_rst[g]),
            .READ(gate[4 * g +: 4]), .RCLKSEL(rclksel[3 * g +: 3]), .DLLSTEP(dll_step),
            .WSTEP(wstep[8 * g +: 8]), .RLOADN(rloadn[g]), .RMOVE(rmove[g]), .RDIR(rdir[g]),
            .WLOADN(1'b0), .WMOVE(1'b0), .WDIR(1'b0), .HOLD(hold),
            .DQSR90(dqsr90), .DQSW0(dqsw0), .DQSW270(dqsw270), .RPOINT(rpoint),
            .WPOINT(wpoint), .RVALID(), .RBURST(rburst[g]), .RFLAG(), .WFLAG()
        );

        // DQS
        OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW"), .TXCLK_POL(1'b0)) o_dqs (
            .Q0(dqs_q), .Q1(dqs_t),
            .D0(dqs_d[8 * g]), .D1(dqs_d[8 * g + 1]), .D2(dqs_d[8 * g + 2]),
            .D3(dqs_d[8 * g + 3]), .D4(dqs_d[8 * g + 4]), .D5(dqs_d[8 * g + 5]),
            .D6(dqs_d[8 * g + 6]), .D7(dqs_d[8 * g + 7]),
            .TX0(~dqs_oe[4 * g]), .TX1(~dqs_oe[4 * g + 1]), .TX2(~dqs_oe[4 * g + 2]),
            .TX3(~dqs_oe[4 * g + 3]), .PCLK(pclk), .FCLK(fclk), .TCLK(dqsw0), .RESET(ln_rst[g])
        );
        ELVDS_IOBUF b_dqs (.O(dqs_in), .IO(ddr_dqs[g]), .IOB(ddr_dqs_n[g]), .I(dqs_q), .OEN(dqs_t));

        // DM
        wire dm_q;
        OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW270"), .TXCLK_POL(1'b0)) o_dm (
            .Q0(dm_q), .Q1(),
            .D0(wm[g]), .D1(wm[LN + g]), .D2(wm[2 * LN + g]), .D3(wm[3 * LN + g]),
            .D4(wm[4 * LN + g]), .D5(wm[5 * LN + g]), .D6(wm[6 * LN + g]), .D7(wm[7 * LN + g]),
            .TX0(1'b0), .TX1(1'b0), .TX2(1'b0), .TX3(1'b0),
            .PCLK(pclk), .FCLK(fclk), .TCLK(dqsw270), .RESET(ln_rst[g])
        );
        OBUF b_dm (.I(dm_q), .O(ddr_dm[g]));

        // DQ
        for (b = 0; b < 8; b = b + 1) begin : q
            localparam integer n = 8 * g + b;
            wire dq_q, dq_t, dq_i, dq_dl;
            OSER8_MEM #(.HWL("false"), .TCLK_SOURCE("DQSW270"), .TXCLK_POL(1'b0)) o (
                .Q0(dq_q), .Q1(dq_t),
                .D0(wd[n]), .D1(wd[DW + n]), .D2(wd[2 * DW + n]), .D3(wd[3 * DW + n]),
                .D4(wd[4 * DW + n]), .D5(wd[5 * DW + n]), .D6(wd[6 * DW + n]),
                .D7(wd[7 * DW + n]),
                .TX0(~dq_oe[4 * g]), .TX1(~dq_oe[4 * g + 1]), .TX2(~dq_oe[4 * g + 2]),
                .TX3(~dq_oe[4 * g + 3]), .PCLK(pclk), .FCLK(fclk), .TCLK(dqsw270),
                .RESET(ln_rst[g])
            );
            IOBUF b_dq (.O(dq_i), .IO(ddr_dq[n]), .I(dq_q), .OEN(dq_t));
            assign dq_in[n] = dq_dl;            // (after the IODELAY: the IOBUF may only drive it)
            if (DQ_DLY > 0) begin : d
                IODELAY #(.C_STATIC_DLY(DQ_DLY)) dl (
                    .DI(dq_i), .SDTAP(1'b0), .SETN(1'b0), .VALUE(1'b0), .DO(dq_dl), .DF()
                );
            end else begin : nd
                assign dq_dl = dq_i;
            end
            IDES8_MEM #(.GSREN("false"), .LSREN("true")) i (
                .Q0(rd[n]), .Q1(rd[DW + n]), .Q2(rd[2 * DW + n]), .Q3(rd[3 * DW + n]),
                .Q4(rd[4 * DW + n]), .Q5(rd[5 * DW + n]), .Q6(rd[6 * DW + n]),
                .Q7(rd[7 * DW + n]), .D(dq_dl), .ICLK(dqsr90), .FCLK(fclk), .PCLK(pclk),
                .WADDR(wpoint), .RADDR(rpoint), .CALIB(1'b0), .RESET(ln_rst[g])
            );
        end
    end endgenerate

endmodule
