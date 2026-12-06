// ddr3_ctrl.v - The engine of the generic DDR3 controller of rtl/ddr3 (README.md there):
// power-up, calibration, refresh and the commands, on pclk (a quarter of the memory
// clock), driving the pins through ddr3_gw2a_phy
//
// The bursts come from a queue (ddr3_gw2a's, crossed from the user's clock): each one
// BL8 at a burst address (column bits above the burst's 3, then bank, then row), a read
// or a write with its eight beats and their byte masks. They are done in order; rows are
// left open until another row of the bank or a refresh needs the bank. A READ or a WRITE
// goes in slot 2 of a pclk cycle, any other command in slot 0, one command a cycle; the
// commands reach the PHY a cycle after they are decided (the write data lead them).
//
// ---- Calibration, at start-up (after the DDR3's own power-up sequence)
//  1. Write leveling (MR1 A7), every lane at once: WSTEP (DQS, DQ and DM of the lane
//     together, in the DQS block's delay steps) swept up from 0, each step applied with
//     the lane's IO logic in reset, then DQS pulsed WL_N times; the DDR3 answers on DQ
//     with CK as its DQS's rising edge saw it. The lane's WSTEP is the first step that
//     reads 1 after at least two steps that read 0, if the next two read 1 too.
//  2. The write and read timing, with a ramp: a WRITE with DQS as always but DQ driven
//     over three cycles (24 beats, beat b holding {lane, 1, b}), so that the eight beats
//     the DDR3 keeps say where DQ stood against DQS. For each DQS position (KN whole
//     clocks around the nominal one, S0), the ramp is written once, then every read gate
//     position (a clock, 8 from RT_LO clocks after the READ, and an RCLKSEL, 0-3; each one
//     applied with the lane in reset) reads it back with two READs back to back, CAL_RD
//     times: a position is good when the same eight beats in a row of the ramp came in
//     every time, and the second READ's right after them. RCLKSEL moves the gate within a
//     clock, but in what order depends on WSTEP (the DQS block's read clock is one of its
//     write clocks), so the gate position assumes none: per RCLKSEL its longest run of good
//     clocks; the clock most of them take (the middle one of a tie); there, the RCLKSEL
//     whose run is most centred on it. A DQS position's worth is its good gate positions;
//     per lane the best one is kept (the one nearer the nominal on a tie), and one more try
//     there gives where the burst comes in (LAT cycles after the READ, OFF beats into the
//     IDES's word: even, as its FIFO moves beat pairs) and the ramp's first beat V, which
//     moves the lane's DQ and DM by (V - 8) / 2 clocks.
//  3. The read delay: DQSR90's delay (the DQS block's, the DLL's step to start with)
//     moved from -RS to +RS steps with RLOADN and RMOVE, each offset read as in 2; per
//     lane, the middle of the longest run of offsets that read the ramp whole with the
//     same LAT, OFF and V (at its ends the DQ eye closes, or the DQS FIFO starts reading a
//     clock earlier or later: on the board, rarely, a burst then came in one beat pair
//     off). One more try there sets LAT, OFF and DQ's shift again.
//  4. A check: NV bursts written back to back and read back to back, through the paths
//     the bursts use. If it fails, the whole calibration again (CAL_TRIES in all).
// diag(i) gives the results (32-bit words, static once cal_done; see diag below).

module ddr3_ctrl #(
    parameter DW       = 16,                // DQ bits
    parameter AW       = 14,                // address pins
    parameter ROW_W    = 14,                // row bits (<= AW)
    parameter COL_W    = 10,                // column bits
    parameter BANK_W   = 3,
    parameter TCK_PS   = 2500,              // memory clock period
    parameter CL       = 6,
    parameter CWL      = 5,
    parameter T_RCD    = 13750,             // ps
    parameter T_RP     = 13750,
    parameter T_RAS    = 35000,
    parameter T_RC     = 48750,
    parameter T_RRD    = 10000,
    parameter T_FAW    = 50000,
    parameter T_WR     = 15000,
    parameter T_WTR    = 7500,
    parameter T_RTP    = 7500,
    parameter T_RFC    = 160000,
    parameter T_REFI   = 7800000,
    parameter T_XPR    = 170000,
    parameter T_MOD    = 15000,
    parameter T_RESET  = 200000000,         // power-up: RESET# low
    parameter T_CKE    = 500000000,         //           then CKE low
    parameter DRIVE    = 0,                 // MR1 output drive {A5, A1}: 0 40 ohm, 1 34 ohm
    parameter RTT_NOM  = 3'b011,            // MR1 {A9, A6, A2}: 011 40 ohm, 001 60, 010 120, 0 off
    parameter RTT_WR   = 2'b00,             // MR2 {A10, A9}: 00 off, 01 60 ohm, 10 120
    parameter ODT_ON   = 1,                 // ODT high once the DDR3 is set up
    parameter WS_MAX   = 255,               // write leveling: the last WSTEP tried
    parameter WL_N     = 4,                 // DQS pulses per step
    parameter S0       = 10,                // write stream's nominal shift, half clocks
    parameter KN       = 5,                 // DQS positions tried (whole clocks around S0; up to 5)
    parameter RT_LO    = 10,                // read gate sweep: first clock
    parameter NG       = 32,                // positions: 8 clocks x the 4 RCLKSELs (32)
    parameter CAL_RD   = 2,                 // reads per gate position
    parameter RS       = 32,                // read delay sweep: DQSR90's delay -RS..RS steps around the DLL's
    parameter NV       = 4,                 // bursts of the check
    parameter CAL_TRIES = 3,
    parameter HOLD_REF = 0                  // HOLD the DQS FIFOs at each refresh
) (
    input  wire              clk,           // pclk
    input  wire              rst,
    output reg               cal_done = 1'b0,
    output reg               cal_ok = 1'b0,
    input  wire [3:0]        diag_sel,
    output reg  [31:0]       diag,

    // the bursts: the queue's head (shown ahead), taken with q_pop
    input  wire              q_valid,
    input  wire              q_we,
    input  wire [ROW_W+BANK_W+COL_W-4:0] q_addr,
    input  wire [8*DW-1:0]   q_wd,
    input  wire [8*(DW/8)-1:0]   q_wm,           // 1: keep the byte
    output reg               q_pop,
    output reg               r_valid,       // a read burst's data
    output reg  [8*DW-1:0]   r_data,

    // the PHY
    output wire              dll_rst,
    input  wire              dll_lock,
    input  wire [7:0]        dll_step,
    output reg               phy_rst = 1'b1,
    output reg  [DW/8-1:0]     lane_rst = {(DW/8){1'b1}},
    output reg  [3:0]        cs_n,
    output reg  [3:0]        ras_n,
    output reg  [3:0]        cas_n,
    output reg  [3:0]        we_n,
    output reg  [4*AW-1:0]   a,
    output reg  [4*BANK_W-1:0] ba,
    output reg               cke = 1'b0,
    output reg               odt = 1'b0,
    output reg               reset_n = 1'b0,
    output reg  [8*DW-1:0]   wd,
    output reg  [8*(DW/8)-1:0]   wm,
    output reg  [4*(DW/8)-1:0]   dq_oe,
    output reg  [8*(DW/8)-1:0]   dqs_d,
    output reg  [4*(DW/8)-1:0]   dqs_oe,
    input  wire [8*DW-1:0]   rd,
    output reg  [4*(DW/8)-1:0]   gate,
    output wire [3*(DW/8)-1:0]   rclksel,
    output wire [8*(DW/8)-1:0]   wstep,
    output reg               hold = 1'b0,
    output reg  [DW/8-1:0]   rloadn = {(DW/8){1'b0}},   // the DQS blocks' read delay: load the DLL's
    output reg  [DW/8-1:0]   rmove = {(DW/8){1'b0}},    //   a step on each falling edge
    output reg  [DW/8-1:0]   rdir = {(DW/8){1'b0}},     //   1: down
    input  wire [DW-1:0]     dq_in
);
    localparam LN = DW / 8;
    localparam NB = 1 << BANK_W;
    localparam BAW = ROW_W + BANK_W + COL_W - 3;    // burst address bits
    localparam S0C = S0 / 2;                        // the write stream's nominal shift, clocks
    localparam CBW = COL_W - 3;

    // ================================================================ times
    function integer ck(input integer ps);
        ck = (ps + TCK_PS - 1) / TCK_PS;
    endfunction
    function integer cy(input integer clocks);      // whole pclk cycles
        cy = (clocks <= 0) ? 1 : (clocks + 3) / 4;
    endfunction
    function integer mx(input integer x, input integer y);
        mx = (x > y) ? x : y;
    endfunction
    function integer wrc(input integer clocks);     // MR0's WR code
        wrc = (clocks <= 5) ? 1 : (clocks <= 6) ? 2 : (clocks <= 7) ? 3 : (clocks <= 8) ? 4 :
              (clocks <= 10) ? 5 : (clocks <= 12) ? 6 : (clocks <= 14) ? 7 : 0;
    endfunction
    localparam WR_CK  = (wrc(ck(T_WR)) == 0) ? 16 : (wrc(ck(T_WR)) <= 4) ? wrc(ck(T_WR)) + 4 :
                        2 * wrc(ck(T_WR));
    // cycles between commands (ACT, PRE, REF, MRS in slot 0; READ, WRITE in slot 2)
    localparam D_RCD = cy(ck(T_RCD) - 2);
    localparam D_RAS = cy(ck(T_RAS));
    localparam D_RP  = cy(ck(T_RP));
    localparam D_RC  = cy(ck(T_RC));
    localparam D_RRD = cy(mx(4, ck(T_RRD)));
    localparam D_FAW = cy(ck(T_FAW));
    localparam D_WTP = cy(CWL + 4 + WR_CK + 2);     // WRITE -> PRE: the data, then tWR
    localparam D_RTP = cy(mx(4, ck(T_RTP)) + 2);
    localparam D_WTR = cy(CWL + 4 + mx(4, ck(T_WTR)));
    localparam D_RTW = cy(CL + 6 - CWL);
    localparam D_RFC = cy(ck(T_RFC));
    localparam D_MOD = cy(mx(12, ck(T_MOD)));
    localparam D_XPR = cy(mx(5, ck(T_XPR)));
    localparam D_ZQ  = cy(512);
    localparam D_RST = cy(ck(T_RESET));
    localparam D_CKE = cy(ck(T_CKE));
    localparam REF_CYC = T_REFI / (4 * TCK_PS) - 2;
    localparam D_WLMRD = cy(40) + 2;
    localparam D_WLO = cy(ck(9000)) + 8;            // tWLO, the PHY's latency, two registers

    // the mode registers
    localparam [3:0]  CLC = (CL - 4) * 2;
    localparam [2:0]  WRC = wrc(ck(T_WR));
    localparam [2:0]  CWLC = CWL - 5;
    localparam [1:0]  DRV = DRIVE;
    localparam [2:0]  RTN = RTT_NOM;
    localparam [1:0]  RTW = RTT_WR;
    localparam [15:0] MR0 = (WRC << 9) | (16'd1 << 8) | (CLC[3:1] << 4) | (CLC[0] << 2);  // BL8, DLL reset
    localparam [15:0] MR1 = (RTN[2] << 9) | (RTN[1] << 6) | (RTN[0] << 2) | (DRV[1] << 5) |
                            (DRV[0] << 1);                                  // DLL on, AL 0
    localparam [15:0] MR2 = (RTW << 9) | (CWLC << 3);
    localparam [15:0] MR1_WL = MR1 | 16'h0080;

    // ================================================================ commands
    localparam [3:0] C_MRS = 4'b0000, C_REF = 4'b0001, C_PRE = 4'b0010, C_ACT = 4'b0011,
                     C_WR = 4'b0100, C_RD = 4'b0101, C_ZQ = 4'b0110;
    // the commands decided (c_*) go to the PHY a cycle later: the write stream, which
    // starts from the decision, leads them by that much (its shift then has room both ways)
    reg  [3:0]          c_cs_n, c_ras_n, c_cas_n, c_we_n;
    reg  [4*AW-1:0]     c_a;
    reg  [4*BANK_W-1:0] c_ba;
    always @(posedge clk) begin
        cs_n <= c_cs_n; ras_n <= c_ras_n; cas_n <= c_cas_n; we_n <= c_we_n;
        a <= c_a; ba <= c_ba;
    end
    task cmd(input integer sl, input [3:0] c, input [15:0] ad, input [BANK_W-1:0] b);
        begin
            c_cs_n[sl]  <= c[3];
            c_ras_n[sl] <= c[2];
            c_cas_n[sl] <= c[1];
            c_we_n[sl]  <= c[0];
            c_a[AW * sl +: AW]   <= ad[AW-1:0];
            c_ba[BANK_W * sl +: BANK_W] <= b;
        end
    endtask
    task cmdn(input integer sl, input [3:0] c, input [BANK_W-1:0] b);   // (the address: apart)
        begin
            c_cs_n[sl]  <= c[3];
            c_ras_n[sl] <= c[2];
            c_cas_n[sl] <= c[1];
            c_we_n[sl]  <= c[0];
            c_ba[BANK_W * sl +: BANK_W] <= b;
        end
    endtask
    function [15:0] col_a(input [CBW-1:0] c);       // a burst's column, A12 high (BL8)
        col_a = {3'b000, 1'b1, 2'b00, {(10 - COL_W){1'b0}}, c, 3'b000};
    endfunction

    // ================================================================ reset
    reg [2:0] rst_s = 3'b111;
    always @(posedge clk) rst_s <= {rst_s[1:0], rst};
    assign dll_rst = rst_s[2];
    wire run_ok = dll_lock && !rst_s[2];

    // ================================================================ per-lane settings
    (* syn_ramstyle = "registers" *) reg  [7:0]  ws    [0:LN-1];                 // WSTEP
    (* syn_ramstyle = "registers" *) reg  [5:0]  gq    [0:LN-1];                 // read gate position (quarters from RT_LO)
    (* syn_ramstyle = "registers" *) reg  [3:0]  lat   [0:LN-1];                 // cycles from the READ to the burst's second word
    (* syn_ramstyle = "registers" *) reg  [2:0]  off   [0:LN-1];                 // beats of the burst in the first word
    (* syn_ramstyle = "registers" *) reg  [2:0]  sq    [0:LN-1];                 // DQS's shift (whole clocks)
    (* syn_ramstyle = "registers" *) reg  [2:0]  sd    [0:LN-1];                 // DQ's and DM's
    // the gate position: {clock, RCLKSEL}, the clock counted from RT_LO. RCLKSEL picks a
    // phase within the clock, but which comes first depends on WSTEP (the DQS block's read
    // clock is a write clock): the calibration assumes no order (see S_GCH).
    genvar gl;
    wire [6:0] rt [0:LN-1];                     // the gate's first clock (from the cycle after the READ)
    generate for (gl = 0; gl < LN; gl = gl + 1) begin : lset
        assign rt[gl] = RT_LO + gq[gl][5:2];
        assign rclksel[3 * gl +: 3] = {1'b0, gq[gl][1:0]};
        assign wstep[8 * gl +: 8] = ws[gl];
    end endgenerate

    // ================================================================ reads in flight
    reg  [15:0] rhist;                          // bit n: a READ n + 1 cycles ago
    // clock j of the next cycle is open for the READ n + 1 cycles back when 4 (n + 1) + j - t
    // is 0-3: with t = 4c + r, the READ c cycles back for j >= r, c + 1 back for the rest
    function [3:0] gatef(input [15:0] h, input [6:0] t);
        integer jj;
        reg [3:0] gg;
        reg [4:0] c;
        begin
            c = t[6:2];
            for (jj = 0; jj < 4; jj = jj + 1)
                gg[jj] = (jj >= t[1:0]) ? ((c >= 1 && c <= 15) ? h[c - 1] : 1'b0)
                                        : ((c <= 14) ? h[c] : 1'b0);
            gatef = gg;
        end
    endfunction

    // a lane's burst: the last two words of the IDES8_MEMs, o beats into the older
    reg  [8*DW-1:0] rd_p;
    function [63:0] lane_burst(input [8*DW-1:0] cur, input [8*DW-1:0] prev, input integer ln,
                               input [2:0] o);
        integer bt;
        reg [63:0] r;
        begin
            for (bt = 0; bt < 8; bt = bt + 1)   // (o even)
                r[8 * bt +: 8] = (bt + {o[2:1], 1'b0} < 8) ? prev[DW * (bt + {o[2:1], 1'b0}) + 8 * ln +: 8]
                                                           : cur[DW * (bt + {o[2:1], 1'b0} - 8) + 8 * ln +: 8];
            lane_burst = r;
        end
    endfunction
    // each lane's burst, held until the last lane's comes (LMAX; a cycle later at most)
    (* syn_ramstyle = "registers" *) reg  [63:0] lb_d [0:LN-1][0:1];
    reg  [3:0]  lmax;
    reg  [LN-1:0] lsel;                         // LMAX - LAT
    reg  [8*DW-1:0] burst;
    integer bi, bl;
    always @* begin
        for (bl = 0; bl < LN; bl = bl + 1)
            for (bi = 0; bi < 8; bi = bi + 1)
                burst[DW * bi + 8 * bl +: 8] = lb_d[bl][lsel[bl] ? 1 : 0][8 * bi +: 8];
    end

    // ================================================================ the write stream
    // Each cycle a word of the stream: eight beats of DQ and DM, and per half clock DQS's
    // value and whether DQ, DQS are driven. A WRITE decided in cycle n puts DQS's preamble
    // in the word of cycle n + 1 (its last clock), the burst in n + 2, the postamble in
    // n + 3 (its first clock). Each lane's DQ and DM, and its DQS, then leave delayed by
    // sd, sq whole clocks: out of the last four words (32 half clocks: the newest, 24-31,
    // this cycle's, not yet registered), half clock j of the cycle is 24 + j - 2 s. DQS
    // rises in the middle of each clock (as in Gowin's PHY), in the middle of DQ's beats.
    reg         w1, w2, w3;                     // the WRITE: + 1, + 2, + 3
    reg         c1, c2, c3;                     // calibration's ramp on DQ instead
    reg  [8*DW-1:0] wd1, wd2;
    reg  [8*LN-1:0] wm1, wm2;
    (* syn_ramstyle = "registers" *) reg  [8*DW-1:0] sdq  [1:3];                 // stream: the last three words (1 the newest)
    (* syn_ramstyle = "registers" *) reg  [8*LN-1:0] sdm  [1:3];
    (* syn_ramstyle = "registers" *) reg  [7:0]      sdqe [1:3];                 // DQ driven, per half clock
    (* syn_ramstyle = "registers" *) reg  [7:0]      sqv  [1:3];                 // DQS's value
    (* syn_ramstyle = "registers" *) reg  [7:0]      sqe  [1:3];                 // DQS driven
    reg  [8*DW-1:0] cdq;                        // this cycle's word
    reg  [8*LN-1:0] cdm;
    reg  [7:0]      cdqe, cqv, cqe;
    always @* begin
        cqv = w2 ? 8'b10101010 : 8'h00;         // (half clock 0 first: DQS rises mid-clock)
        cqe = w2 ? 8'hFF : {w1, w1, 4'h0, w3, w3};
        if (c1 | c2 | c3) begin
            cdq  = ramp(c1 ? 0 : c2 ? 1 : 2);
            cdm  = {8*LN{1'b0}};
            cdqe = 8'hFF;
        end else begin
            cdq  = wd2;
            cdm  = wm2;
            cdqe = w2 ? 8'hFF : 8'h00;
        end
    end
    // the four words as vectors, oldest first (half clock h of the 32 at h)
    wire [32*DW-1:0] vdq  = {cdq, sdq[1], sdq[2], sdq[3]};
    wire [32*LN-1:0] vdm  = {cdm, sdm[1], sdm[2], sdm[3]};
    wire [31:0]      vdqe = {cdqe, sdqe[1], sdqe[2], sdqe[3]};
    wire [31:0]      vqv  = {cqv, sqv[1], sqv[2], sqv[3]};
    wire [31:0]      vqe  = {cqe, sqe[1], sqe[2], sqe[3]};
    // the ramp: beat b of the three words (0-23) is {lane, 1, b} on each lane's byte
    function [8*DW-1:0] ramp(input integer m);
        integer bt, ln;
        reg [8*DW-1:0] r;
        reg [4:0] v;
        reg [2:0] lt;
        begin
            for (bt = 0; bt < 8; bt = bt + 1) begin
                v = 8 * m + bt;
                for (ln = 0; ln < LN; ln = ln + 1) begin
                    lt = ln;
                    r[DW * bt + 8 * ln +: 8] = {lt[1:0], 1'b1, v};
                end
            end
            ramp = r;
        end
    endfunction

    // the stream shifted, per lane
    reg  [8*DW-1:0] sh_d;
    reg  [8*LN-1:0] sh_m;
    reg  [4*LN-1:0] sh_oe, sh_qe;
    reg  [8*LN-1:0] sh_q;
    integer sj, sl, sp;
    reg  [7:0] qe_h;
    reg  [7:0] de_h;
    always @* begin
        for (sl = 0; sl < LN; sl = sl + 1) begin
            for (sj = 0; sj < 8; sj = sj + 1) begin
                sp = 24 + sj - 2 * sd[sl];          // DQ, DM
                sh_d[DW * sj + 8 * sl +: 8] = vdq[DW * sp + 8 * sl +: 8];
                sh_m[LN * sj + sl] = vdm[LN * sp + sl];
                de_h[sj] = vdqe[sp];
                sp = 24 + sj - 2 * sq[sl];          // DQS
                sh_q[8 * sl + sj] = vqv[sp];
                qe_h[sj] = vqe[sp];
            end
            for (sj = 0; sj < 4; sj = sj + 1) begin
                sh_oe[4 * sl + sj] = de_h[2 * sj] | de_h[2 * sj + 1];
                sh_qe[4 * sl + sj] = qe_h[2 * sj] | qe_h[2 * sj + 1];
            end
        end
    end

    // ================================================================ banks
    reg  [NB-1:0]       bopen;
    (* syn_ramstyle = "registers" *) reg  [ROW_W-1:0]    brow  [0:NB-1];
    (* syn_ramstyle = "registers" *) reg  [5:0]          c_col [0:NB-1], c_pre [0:NB-1], c_act [0:NB-1];
    reg  [5:0]          g_rd, g_wr, g_any;  // any bank: READ (tWTR), WRITE (the bus turning), anything (tRFC, tMOD)
    (* syn_ramstyle = "registers" *) reg  [5:0]          faw [0:3];          // cycles since each of the last four ACTs (saturating)
    reg  [15:0]         rc;                 // refresh countdown
    reg                 ref_due;
    reg  [NB-1:0]       prez, actz, colz, rowhit;
    integer             bk;

    // the head of the queue, in registers
    reg                 hd_v, hd_we, hd_new;
    reg  [BANK_W-1:0]   hd_bk;
    reg  [ROW_W-1:0]    hd_row;
    reg  [CBW-1:0]      hd_col;
    reg  [8*DW-1:0]     hd_wd;
    reg  [8*LN-1:0]     hd_wm;
    reg                 hd_hit;
    always @* begin
        for (bk = 0; bk < NB; bk = bk + 1) begin
            rowhit[bk] = bopen[bk] && (brow[bk] == hd_row);
            prez[bk] = (c_pre[bk] == 6'd0);
            actz[bk] = (c_act[bk] == 6'd0);
            colz[bk] = (c_col[bk] == 6'd0);
        end
    end
    // the head's waits, a cycle late (a decision is never taken the cycle after a command
    // or after a new head: by then these are up to date, or late by a cycle, never early)
    reg  r_col, r_pre, r_act, r_any, r_allpre, r_allact;
    reg  [AW-1:0] r_a0;                         // slot 0's address for the head: PRE (A10 low) or ACT
    wire [15:0]   hd_ra = hd_row;
    wire [15:0]   hd_ca = col_a(hd_col);
    wire [15:0]   pre_all = 16'h0400;
    always @(posedge clk) begin
        r_a0     <= bopen[hd_bk] ? {AW{1'b0}} : hd_ra[AW-1:0];
        r_col    <= colz[hd_bk] && (hd_we ? g_wr == 0 : g_rd == 0);
        r_pre    <= prez[hd_bk];
        r_act    <= actz[hd_bk] && faw[0] >= D_RRD - 1 && faw[3] >= D_FAW - 1;
        r_any    <= (g_any == 0);
        r_allpre <= &prez;
        r_allact <= &actz;
    end

    // ================================================================ calibration: looking at a try's words
    // Per lane, the last two words (16 beats: rd_p's, then rd's), registered: whether each
    // beat is the next one of the ramp after the one before, and whether it is one of the
    // lane's ramp at all; then the ramp's eight beats in a row at OFF o are o to o + 7.
    (* syn_ramstyle = "registers" *) reg  [14:0] r_inc [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [15:0] r_tag [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [79:0] r_v   [0:LN-1];                 // each beat's value (5 bits)
    integer ho, hl;
    reg  [7:0]  bb0, bb1;
    reg  [2:0]  lt3;
    always @(posedge clk) begin
        for (hl = 0; hl < LN; hl = hl + 1) begin
            lt3 = hl;
            for (ho = 0; ho < 16; ho = ho + 1) begin
                bb0 = (ho < 8) ? rd_p[DW * ho + 8 * hl +: 8] : rd[DW * (ho - 8) + 8 * hl +: 8];
                r_v[hl][5 * ho +: 5] <= bb0[4:0];
                r_tag[hl][ho] <= (bb0[7:5] == {lt3[1:0], 1'b1}) && (bb0[4:0] <= 5'd23);
                if (ho < 15) begin
                    bb1 = (ho + 1 < 8) ? rd_p[DW * (ho + 1) + 8 * hl +: 8] : rd[DW * (ho - 7) + 8 * hl +: 8];
                    r_inc[hl][ho] <= (bb1[4:0] == bb0[4:0] + 5'd1);
                end
            end
        end
    end
    // and a cycle later: the first OFF the ramp is at, and its first beat there
    (* syn_ramstyle = "registers" *) reg  [3:0]  f8q [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [4:0]  fvq [0:LN-1];
    function [3:0] first8(input [14:0] inc, input [15:0] tg, input [79:0] v);  // {any, the first OFF}
        integer q;
        reg [3:0] r;
        begin
            r = 4'd0;
            for (q = 6; q >= 0; q = q - 2)      // (the IDES's FIFO moves beat pairs: OFF even)
                if ((&inc[q +: 7]) && (&tg[q +: 8]) && v[5 * q +: 5] <= 5'd16) r = {1'b1, q[2:0]};
            first8 = r;
        end
    endfunction
    reg [3:0] f8c;
    always @(posedge clk)
        for (hl = 0; hl < LN; hl = hl + 1) begin
            f8c = first8(r_inc[hl], r_tag[hl], r_v[hl]);
            f8q[hl] <= f8c;
            fvq[hl] <= r_v[hl][5 * f8c[2:0] +: 5];
        end

    // ================================================================ the steps
    localparam S_LOCK = 0, S_RST = 1, S_CKE = 2, S_MR = 3, S_ZQ = 4,
               S_WL = 5, S_WLS = 6, S_WLP = 7, S_WLL = 8, S_WLE = 9, S_WLX = 10,
               S_K = 11, S_KA = 12, S_KW = 13, S_G = 14, S_GR = 15, S_GRD = 16, S_LOOK = 17,
               S_GEND = 18, S_KEND = 19, S_SEL = 20, S_FIN = 21, S_FEND = 22,
               S_V = 23, S_VW = 24, S_VR = 25, S_VEND = 26, S_RUN = 27, S_WAIT = 28,
               S_REF2 = 30, S_TRY = 31, S_PRE = 32, S_RA = 33, S_RD2 = 34, S_SEL2 = 35, S_SEL3 = 36,
               S_GEND2 = 37, S_RS0 = 38, S_RLD = 39, S_RMV = 40, S_RSE = 41, S_RSF = 42,
               S_GCH = 43, S_GCH2 = 44, S_GCH3 = 45, S_GCH25 = 46;
    reg  [5:0]  st, st_ret, st_after;
    reg         running = 1'b0;                 // st is S_RUN (a cycle late)
    reg  [23:0] cnt;
    reg         cz = 1'b0;                     // cnt is 0 (a register: cnt's compare is too slow)
    task setc(input [23:0] v);                  // cnt (and cz) set
        begin cnt <= v; cz <= (v == 24'd0); end
    endtask
    reg  [2:0]  mri;                            // the mode register being set
    reg  [7:0]  wsv;                            // WSTEP being tried
    reg  [3:0]  wn;                             // a step's pulses
    reg  [LN-1:0] wl_all1, wl_all0, wl_done;
    (* syn_ramstyle = "registers" *) reg  [1:0]  wl_z   [0:LN-1];                // steps that read 0 (saturating)
    (* syn_ramstyle = "registers" *) reg  [1:0]  wl_o   [0:LN-1];                // steps that read 1 after them
    (* syn_ramstyle = "registers" *) reg  [7:0]  wl_c   [0:LN-1];                // the candidate
    reg  [DW-1:0] dq_s1, dq_s2;
    reg  [2:0]  ki;                             // DQS position being tried (0..KN-1)
    reg  [5:0]  gi;                             // gate position being tried
    reg  [3:0]  ri;                             // a position's read
    reg  [4:0]  tn;                             // cycles since the try's READ
    wire [4:0]  tq1 = tn - 5'd2;                // the newer word f8q, fvq are about
    reg         fin;                            // the last try (at the chosen settings)
    reg  [LN-1:0] tp, tpn;                      // this position good so far
    (* syn_ramstyle = "registers" *) reg  [7:0]  m    [0:LN-1];                  // a read's find: {found, LAT, OFF}
    reg  [LN-1:0] m2;                           //   and the second READ's burst right after it
    (* syn_ramstyle = "registers" *) reg  [4:0]  mv   [0:LN-1];                  //   and the ramp's first beat
    (* syn_ramstyle = "registers" *) reg  [7:0]  m0   [0:LN-1];                  // the position's first read's
    (* syn_ramstyle = "registers" *) reg  [4:0]  mv0  [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [6:0]  gr [0:LN-1][0:3];  // per RCLKSEL: its run of good clocks {first, length}
    (* syn_ramstyle = "registers" *) reg  [3:0]  ge [0:LN-1][0:3];  //   and its end (first + length; 0: none)
    (* syn_ramstyle = "registers" *) reg  [5:0]  bst_s [0:LN-1][0:KN-1], bst_n [0:LN-1][0:KN-1];  // per DQS position: the best run
    (* syn_ramstyle = "registers" *) reg  [31:0] gcur [0:LN-1], gbest [0:LN-1];  // the good gate positions: now, the best DQS position's
    (* syn_ramstyle = "registers" *) reg  [5:0]  kb_n [0:LN-1], kb_s [0:LN-1];   // this DQS position's best run
    (* syn_ramstyle = "registers" *) reg  [5:0]  ksn [0:LN-1], kss [0:LN-1];     // the chosen position's
    // the read delay sweep: per lane, runs of offsets giving the same burst, the same way
    reg  [1:0]  rsp;                            // 0 not yet, 1 sweeping, 2 the last try
    reg  [6:0]  rsi;                            // the offset tried: rsi - RS
    (* syn_ramstyle = "registers" *) reg  [11:0] rs_pk [0:LN-1];   // the last one's {LAT, OFF, V}
    (* syn_ramstyle = "registers" *) reg  [6:0]  rs_rs [0:LN-1], rs_rn [0:LN-1], rs_bs [0:LN-1], rs_bn [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [7:0]  rsd [0:LN-1];     // the offset chosen (signed)
    (* syn_ramstyle = "registers" *) reg  [6:0]  rmc [0:LN-1];     // steps still to move
    reg  [7:0]  rtgt;
    reg         rmh;                            // RMOVE's half
    reg         rmore;
    (* syn_ramstyle = "registers" *) reg  [2:0]  ksel [0:LN-1];
    reg  [3:0]  tries;
    reg  [2:0]  vi;                             // the check's burst
    reg  [LN-1:0] v_bad;
    reg  [3:0]  rcv;                            // the check's bursts read back
    reg  [7:0]  vseed;
    reg  [8*DW-1:0] vexp, vb_d;
    reg         vb_v;
    reg  [3:0]  f8;
    reg  [3:0]  lm;
    function [6:0] run8(input [7:0] b);         // the longest run of ones: {first, length}
        integer q;
        reg [3:0] n, bn_;
        reg [2:0] st_, bs_;
        begin
            n = 0; bn_ = 0; st_ = 0; bs_ = 0;
            for (q = 0; q < 8; q = q + 1)
                if (b[q]) begin
                    if (n == 0) st_ = q;
                    n = n + 1;
                    if (n > bn_) begin bn_ = n; bs_ = st_; end
                end else
                    n = 0;
            run8 = {bs_, bn_};
        end
    endfunction
    (* syn_ramstyle = "registers" *) reg  [2:0] cmax [0:LN-1], ca [0:LN-1], cb [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [4:0] dbest [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [2:0] csr [0:LN-1];
    (* syn_ramstyle = "registers" *) reg  [39:0] gcv [0:LN-1];             // S_GCH3's candidates
    (* syn_ramstyle = "registers" *) reg  [3:0] lbest [0:LN-1];
    reg  [2:0] cs, ccnt;
    reg  [6:0] rr7;
    reg  [3:0] gsi;
    reg  [4:0] dda, ddb, dd;                   // |2 c + 1 - (first + end)|: how centred
    function [2:0] kdist(input [2:0] kx);
        kdist = (kx > KN / 2) ? kx - KN / 2 : KN / 2 - kx;
    endfunction
    function [8*DW-1:0] vpat(input [2:0] n, input [7:0] sd);   // every byte its own
        integer bt;
        reg [8*DW-1:0] r;
        reg [4:0] b5;
        begin
            for (bt = 0; bt < DW; bt = bt + 1) begin
                b5 = bt;
                r[8 * bt +: 8] = {n, b5} ^ sd ^ 8'hA5;
            end
            vpat = r;
        end
    endfunction

    integer k, l, kk;
    reg [5:0] bn;
    reg [2:0] bk_;
    always @(posedge clk) begin
        // ---- every cycle: no command, the gate from the reads in flight, the words in
        c_cs_n <= 4'hF; c_ras_n <= 4'hF; c_cas_n <= 4'hF; c_we_n <= 4'hF;
        hold <= 1'b0;
        q_pop <= 1'b0;
        r_valid <= 1'b0;
        rhist <= {rhist[14:0], 1'b0};
        for (l = 0; l < LN; l = l + 1)
            gate[4 * l +: 4] <= gatef(rhist, rt[l]);
        rd_p <= rd;
        for (l = 0; l < LN; l = l + 1) begin
            lb_d[l][0] <= lane_burst(rd, rd_p, l, off[l]);
            lb_d[l][1] <= lb_d[l][0];
        end
        lm = 4'd0;
        for (l = 0; l < LN; l = l + 1)
            if (lat[l] > lm) lm = lat[l];
        lmax <= lm;                             // (static while it matters)
        for (l = 0; l < LN; l = l + 1)
            lsel[l] <= (lm != lat[l]);
        if (!cz) begin cnt <= cnt - 24'd1; cz <= (cnt == 24'd1); end
        dq_s1 <= dq_in; dq_s2 <= dq_s1;
        running <= (st == S_RUN) && run_ok;

        // ---- the write stream
        w2 <= w1; w3 <= w2; w1 <= 1'b0;
        c2 <= c1; c3 <= c2; c1 <= 1'b0;
        wd2 <= wd1; wm2 <= wm1;
        for (k = 3; k > 1; k = k - 1) begin
            sdq[k] <= sdq[k - 1]; sdm[k] <= sdm[k - 1]; sdqe[k] <= sdqe[k - 1];
            sqv[k] <= sqv[k - 1]; sqe[k] <= sqe[k - 1];
        end
        sdq[1] <= cdq; sdm[1] <= cdm; sdqe[1] <= cdqe; sqv[1] <= cqv; sqe[1] <= cqe;
        wd     <= sh_d;
        wm     <= sh_m;
        dq_oe  <= sh_oe;
        dqs_d  <= sh_q;
        dqs_oe <= sh_qe;

        // ---- the head of the queue into registers
        if (!hd_v && q_valid && !q_pop && st == S_RUN) begin
            hd_v   <= 1'b1;
            hd_we  <= q_we;
            hd_col <= q_addr[CBW-1:0];
            hd_bk  <= q_addr[CBW +: BANK_W];
            hd_row <= q_addr[CBW + BANK_W +: ROW_W];
            hd_wd  <= q_wd;
            hd_wm  <= q_wm;
            q_pop  <= 1'b1;
        end
        hd_new <= !hd_v && q_valid && !q_pop && st == S_RUN;
        hd_hit <= rowhit[hd_bk];

        // ---- counters
        for (k = 0; k < NB; k = k + 1) begin
            if (c_col[k] != 0) c_col[k] <= c_col[k] - 6'd1;
            if (c_pre[k] != 0) c_pre[k] <= c_pre[k] - 6'd1;
            if (c_act[k] != 0) c_act[k] <= c_act[k] - 6'd1;
        end
        for (k = 0; k < 4; k = k + 1)
            if (faw[k] != 6'h3F) faw[k] <= faw[k] + 6'd1;
        if (g_rd != 0)  g_rd  <= g_rd - 6'd1;
        if (g_wr != 0)  g_wr  <= g_wr - 6'd1;
        if (g_any != 0) g_any <= g_any - 6'd1;
        if (st >= S_K) begin
            if (rc != 0)
                rc <= rc - 16'd1;
            else begin
                ref_due <= 1'b1;
                rc <= REF_CYC;
            end
        end

        // ---- the read data out (running): all lanes' bursts, LMAX + 2 cycles after the READ
        if (rhist[lmax + 4'd1] && st == S_RUN) begin
            r_valid <= 1'b1;
            r_data  <= burst;
        end

        case (st)
        // ------------------------------------------------ the DDR3's power-up
        S_LOCK: begin
            phy_rst  <= 1'b0;
            lane_rst <= {LN{1'b0}};
            setc(D_RST);
            st  <= S_RST;
        end
        S_RST: if (cz) begin
            reset_n <= 1'b1;
            setc(D_CKE);
            st  <= S_CKE;
        end
        S_CKE: if (cz) begin
            cke <= 1'b1;
            setc(D_XPR);
            mri <= 3'd0;
            st  <= S_MR;
        end
        S_MR: if (cz) begin               // MR2, MR3, MR1, MR0
            case (mri)
            3'd0: cmd(0, C_MRS, MR2, 2);
            3'd1: cmd(0, C_MRS, 16'h0000, 3);
            3'd2: cmd(0, C_MRS, MR1, 1);
            default: cmd(0, C_MRS, MR0, 0);
            endcase
            mri <= mri + 3'd1;
            setc((mri == 3'd3) ? D_MOD : 1);
            if (mri == 3'd3) st <= S_ZQ;
        end
        S_ZQ: if (cz) begin
            cmd(0, C_ZQ, 16'h0400, 0);          // ZQCL
            setc(D_ZQ + 4);                    // (tDLLK too)
            st  <= S_WL;
        end

        // ------------------------------------------------ write leveling
        S_WL: if (cz) begin
            cmd(0, C_MRS, MR1_WL, 1);
            rsp <= 2'd0;
            rloadn <= {LN{1'b0}};
            odt <= (ODT_ON != 0);
            wsv <= 8'd0;
            for (l = 0; l < LN; l = l + 1) begin
                ws[l] <= 8'd0; wl_z[l] <= 2'd0; wl_o[l] <= 2'd0; wl_c[l] <= 8'd0;
            end
            wl_done <= {LN{1'b0}};
            setc(D_WLMRD);
            st  <= S_WLS;
        end
        S_WLS: if (cz) begin              // a step: WSTEP applied in reset
            for (l = 0; l < LN; l = l + 1)
                if (!wl_done[l]) ws[l] <= wsv;
            lane_rst <= {LN{1'b1}};
            wn  <= 4'd0;
            wl_all1 <= {LN{1'b1}};
            wl_all0 <= {LN{1'b1}};
            setc(3);
            st  <= S_WLP;
        end
        S_WLP: if (cz) begin              // a pulse of DQS
            lane_rst <= {LN{1'b0}};
            st <= S_WLL;
            setc(6);
        end
        S_WLL: if (cz) begin
            // DQS is driven low all along (the stream's DQS, forced below); one clock high
            setc(D_WLO);
            st  <= S_WLE;
        end
        S_WLE: if (cz) begin              // the answer
            for (l = 0; l < LN; l = l + 1) begin
                if (!dq_s2[8 * l]) wl_all1[l] <= 1'b0;
                if (dq_s2[8 * l])  wl_all0[l] <= 1'b0;
            end
            wn <= wn + 4'd1;
            if (wn == WL_N - 1)
                st <= S_WLX;
            else begin
                setc(2);
                st  <= S_WLL;
            end
        end
        S_WLX: begin                            // the step's verdict, per lane
            for (l = 0; l < LN; l = l + 1)
                if (!wl_done[l]) begin
                    if (wl_all0[l]) begin
                        if (wl_z[l] != 2'd3) wl_z[l] <= wl_z[l] + 2'd1;
                        wl_o[l] <= 2'd0;
                    end else if (wl_all1[l] && wl_z[l] >= 2'd2) begin
                        if (wl_o[l] == 2'd0) wl_c[l] <= wsv;
                        if (wl_o[l] == 2'd2) begin
                            wl_done[l] <= 1'b1;
                            ws[l] <= (wl_o[l] == 2'd0) ? wsv : wl_c[l];
                        end
                        wl_o[l] <= wl_o[l] + 2'd1;
                    end else                    // mixed (the edge), or ones before any zeros
                        wl_o[l] <= 2'd0;
                end
            if (&wl_done || wsv == WS_MAX) begin
                cmd(0, C_MRS, MR1, 1);          // out of write leveling
                setc(D_MOD);
                for (l = 0; l < LN; l = l + 1)
                    if (!wl_done[l]) ws[l] <= 8'd0;
                lane_rst <= {LN{1'b1}};
                st  <= S_K;
                ki  <= 3'd0;
                tries <= tries + 4'd1;
                for (l = 0; l < LN; l = l + 1)
                    for (kk = 0; kk < KN; kk = kk + 1) begin
                        bst_n[l][kk] <= 6'd0; bst_s[l][kk] <= 6'd0;
                    end
                fin <= 1'b0;
            end else begin
                wsv <= wsv + 8'd1;
                setc(1);
                st  <= S_WLS;
            end
        end

        // ------------------------------------------------ the ramp: write and read timing
        // a DQS position: the ramp written at bank 0, row 0, column 0
        S_K: if (cz) begin
            lane_rst <= {LN{1'b0}};
            for (l = 0; l < LN; l = l + 1) begin
                sq[l] <= fin ? sq[l] : S0C - KN / 2 + ki;
                sd[l] <= S0C;
            end
            st_ret <= S_KA;
            st <= S_TRY;
        end
        S_KA: begin                             // (the row open; tRCD after it)
            cmd(0, C_ACT, 16'd0, 0);
            bopen[0] <= 1'b1;
            setc(D_RCD);
            st  <= S_KW;
        end
        S_KW: if (cz) begin
            cmd(2, C_WR, col_a(0), 0);
            w1 <= 1'b1;
            c1 <= 1'b1;
            setc(14);                          // (its data out of the PHY before a lane reset)
            gi  <= 6'd0;
            for (l = 0; l < LN; l = l + 1) begin
                if (!fin) begin gcur[l] <= 32'd0; kb_n[l] <= 6'd0; kb_s[l] <= 6'd0; end
            end
            st  <= S_G;
        end
        // a gate position (or the last try's): applied with the lanes in reset
        S_G: if (cz) begin
            for (l = 0; l < LN; l = l + 1)
                gq[l] <= fin ? gq[l] : gi;
            lane_rst <= {LN{1'b1}};
            ri  <= 4'd0;
            tp  <= {LN{1'b1}};
            setc(3);
            st  <= S_GR;
        end
        S_GR: if (cz) begin
            lane_rst <= {LN{1'b0}};
            setc(10);
            st  <= S_GRD;
        end
        S_GRD: if (cz) begin
            if (ref_due) begin                  // a refresh first (the row closed, reopened)
                st_ret <= S_RA;
                st <= S_PRE;
            end else begin                      // two READs back to back
                cmd(2, C_RD, col_a(0), 0);
                rhist[0] <= 1'b1;
                tn <= 5'd0;
                for (l = 0; l < LN; l = l + 1) m[l] <= 8'd0;
                m2 <= {LN{1'b0}};
                st <= S_RD2;
            end
        end
        S_RD2: begin
            cmd(2, C_RD, col_a(0), 0);
            rhist[0] <= 1'b1;
            tn <= tn + 5'd1;
            st <= S_LOOK;
        end
        S_RA: begin                             // the row again after a refresh
            cmd(0, C_ACT, 16'd0, 0);
            bopen[0] <= 1'b1;
            setc(D_RCD);
            st  <= S_GRD;
        end
        S_LOOK: begin                           // rd: the word tn cycles after the READ
`ifdef DDR3_DEBUG
            if (fin) $display("ddr3_ctrl: fin try word %0d: %h", tn, rd);
`endif
            if (tn >= 5'd3)
                for (l = 0; l < LN; l = l + 1) begin
                    f8 = f8q[l];
                    if (!m[l][7] && f8[3]) begin
                        m[l]  <= {1'b1, tq1[3:0], f8[2:0]};
                        mv[l] <= fvq[l];
                    end
                    // the second burst: the next word, the same place, the same beats
                    if (m[l][7] && m[l][6:3] == tq1[3:0] - 4'd1 && f8[3] && f8[2:0] == m[l][2:0] &&
                        fvq[l] == mv[l])
                        m2[l] <= 1'b1;
                end
            tn <= tn + 5'd1;
            if (tn == 5'd16)
                st <= S_GEND;
        end
        S_GEND: begin                           // a read of the position: the same as the first?
            tpn = tp;
            for (l = 0; l < LN; l = l + 1) begin
                if (ri == 0) begin
                    m0[l] <= m[l]; mv0[l] <= mv[l];
                    if (!m[l][7] || !m2[l]) tpn[l] = 1'b0;
                end else if (m[l] != m0[l] || mv[l] != mv0[l] || !m2[l])
                    tpn[l] = 1'b0;
            end
            tp <= tpn;
            if (ri != CAL_RD - 1 && (!fin || rsp == 2'd1)) begin
                ri  <= ri + 4'd1;
                setc(2);
                st  <= S_GRD;
            end else if (fin && rsp == 2'd1)
                st <= S_RSE;
            else if (fin) begin                 // the last try: the settings
                for (l = 0; l < LN; l = l + 1) begin
                    lat[l] <= m[l][6:3];
                    off[l] <= m[l][2:0];
                    sd[l]  <= (!m[l][7]) ? S0C : (S0 + mv[l] >= 8) ? (S0 + mv[l] - 8) / 2 : 3'd0;
                end
                if (rsp == 2'd0 && RS != 0)
                    st <= S_RS0;
                else begin
                    st <= S_V;
                    vi <= 3'd0;
                    setc(2);
                end
            end else
                st <= S_GEND2;
        end
        S_GEND2: begin                          // the runs of good positions (tp: this one's verdict)
            begin
                for (l = 0; l < LN; l = l + 1)
                    gcur[l][gi] <= tp[l];
                if (gi == NG - 1)
                    st <= S_GCH;
                else begin
                    gi  <= gi + 6'd1;
                    setc(1);
                    st  <= S_G;
                end
            end
        end
        // The gate position, from the good ones of this DQS position (gcur: bit 4 c + r for
        // clock c, RCLKSEL r): each RCLKSEL's longest run of good clocks; the clock most
        // RCLKSELs take (the middle one of a tie); there, the RCLKSEL whose run is most
        // centred on it (the longer on a tie). Its worth: the good positions in all.
        S_GCH: begin
            gsi <= 4'd0;
            for (l = 0; l < LN; l = l + 1) begin
                cmax[l] <= 3'd0; ca[l] <= 3'd0; cb[l] <= 3'd0; dbest[l] <= 5'd31; lbest[l] <= 4'd0;
            end
            for (l = 0; l < LN; l = l + 1)
                for (kk = 0; kk < 4; kk = kk + 1) begin
                    rr7 = run8({gcur[l][28 + kk], gcur[l][24 + kk], gcur[l][20 + kk],
                                gcur[l][16 + kk], gcur[l][12 + kk], gcur[l][8 + kk],
                                gcur[l][4 + kk], gcur[l][kk]});
                    gr[l][kk] <= rr7;
                    ge[l][kk] <= (rr7[3:0] == 4'd0) ? 4'd0 : {1'b0, rr7[6:4]} + rr7[3:0];
                end
            st <= S_GCH2;
        end
        S_GCH2: begin                           // a clock a cycle: how many RCLKSELs take it
            for (l = 0; l < LN; l = l + 1) begin
                ccnt = 3'd0;
                for (bk = 0; bk < 4; bk = bk + 1)
                    if (gsi[2:0] >= gr[l][bk][6:4] && gsi < ge[l][bk])
                        ccnt = ccnt + 3'd1;
                if (ccnt > cmax[l]) begin cmax[l] <= ccnt; ca[l] <= gsi[2:0]; cb[l] <= gsi[2:0]; end
                else if (ccnt == cmax[l] && ccnt != 3'd0) cb[l] <= gsi[2:0];
            end
            gsi <= gsi + 4'd1;
            if (gsi == 4'd7) begin
                gsi <= 4'd0;
                st  <= S_GCH25;
            end
        end
        S_GCH25: begin                          // the middle clock of the most taken
            for (l = 0; l < LN; l = l + 1)
                csr[l] <= ({1'b0, ca[l]} + {1'b0, cb[l]}) >> 1;   // (4 bits: clocks up to 7)
            st <= S_GCH3;
        end
        // The RCLKSEL most centred on that clock: the four candidates at once into gcv (each
        // {it takes the clock, how centred, its run's length}), then one a cycle off its low
        // end (constant indices only: GowinSynthesis got the variable ones wrong here).
        S_GCH3: begin
            for (l = 0; l < LN; l = l + 1) begin
                if (gsi == 4'd0) begin
                    for (kk = 0; kk < 4; kk = kk + 1) begin
                        dda = {1'b0, csr[l], 1'b1};
                        ddb = {2'b00, gr[l][kk][6:4]} + {1'b0, ge[l][kk]};
                        dd  = (dda >= ddb) ? dda - ddb : ddb - dda;
                        gcv[l][10 * kk +: 10] <= {csr[l] >= gr[l][kk][6:4] && {1'b0, csr[l]} < ge[l][kk],
                                                  dd, gr[l][kk][3:0]};
                    end
                    kb_n[l] <= gr[l][0][3:0] + gr[l][1][3:0] + gr[l][2][3:0] + gr[l][3][3:0];
                end else begin                  // RCLKSEL gsi - 1
                    if (gcv[l][9] && (gcv[l][8:4] < dbest[l] ||
                                      (gcv[l][8:4] == dbest[l] && gcv[l][3:0] > lbest[l]))) begin
                        dbest[l] <= gcv[l][8:4]; lbest[l] <= gcv[l][3:0];
                        kb_s[l]  <= {1'b0, csr[l], gsi[1:0] - 2'd1};
                    end
                    gcv[l] <= gcv[l] >> 10;
                end
            end
            gsi <= gsi + 4'd1;
            if (gsi == 4'd4) st <= S_KEND;
        end
        S_KEND: begin                           // the next DQS position (the row closed first)
            // the best so far: the longest run, or as long and nearer the nominal position
            for (l = 0; l < LN; l = l + 1) begin
                bst_n[l][ki] <= kb_n[l];
                bst_s[l][ki] <= kb_s[l];
                if (ki == 0 || kb_n[l] > ksn[l] || (kb_n[l] == ksn[l] && kdist(ki) < kdist(ksel[l]))) begin
                    ksel[l]  <= ki;
                    ksn[l]   <= kb_n[l];
                    kss[l]   <= kb_s[l];
                    gbest[l] <= gcur[l];
                end
            end
            st_after <= (ki == KN - 1) ? S_SEL3 : S_K;
            ki <= ki + 3'd1;
            st <= S_PRE;
            st_ret <= S_WAIT;
        end
        // per lane: the DQS position chosen (S_KEND), the middle of its gate run
        S_SEL3: begin
            for (l = 0; l < LN; l = l + 1) begin
                sq[l] <= S0C - KN / 2 + ksel[l];
                gq[l] <= kss[l];
            end
            fin <= 1'b1;
            setc(2);
            st  <= S_K;
        end

        // ------------------------------------------------ the read delay
        // DQSR90's delay (the DLL's step, then moved with RMOVE) swept from -RS to RS steps;
        // each offset read as a gate position is (two READs back to back, CAL_RD times).
        // Its burst must come in whole, at the same LAT, OFF and with the same first beat as
        // at the offsets next to it: per lane the longest such run is kept, and its middle.
        // At its ends, either the DQ eye closes or the DQS FIFOs start reading a clock
        // earlier or later: the middle keeps away from both.
        S_RS0: begin
            rsp <= 2'd1;
            rsi <= 7'd0;
            for (l = 0; l < LN; l = l + 1) begin
                rs_rn[l] <= 7'd0; rs_bn[l] <= 7'd0; rs_bs[l] <= 7'd0; rs_pk[l] <= 12'hFFF;
                rmc[l] <= RS;
            end
            rdir <= {LN{1'b1}};                 // (to -RS)
            st <= S_RLD;
            setc(2);
        end
        S_RLD: begin                            // the DLL's step loaded, then the moves
            rloadn <= {LN{1'b0}};
            rmh <= 1'b0;
            if (cz) begin
                rloadn <= {LN{1'b1}};
                setc(2);
                st  <= S_RMV;
            end
        end
        S_RMV: if (cz) begin              // a step a lane still has, a falling edge each
            rmh <= ~rmh;
            for (l = 0; l < LN; l = l + 1)
                if (rmc[l] != 0) begin
                    rmove[l] <= ~rmh;
                    if (rmh) rmc[l] <= rmc[l] - 7'd1;
                end else
                    rmove[l] <= 1'b0;
            rmore = 1'b0;
            for (l = 0; l < LN; l = l + 1)
                if (rmc[l] > 7'd1) rmore = 1'b1;
            if (rmh && !rmore) begin
                setc(3);
                st  <= S_G;                     // (a try at the gate position chosen)
            end
        end
        S_RSE: begin                            // an offset's verdict
            for (l = 0; l < LN; l = l + 1) begin
                if (tp[l] && rs_pk[l] == {m0[l][6:0], mv0[l]}) begin
                    rs_rn[l] <= rs_rn[l] + 7'd1;
                    if (rs_rn[l] + 7'd1 > rs_bn[l]) begin
                        rs_bn[l] <= rs_rn[l] + 7'd1;
                        rs_bs[l] <= rs_rs[l];
                    end
                end else if (tp[l]) begin
                    rs_rs[l] <= rsi;
                    rs_rn[l] <= 7'd1;
                    if (rs_bn[l] == 7'd0) begin rs_bn[l] <= 7'd1; rs_bs[l] <= rsi; end
                end else
                    rs_rn[l] <= 7'd0;
                rs_pk[l] <= tp[l] ? {m0[l][6:0], mv0[l]} : 12'hFFF;
            end
            if (rsi == 2 * RS)
                st <= S_RSF;
            else begin                          // the next offset: reloaded, moved
                rsi  <= rsi + 7'd1;
                rtgt = rsi + 7'd1;
                for (l = 0; l < LN; l = l + 1)
                    rmc[l] <= (rtgt >= RS) ? rtgt - RS : RS - rtgt;
                rdir <= (rtgt >= RS) ? {LN{1'b0}} : {LN{1'b1}};
                setc(2);
                st  <= S_RLD;
            end
        end
        S_RSF: begin                            // per lane: the middle of the longest run
            for (l = 0; l < LN; l = l + 1) begin
                rtgt = (rs_bn[l] == 7'd0) ? RS : rs_bs[l] + rs_bn[l][6:1];
                rsd[l] <= rtgt - RS;
                rmc[l] <= (rtgt >= RS) ? rtgt - RS : RS - rtgt;
                rdir[l] <= (rtgt < RS);
            end
            rsp <= 2'd2;
            setc(2);
            st  <= S_RLD;                       // then the last try there (fin, rsp 2)
        end

        // ------------------------------------------------ the check
        S_V: if (cz) begin                // NV bursts written back to back (row open)
            cmd(2, C_WR, col_a(vi + 1), 0);
            w1  <= 1'b1;
            wd1 <= vpat(vi, vseed);
            wm1 <= {8*LN{1'b0}};
            vi  <= vi + 3'd1;
            if (vi == NV - 1) begin
                setc(D_WTR);
                st  <= S_VW;
                vi  <= 3'd0;
                rcv <= 4'd0;
                v_bad <= {LN{1'b0}};
            end
        end
        S_VW: if (cz) begin               // read back to back
            cmd(2, C_RD, col_a(vi + 1), 0);
            rhist[0] <= 1'b1;
            vi <= vi + 3'd1;
            if (vi == NV - 1) begin
                setc(20);
                st  <= S_VR;
            end
        end
        S_VR: begin
            vb_v <= rhist[lmax + 4'd1];
            vb_d <= burst;
            if (vb_v) begin
                vexp = vpat(rcv[2:0], vseed);
`ifdef DDR3_DEBUG
                $display("ddr3_ctrl: check burst %0d: %h expected %h", rcv, vb_d, vexp);
`endif
                for (l = 0; l < LN; l = l + 1)
                    for (kk = 0; kk < 8; kk = kk + 1)
                        if (vb_d[DW * kk + 8 * l +: 8] != vexp[DW * kk + 8 * l +: 8])
                            v_bad[l] <= 1'b1;
                rcv <= rcv + 4'd1;
            end
            if (cz) st <= S_VEND;
        end
        S_VEND: begin
`ifdef DDR3_DEBUG
            $display("ddr3_ctrl: check %0d bursts back, bad lanes %b; lat %0d %0d off %0d %0d sd %0d %0d sq %0d %0d gq %0d %0d",
                     rcv, v_bad, lat[0], lat[LN-1], off[0], off[LN-1], sd[0], sd[LN-1], sq[0], sq[LN-1], gq[0], gq[LN-1]);
`endif
            vseed <= vseed + 8'd1;
            if (v_bad == 0 && rcv == NV) begin
                cal_ok <= 1'b1;
                st_after <= S_RUN;
            end else if (tries == CAL_TRIES)
                st_after <= S_RUN;              // (cal_ok low: diag says what went wrong)
            else
                st_after <= S_WL;
            st_ret <= S_WAIT;
            st <= S_PRE;
        end

        // ------------------------------------------------ the row closed; a refresh if due
        S_PRE: if (cz && g_any == 0) begin
            cmd(0, C_PRE, 16'h0400, 0);         // all banks
            bopen <= {NB{1'b0}};
            setc(D_RP);                        // (tWR, tRTP: waited for by the tries)
            st  <= S_TRY;
        end
        S_TRY: if (cz) begin              // a refresh if due, then st_ret
            if (ref_due) begin
                cmd(0, C_REF, 16'd0, 0);
                ref_due <= 1'b0;
                setc(D_RFC);
                st  <= S_REF2;
            end else begin
                st <= st_ret;
                setc(0);
            end
        end
        S_REF2: if (cz) st <= st_ret;
        S_WAIT: if (cz) begin
            st <= st_after;
            if (st_after == S_RUN)
                cal_done <= 1'b1;
            if (st_after == S_WL) begin         // a new attempt
                setc(2);
            end
        end

        S_RUN: ;                                // (running: below)
        default: st <= S_LOCK;
        endcase

        // ------------------------------------------------ running (a register: not st's decode)
        if (running) begin
            // the addresses every cycle (a NOP ignores them): what a command there would take,
            // decided ahead of it (the decision then sets only CS, RAS, CAS, WE and BA)
            c_a[0 +: AW]      <= ref_due ? pre_all[AW-1:0] : r_a0;  // PRE all (and REF) / PRE / ACT
            c_a[2 * AW +: AW] <= hd_ca[AW-1:0];                     // READ / WRITE
            if (ref_due) begin
                if (bopen != 0) begin
                    if (r_allpre && r_any && &c_cs_n) begin
                        cmdn(0, C_PRE, 0);
                        bopen <= {NB{1'b0}};
                        for (k = 0; k < NB; k = k + 1)
                            c_act[k] <= D_RP - 1;
                    end
                end else if (r_allact && r_any && &c_cs_n) begin
                    cmdn(0, C_REF, 0);
                    g_any   <= D_RFC - 1;
                    ref_due <= 1'b0;
                    if (HOLD_REF && rhist == 16'd0 && !w1 && !w2 && !w3)
                        hold <= 1'b1;
                end
            end else if (hd_v && !hd_new && &c_cs_n && r_any) begin
                if (hd_hit) begin
                    if (r_col) begin
                        if (hd_we) begin
                            cmdn(2, C_WR, hd_bk);
                            w1  <= 1'b1;
                            wd1 <= hd_wd;
                            wm1 <= hd_wm;
                            if (c_pre[hd_bk] < D_WTP - 1) c_pre[hd_bk] <= D_WTP - 1;
                            g_rd <= D_WTR - 1;
                        end else begin
                            cmdn(2, C_RD, hd_bk);
                            rhist[0] <= 1'b1;
                            if (c_pre[hd_bk] < D_RTP - 1) c_pre[hd_bk] <= D_RTP - 1;
                            g_wr <= D_RTW - 1;
                        end
                        hd_v <= 1'b0;
                    end
                end else if (bopen[hd_bk]) begin
                    if (r_pre) begin
                        cmdn(0, C_PRE, hd_bk);
                        bopen[hd_bk] <= 1'b0;
                        if (c_act[hd_bk] < D_RP - 1) c_act[hd_bk] <= D_RP - 1;
                    end
                end else if (r_act) begin
                    cmdn(0, C_ACT, hd_bk);
                    bopen[hd_bk] <= 1'b1;
                    brow[hd_bk]  <= hd_row;
                    c_col[hd_bk] <= D_RCD - 1;
                    c_pre[hd_bk] <= D_RAS - 1;
                    c_act[hd_bk] <= D_RC - 1;
                    faw[0] <= 6'd0; faw[1] <= faw[0]; faw[2] <= faw[1]; faw[3] <= faw[2];
                end
            end
        end

        // write leveling: DQS low and driven from the MRS to its end, one pulse at a time
        if (st >= S_WLS && st <= S_WLX) begin
            dqs_oe <= {4*LN{1'b1}};
            dqs_d  <= (st == S_WLL && cz) ? {LN{8'b00000110}} : {8*LN{1'b0}};
            dq_oe  <= {4*LN{1'b0}};
        end

        if (!run_ok) begin
            st <= S_LOCK;
            phy_rst  <= 1'b1;
            lane_rst <= {LN{1'b1}};
            reset_n  <= 1'b0;
            cke <= 1'b0;
            odt <= 1'b0;
            c_a  <= {4*AW{1'b0}};
            c_ba <= {4*BANK_W{1'b0}};
            cal_done <= 1'b0;
            cal_ok   <= 1'b0;
            tries <= 4'd0;
            vseed <= 8'd0;
            ref_due <= 1'b0;
            rc <= REF_CYC;
            w1 <= 1'b0; w2 <= 1'b0; w3 <= 1'b0;
            c1 <= 1'b0; c2 <= 1'b0; c3 <= 1'b0;
            rhist <= 16'd0;
            g_rd <= 6'd0; g_wr <= 6'd0; g_any <= 6'd0;
            bopen <= {NB{1'b0}};
            hd_v <= 1'b0;
            for (k = 0; k < NB; k = k + 1) begin
                c_col[k] <= 6'd0; c_pre[k] <= 6'd0; c_act[k] <= 6'd0;
            end
            for (k = 0; k < 4; k = k + 1) faw[k] <= 6'h3F;
            for (l = 0; l < LN; l = l + 1) begin
                ws[l] <= 8'd0; gq[l] <= 6'd0; lat[l] <= 4'd8; off[l] <= 3'd0;
                sq[l] <= S0C; sd[l] <= S0C; ksel[l] <= 3'd0;
            end
            for (k = 1; k < 4; k = k + 1) begin
                sdqe[k] <= 8'h00; sqe[k] <= 8'h00; sqv[k] <= 8'h00;
            end
            rloadn <= {LN{1'b0}}; rmove <= {LN{1'b0}}; rdir <= {LN{1'b0}};
            rsp <= 2'd0;
            for (l = 0; l < LN; l = l + 1) begin
                rsd[l] <= 8'd0; rs_bn[l] <= 7'd0; rs_bs[l] <= 7'd0;
            end
        end
    end

    // ================================================================ diag
    // 0: {cal_ok, cal_done, 2'b0, tries[3:0], 8'b0, the DLL's step, the state}
    // per lane L (words 1 + 5L ...):
    //   +0: {WSTEP, write leveling's done, DQS position (ksel), 2'b0, sq, 2'b0, sd (clocks),
    //        4'b0, the gate position {clock, RCLKSEL}}
    //   +1: {LAT, OFF}
    //   +2: the good gate positions at the chosen DQS position (bit 4 clock + RCLKSEL)
    //   +3: the good gate positions at each DQS position (how many: 6 bits each)
    //   +4: {the read delay's offset (signed), its run's first offset (+ RS), its length}
    integer dl, dk;
    reg [29:0] bn5 [0:LN-1];
    always @* for (dl = 0; dl < LN; dl = dl + 1) begin
        bn5[dl] = 30'd0;
        for (dk = 0; dk < KN && dk < 5; dk = dk + 1) bn5[dl][6 * dk +: 6] = bst_n[dl][dk];
    end
    always @(posedge clk) begin
        diag <= 32'd0;
        if (diag_sel == 4'd0)
            diag <= {cal_ok, cal_done, 2'b00, tries, 8'd0, dll_step, 2'b00, st};
        for (dl = 0; dl < LN && dl < 3; dl = dl + 1) begin
            if (diag_sel == 1 + 5 * dl)
                diag <= {ws[dl], wl_done[dl], ksel[dl], 2'b00, sq[dl], 2'b00, sd[dl], 4'b0000, gq[dl]};
            if (diag_sel == 2 + 5 * dl)
                diag <= {lat[dl], 1'b0, off[dl], 24'd0};
            if (diag_sel == 3 + 5 * dl)
                diag <= gbest[dl];
            if (diag_sel == 4 + 5 * dl)
                diag <= {2'b00, bn5[dl]};
            if (diag_sel == 5 + 5 * dl)
                diag <= {rsd[dl], 1'b0, rs_bs[dl], 1'b0, rs_bn[dl], 8'd0};
        end
    end

endmodule
