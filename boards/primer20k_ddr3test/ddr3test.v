// ddr3test.v - Standalone test of the Tang Primer 20K's DDR3 (no CPU): the
// controller and its PHY (rtl/periph/updp11_ddr3.v, updp11_ddr3_phy.v) as the SoC
// will have them, and a tester in their place of the clients
//
// Clocks: the 27 MHz oscillator -> rPLL, 405 MHz (27 x 15; VCO 810 MHz): fclk,
// the DDR3's clock, and a quarter of it straight from CLKOUTD: pclk, 101.25 MHz,
// the controller's engine (the IO logic needs it from the PLL itself: through a
// CLKDIV the DQS FIFOs read wrong on the board). A CLKDIV halves pclk into clk,
// 50.625 MHz, the front end and the tester (the CPU's clock in the SoC), some
// ns apart from pclk: updp11_ddr3 takes the two as unrelated.
//
// After the calibration, a line on the console UART (115200 8N1):
//   CAL L0 aaaa bbbb cccc L1 aaaa bbbb cccc DLL ss
// with each lane's three words of cal_info (updp11_ddr3's header: A 8xxx and a
// 7 in bits 14-12 when it went well) and the DLL's step. Then, pass after pass:
//   1. the cache's port: every 16-byte line of the TEST_AW bits (256 MB) written,
//      then read back and compared; each 16-bit word holds its own address
//      (mixed with the pass), so lines that land on others are seen too;
//   2. the blitter's port: the first 8 MB (or all, if less) written in runs of
//      256 32-bit words, with a byte mask that changes from word to word (the
//      kept bytes must still hold step 1's), then read back in runs by the
//      video's and the sound's ports, one run each in turn.
// With DUMP, the words the calibration's tries read come next (one line each):
//   p tt w llllllllllllllll hhhhhhhhhhhhhhhh
// the phase (1: the gate sweep, 2: WSTEP's), the try, the word after the READ,
// and the word's eight beats of lane 0 and of lane 1 (bytes, beat 0 first; the
// ramp is 40, 41... on lane 0 and C0, C1... on lane 1).
// Each pass, a line:
//   P nnnn CW xxxxxxxx CR xxxxxxxx CE xxxxxxxx BW xxxxxxxx BR xxxxxxxx BE xxxxxxxx
// the cycles (of clk) of each write and read and the errors found (hex), and
// after one with errors, the first of each port: the address (of the 16-bit
// word; of the 32-bit word for the runs), what was read and what was expected.
//
// LEDs (the Dock's 2-5): heartbeat, calibrated, the last pass good, an error
// seen (held until reset). S1: reset (and a new calibration).

module ddr3test_core #(
    parameter TEST_AW  = 28,                // byte address bits tested
    parameter UART_DIV = 439,               // 50.625 MHz / 115200
    parameter INIT_RST = 20250,
    parameter INIT_CKE = 50625,
    parameter DLL_FAST = 0,
    parameter DUMP     = 1,                 // the calibration's words on the UART
    parameter WS_N     = 1,                 // WSTEP sweep's tries (on the board WSTEP stays 0: moving it
                                            // on the fly upsets the writes)
    parameter TRY_RST  = 1                  // the lanes reset before each try (a new RCLKSEL upsets the read clock)
) (
    input  wire        clk,
    input  wire        pclk,
    input  wire        fclk,
    input  wire        rst,                 // (clk)
    output wire        uart_tx,
    output wire [3:0]  led,

    output wire        ddr_ck,
    output wire        ddr_ck_n,
    output wire        ddr_cke,
    output wire        ddr_cs_n,
    output wire        ddr_ras_n,
    output wire        ddr_cas_n,
    output wire        ddr_we_n,
    output wire [13:0] ddr_a,
    output wire [2:0]  ddr_ba,
    output wire        ddr_odt,
    output wire        ddr_reset_n,
    output wire [1:0]  ddr_dm,
    inout  wire [15:0] ddr_dq,
    inout  wire [1:0]  ddr_dqs,
    inout  wire [1:0]  ddr_dqs_n
);

    // ---------------------------------------------------- the controller
    wire        ready, busy, wnext, rvalid;
    reg         start, we;
    reg  [27:0] addr;
    wire [15:0] wdata;
    wire [15:0] rdata;
    reg         v_req, a_req, b_req;
    reg  [20:0] r_addr;                     // (the three runs' address and length)
    reg  [9:0]  r_len;
    wire        v_busy, a_busy, b_busy, v_rvalid, a_rvalid, b_rvalid, b_wnext;
    wire [31:0] v_rdata, a_rdata, b_rdata, b_wdata;
    wire [3:0]  b_wmask;
    wire [95:0] cal;
    wire [12:0] cal_dbg;

    wire        dll_rst, phy_rst, lane_rst, p_cke, p_odt, p_reset_n, dll_lock;
    wire [3:0]  p_cs, p_ras, p_cas, p_we, p_dqsoe;
    wire [7:0]  p_dqoe, p_dqsd, p_gate, dll_step;
    wire [55:0] p_a;
    wire [11:0] p_ba;
    wire [127:0] p_wd, p_rd;
    wire [15:0] p_wm, p_wstep;
    wire [5:0]  p_rcs;
    wire [1:0]  p_hold, p_rburst, p_rvalid;

    updp11_ddr3 #(.AW(28), .INIT_RST(INIT_RST), .INIT_CKE(INIT_CKE), .WS_N(WS_N), .TRY_RST(TRY_RST)) ctl (
        .clk(clk), .pclk(pclk), .rst(rst), .ready(ready),
        .busy(busy), .start(start), .we(we), .addr(addr), .wdata(wdata), .wnext(wnext),
        .rdata(rdata), .rvalid(rvalid),
        .v_req(v_req), .v_addr(r_addr), .v_len(r_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .a_req(a_req), .a_addr(r_addr), .a_len(r_len), .a_busy(a_busy), .a_rdata(a_rdata),
        .a_rvalid(a_rvalid),
        .b_req(b_req), .b_we(1'b1), .b_addr(r_addr), .b_len(r_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .cal_info(cal), .cal_dbg(cal_dbg),
        .dll_rst(dll_rst), .phy_rst(phy_rst), .lane_rst(lane_rst), .cmd_cs_n(p_cs), .cmd_ras_n(p_ras),
        .cmd_cas_n(p_cas), .cmd_we_n(p_we), .cmd_a(p_a), .cmd_ba(p_ba), .cke(p_cke),
        .odt(p_odt), .reset_n(p_reset_n), .wd(p_wd), .wm(p_wm), .dq_oe(p_dqoe),
        .dqs_d(p_dqsd), .dqs_oe(p_dqsoe), .rd(p_rd), .rd_gate(p_gate), .rclksel(p_rcs),
        .wstep(p_wstep), .hold(p_hold), .rburst(p_rburst), .dll_lock(dll_lock)
    );

    updp11_ddr3_phy #(.DLL_FAST(DLL_FAST)) phy (
        .pclk(pclk), .fclk(fclk), .dll_rst(dll_rst), .rst(phy_rst), .lane_rst(lane_rst),
        .cmd_cs_n(p_cs), .cmd_ras_n(p_ras), .cmd_cas_n(p_cas), .cmd_we_n(p_we), .cmd_a(p_a),
        .cmd_ba(p_ba), .cke(p_cke), .odt(p_odt), .reset_n(p_reset_n),
        .wd(p_wd), .wm(p_wm), .dq_oe(p_dqoe), .dqs_d(p_dqsd), .dqs_oe(p_dqsoe),
        .rd(p_rd), .rd_gate(p_gate), .rclksel(p_rcs), .wstep(p_wstep), .hold(p_hold),
        .rburst(p_rburst), .rvalid(p_rvalid), .dll_lock(dll_lock), .dll_step(dll_step),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n), .ddr_cas_n(ddr_cas_n), .ddr_we_n(ddr_we_n), .ddr_a(ddr_a),
        .ddr_ba(ddr_ba), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n)
    );

    // ---------------------------------------------------------- the UART
    reg        txs;
    reg  [7:0] txd;
    wire       txb;
    updp11_uart #(.DIV(UART_DIV)) uart (
        .clk(clk), .rst(rst), .tx_start(txs), .tx_data(txd), .tx_busy(txb), .txd(uart_tx),
        .rxd(1'b1), .rx_valid(), .rx_data(), .rx_ferr()
    );
    // a message: text right-aligned in msg; its non-null bytes go out from the highest
    reg  [8*96-1:0] msg;
    reg  [6:0]      mi;                     // next byte + 1 (0: nothing to send)
    reg             tguard;
    wire            msg_busy = (mi != 7'd0) || txb || tguard;
    function [7:0] hx(input [3:0] v);
        hx = (v < 4'd10) ? 8'h30 + v : 8'h37 + v;
    endfunction
    function [31:0] hx16(input [15:0] v);
        hx16 = {hx(v[15:12]), hx(v[11:8]), hx(v[7:4]), hx(v[3:0])};
    endfunction
    function [63:0] hx32(input [31:0] v);
        hx32 = {hx16(v[31:16]), hx16(v[15:0])};
    endfunction

    // ------------------------------------- the calibration's words (DUMP)
    // every word a try looks at, with its tag, as long as there is room
    reg  [139:0] dmem [0:2047];
    reg  [10:0]  dn = 11'd0;
    reg          dfull = 1'b0, rst_p = 1'b1;
    always @(posedge pclk) begin
        rst_p <= rst;
        if (rst_p) begin
            dn <= 11'd0; dfull <= 1'b0;
        end else if (cal_dbg[12] && !dfull) begin
            dmem[dn] <= {cal_dbg[11:0], p_rd};
            dn <= dn + 11'd1;
            if (dn == 11'd2047) dfull <= 1'b1;
        end
    end
    reg  [10:0]  da;
    reg  [139:0] dq;
    always @(posedge clk)
        dq <= dmem[da];
    function [127:0] lane_hex(input [127:0] w, input integer ln);
        integer b;
        begin
            for (b = 0; b < 8; b = b + 1)
                lane_hex[16 * (7 - b) +: 16] = {hx(w[16 * b + 8 * ln + 4 +: 4]), hx(w[16 * b + 8 * ln +: 4])};
        end
    endfunction

    // ------------------------------------------------------ the patterns
    // a 16-bit word: its address (27 bits) folded, and the pass's seed
    function [15:0] pat(input [26:0] wa, input [15:0] sd);
        pat = wa[15:0] ^ {wa[26:16], wa[26:22]} ^ sd;
    endfunction
    reg  [15:0] pass;
    wire [15:0] sd  = {pass[7:0], pass[7:0]} ^ {16{pass[0]}};
    wire [15:0] sd2 = sd ^ 16'h5AA5;
    // the runs: 32-bit word w (of the first 8 MB)
    function [31:0] old32(input [20:0] w, input [15:0] s);
        old32 = {pat({5'd0, w, 1'b1}, s), pat({5'd0, w, 1'b0}, s)};
    endfunction
    function [3:0] mask4(input [20:0] w, input [3:0] p);        // 1: the byte kept
        mask4 = w[3:0] ^ w[7:4] ^ p;
    endfunction
    function [31:0] exp32(input [20:0] w, input [15:0] s, input [15:0] s2, input [3:0] p);
        reg [31:0] o, n;
        reg [3:0] m;
        integer j;
        begin
            o = old32(w, s);
            n = old32(w, s2);
            m = mask4(w, p);
            for (j = 0; j < 4; j = j + 1)
                exp32[8 * j +: 8] = m[j] ? o[8 * j +: 8] : n[8 * j +: 8];
        end
    endfunction

    localparam [27:0] C_END = 28'd1 << TEST_AW;                      // bytes
    localparam [21:0] B_END = (TEST_AW >= 23) ? 22'd1 << 21 : 22'd1 << (TEST_AW - 2);   // 32-bit words
    localparam [9:0]  RL    = (B_END >= 22'd256) ? 10'd256 : B_END[9:0];

    // ------------------------------------------------------- the tester
    localparam S_HELLO = 0, S_WAIT = 1, S_CAL = 2, S_CW = 3, S_CW2 = 4, S_CW3 = 5,
               S_CR = 6, S_CR2 = 7, S_CR3 = 8, S_BW = 9, S_BW2 = 10, S_BW3 = 11,
               S_BR = 12, S_BR2 = 13, S_BR3 = 14, S_REP = 15, S_REP2 = 16,
               S_D0 = 17, S_D1 = 18, S_D2 = 19;
    reg  [4:0]  st;
    reg  [27:0] la;                         // the line (bytes)
    reg  [2:0]  idx;                        // the line's word being given / checked
    reg         wn1;
    reg  [21:0] bw;                         // the run (32-bit words)
    reg  [9:0]  bi;
    reg         rp;                         // read by the video (0) or the sound (1)
    reg  [31:0] cyc, t_cw, t_cr, t_bw, t_br, e_c, e_b;
    reg  [31:0] ce_a, be_a, be_got, be_exp;
    reg  [15:0] cm;                         // the bits found wrong (cache's port)
    reg  [31:0] bm;                         // (the runs)
    reg  [7:0]  ci;                         // the line's words found wrong
    reg  [15:0] ce_got, ce_exp;
    reg  [25:0] beat = 26'd0;
    reg         good, bad;

    assign wdata   = pat({la[27:4], idx}, sd);
    assign b_wdata = old32(bw[20:0] + bi, sd2);
    assign b_wmask = mask4(bw[20:0] + bi, pass[3:0]);
    assign led     = {bad, good, ready, beat[25]};

    wire        rv   = rp ? a_rvalid : v_rvalid;
    wire [31:0] rv_d = rp ? a_rdata : v_rdata;
    wire [31:0] rv_e = exp32(bw[20:0] + bi, sd, sd2, pass[3:0]);

    always @(posedge clk) begin
        beat   <= beat + 26'd1;
        txs    <= 1'b0;
        tguard <= 1'b0;
        start  <= 1'b0;
        v_req  <= 1'b0;
        a_req  <= 1'b0;
        b_req  <= 1'b0;
        cyc    <= cyc + 32'd1;
        wn1    <= wnext;
        if (wn1) idx <= idx + 3'd1;
        if (rst) begin
            st <= S_HELLO; mi <= 7'd0; pass <= 16'd0; good <= 1'b0; bad <= 1'b0;
        end else begin
            // ---- the UART: one byte at a time
            if (mi != 7'd0 && !txb && !tguard && !txs) begin
                if (msg[8 * (mi - 1) +: 8] != 8'd0) begin
                    txd <= msg[8 * (mi - 1) +: 8]; txs <= 1'b1; tguard <= 1'b1;
                end
                mi <= mi - 7'd1;
            end

            case (st)
            S_HELLO: begin
                msg <= {8'd13, 8'd10, "ddr3test: Tang Primer 20K, DDR3 at 405 MHz", 8'd13, 8'd10};
                mi  <= 7'd96;
                st  <= S_WAIT;
            end
            S_WAIT: if (ready && !msg_busy) begin
                msg <= {"CAL L0 ", hx16(cal[15:0]), " ", hx16(cal[31:16]), " ", hx16(cal[47:32]),
                        " L1 ", hx16(cal[63:48]), " ", hx16(cal[79:64]), " ", hx16(cal[95:80]),
                        " DLL ", hx(dll_step[7:4]), hx(dll_step[3:0]), 8'd13, 8'd10};
                mi  <= 7'd96;
                da  <= 11'd0;
                st  <= (DUMP && dn != 11'd0) ? S_D0 : S_CAL;
            end

            // ---- the calibration's words
            S_D0: st <= S_D1;                           // (dq: da's)
            S_D1: st <= S_D2;
            S_D2: if (!msg_busy) begin
                msg <= {hx({2'b00, dq[139:138]}), " ", hx({2'b00, dq[137:136]}), hx(dq[135:132]), " ",
                        hx(dq[131:128]), " ", lane_hex(dq[127:0], 0), " ", lane_hex(dq[127:0], 1),
                        8'd13, 8'd10};
                mi  <= 7'd96;
                da  <= da + 11'd1;
                st  <= (da + 11'd1 == dn || dfull && da == 11'd2047) ? S_CAL : S_D0;
            end

            S_CAL: begin
                la <= 28'd0; e_c <= 32'd0; e_b <= 32'd0; cyc <= 32'd0;
                cm <= 16'd0; bm <= 32'd0; ci <= 8'd0;
                st <= S_CW;
            end

            // ---- 1. the cache's port: write every line, then read them back
            S_CW: if (!busy) begin
                start <= 1'b1; we <= 1'b1; addr <= la; idx <= 3'd0;
                st <= S_CW2;
            end
            S_CW2: st <= S_CW3;                         // (busy now up)
            S_CW3: if (!busy) begin
                if (la + 28'd16 == C_END) begin
                    t_cw <= cyc; cyc <= 32'd0; la <= 28'd0;
                    st <= S_CR;
                end else begin
                    la <= la + 28'd16;
                    st <= S_CW;
                end
            end
            S_CR: if (!busy) begin
                start <= 1'b1; we <= 1'b0; addr <= la; idx <= 3'd0;
                st <= S_CR2;
            end
            S_CR2: st <= S_CR3;
            S_CR3: begin
                if (rvalid) begin
                    if (rdata != pat({la[27:4], idx}, sd)) begin
                        if (e_c == 32'd0) begin
                            ce_a <= {5'd0, la[27:4], idx}; ce_got <= rdata;
                            ce_exp <= pat({la[27:4], idx}, sd);
                        end
                        e_c <= e_c + 32'd1;
                        cm  <= cm | (rdata ^ pat({la[27:4], idx}, sd));
                        ci[idx] <= 1'b1;
                    end
                    idx <= idx + 3'd1;
                end
                if (!busy && !rvalid) begin
                    if (la + 28'd16 == C_END) begin
                        t_cr <= cyc; cyc <= 32'd0; bw <= 22'd0; bi <= 10'd0;
                        st <= S_BW;
                    end else begin
                        la <= la + 28'd16;
                        st <= S_CR;
                    end
                end
            end

            // ---- 2. the runs: the blitter writes with masks, the video and the sound read
            S_BW: if (!b_busy) begin
                b_req <= 1'b1; r_addr <= bw[20:0]; r_len <= RL; bi <= 10'd0;
                st <= S_BW2;
            end
            S_BW2: st <= S_BW3;
            S_BW3: begin
                if (b_wnext) bi <= bi + 10'd1;
                if (!b_busy) begin
                    if (bw + RL == B_END) begin
                        t_bw <= cyc; cyc <= 32'd0; bw <= 22'd0; rp <= 1'b0;
                        st <= S_BR;
                    end else begin
                        bw <= bw + RL;
                        st <= S_BW;
                    end
                end
            end
            S_BR: if (!v_busy && !a_busy) begin
                if (rp) a_req <= 1'b1; else v_req <= 1'b1;
                r_addr <= bw[20:0]; r_len <= RL; bi <= 10'd0;
                st <= S_BR2;
            end
            S_BR2: st <= S_BR3;
            S_BR3: begin
                if (rv) begin
                    if (rv_d != rv_e) begin
                        if (e_b == 32'd0) begin
                            be_a <= {11'd0, bw[20:0] + bi}; be_got <= rv_d; be_exp <= rv_e;
                        end
                        e_b <= e_b + 32'd1;
                        bm  <= bm | (rv_d ^ rv_e);
                    end
                    bi <= bi + 10'd1;
                end
                if (!(rp ? a_busy : v_busy) && !rv) begin
                    rp <= ~rp;
                    if (bw + RL == B_END) begin
                        t_br <= cyc;
                        st <= S_REP;
                    end else begin
                        bw <= bw + RL;
                        st <= S_BR;
                    end
                end
            end

            // ---- the pass's line, and its first errors
            S_REP: if (!msg_busy) begin
                msg <= {"P ", hx16(pass), " CW ", hx32(t_cw), " CR ", hx32(t_cr), " CE ", hx32(e_c),
                        " BW ", hx32(t_bw), " BR ", hx32(t_br), " BE ", hx32(e_b), 8'd13, 8'd10};
                mi  <= 7'd96;
                good <= (e_c == 32'd0) && (e_b == 32'd0);
                if (e_c != 32'd0 || e_b != 32'd0) bad <= 1'b1;
                st  <= S_REP2;
            end
            S_REP2: if (!msg_busy) begin
                if (e_c != 32'd0 || e_b != 32'd0) begin
                    msg <= {"  C @", hx32(ce_a), " ", hx16(ce_got), " ", hx16(ce_exp),
                            "  B @", hx32(be_a), " ", hx32(be_got), " ", hx32(be_exp),
                            " M ", hx16(cm), " ", hx32(bm), " I ", hx(ci[7:4]), hx(ci[3:0]), 8'd13, 8'd10};
                    mi  <= 7'd96;
                end
                pass <= pass + 16'd1;
                st   <= S_CAL;
            end
            default: st <= S_HELLO;
            endcase
        end
    end

endmodule


// The board: clocks and reset around ddr3test_core
module ddr3test (
    input  wire        clk27,
    input  wire        s1_n,
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [3:0]  led_n,

    output wire        ddr_ck,
    output wire        ddr_ck_n,
    output wire        ddr_cke,
    output wire        ddr_cs_n,
    output wire        ddr_ras_n,
    output wire        ddr_cas_n,
    output wire        ddr_we_n,
    output wire [13:0] ddr_a,
    output wire [2:0]  ddr_ba,
    output wire        ddr_odt,
    output wire        ddr_reset_n,
    output wire [1:0]  ddr_dm,
    inout  wire [15:0] ddr_dq,
    inout  wire [1:0]  ddr_dqs                // (with DQS# by the .cst's SSTL15D pairs)
);
    wire [1:0] ddr_dqs_n;                   // (the PHY's DQS# for the simulations: unused here)
    wire fclk, pll_lock, pclk, clk;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2A-18C"),
        .IDIV_SEL(0), .FBDIV_SEL(14), .ODIV_SEL(2),     // 27 x 15 = 405 MHz, VCO 810 MHz
        .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
        .DYN_SDIV_SEL(4), .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll (                                             // CLKOUTD: 405 / 4 = 101.25 MHz
        .CLKIN(clk27), .CLKOUT(fclk), .LOCK(pll_lock), .CLKOUTP(), .CLKOUTD(pclk), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0),
        .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    // pclk straight from the PLL, as the IO logic needs it (from a CLKDIV, the DQS
    // blocks' FIFOs read wrong on the board); clk from it through a CLKDIV, some ns
    // later
    CLKDIV #(.DIV_MODE("2"), .GSREN("false")) div2 (            // 50.625 MHz
        .HCLKIN(pclk), .RESETN(pll_lock), .CALIB(1'b0), .CLKOUT(clk)
    );

    // reset: until the PLL locks, while S1 is pressed, and then for 1024 cycles
    reg [2:0]  s1_s = 3'b000;
    reg [10:0] rcnt = 11'd0;
    reg        rst  = 1'b1;
    always @(posedge clk) begin
        s1_s <= {s1_s[1:0], ~s1_n};
        if (!pll_lock || s1_s[2]) begin
            rcnt <= 11'd0;
            rst  <= 1'b1;
        end else if (!rcnt[10]) begin
            rcnt <= rcnt + 11'd1;
            rst  <= 1'b1;
        end else
            rst  <= 1'b0;
    end

    wire [3:0] led;
    assign led_n = ~led;
    ddr3test_core #(.TEST_AW(27)) core (
        .clk(clk), .pclk(pclk), .fclk(fclk), .rst(rst), .uart_tx(uart_tx), .led(led),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n), .ddr_cas_n(ddr_cas_n), .ddr_we_n(ddr_we_n), .ddr_a(ddr_a),
        .ddr_ba(ddr_ba), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n)
    );
endmodule
