// ddr3test.v - The DDR3 controller of rtl/ddr3 on the Tang Primer 20K (in its Dock), on
// its own: a tester in the place of its user, reporting on the console UART (the BL702's,
// 115200 8N1) and the LEDs
//
// Clocks: the 27 MHz oscillator -> rPLL: fclk 398.25 MHz (27 x 59 / 4, VCO 796.5 MHz), the
// DDR3's clock, and from its CLKOUTD a quarter of it, pclk (99.56 MHz), the controller's
// engine; a CLKDIV halves pclk into clk (49.78 MHz), the user's side and the tester (taken
// by the controller as unrelated to pclk).
//
// The tester, words of 128 bits (a burst):
//   CAL ok d0 d1 ... d10      the calibration: cal_ok and the eleven diag words (ddr3_ctrl.v)
//   ALIAS mmmmmmmm            the byte address bits that do not reach the memory: a burst
//                             written at 2^k lands on the one at 0 (bits 4-27 tried)
// then pass after pass over the memory there is (up to the first aliasing bit):
//   1. W: every burst written with a hash of its address and the pass;
//   2. R: read back and compared;
//   3. M: written again with another hash, with a byte mask that changes from burst to
//         burst (the bytes kept must still hold 1's), a burst per command, in an order
//         that jumps all over the memory (burst b at (b x C1 + s) mod the size: every
//         command another row and bank);
//   4. R: read back and compared, a burst per command, in another such order (C2).
//   P pppp W wwwwwwww R rrrrrrrr M mmmmmmmm Q qqqqqqqq E eeeeeeee F ffffffff
// the cycles (of clk) of each step, the words wrong in step 2 (E) and in step 4 (F); after
// errors, the first: its address, the bits wrong (OR of all), what was read and expected.
// Commands of LEN words (1 KB with 64).
//
// LEDs (the Dock's 2-5): heartbeat, ready, the last pass good, an error seen (held). S1
// (T10): reset, and a new calibration.

module ddr3test_core #(
    parameter UART_DIV = 432,               // 49.78 MHz / 115200
    parameter LEN      = 64,
    parameter AMAX     = 27,                // the highest address bit probed
    parameter T_RESET  = 200000000,
    parameter T_CKE    = 500000000,
    parameter DLL_FAST = 0,
    parameter RT_LO    = 10,
    parameter ROW_W    = 14,
    parameter TCK_PS   = 2511,
    parameter RR       = 0,                 // 1: steps 3 and 4 read again what step 1 wrote
    parameter DLL_CODE = "101",
    parameter DQ_DLY   = 6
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
    localparam AW = ROW_W + 3 + 10 - 3 + 4;  // byte address bits

    // ------------------------------------------------------------ the controller
    wire          ready, cal_ok, cmd_ready, wr_ready, rd_valid;
    reg           cmd_valid, cmd_we, wr_valid;
    reg  [AW-1:0] cmd_addr;
    reg  [7:0]    cmd_len;
    reg  [127:0]  wr_data;
    reg  [15:0]   wr_mask;
    wire [127:0]  rd_data;
    reg  [3:0]    diag_sel;
    wire [31:0]   diag;

    ddr3_gw2a #(.UW(128), .LEN_W(8), .ROW_W(ROW_W), .TCK_PS(TCK_PS), .T_RESET(T_RESET),
                .T_CKE(T_CKE), .DLL_FAST(DLL_FAST), .RT_LO(RT_LO), .DLL_CODE(DLL_CODE), .DQ_DLY(DQ_DLY)) ctl (
        .clk(clk), .rst(rst), .ready(ready), .cal_ok(cal_ok),
        .cmd_valid(cmd_valid), .cmd_ready(cmd_ready), .cmd_we(cmd_we), .cmd_addr(cmd_addr),
        .cmd_len(cmd_len), .wr_valid(wr_valid), .wr_ready(wr_ready), .wr_data(wr_data),
        .wr_mask(wr_mask), .rd_valid(rd_valid), .rd_data(rd_data),
        .diag_sel(diag_sel), .diag(diag), .pclk(pclk), .fclk(fclk),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n), .ddr_cas_n(ddr_cas_n), .ddr_we_n(ddr_we_n), .ddr_a(ddr_a),
        .ddr_ba(ddr_ba), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n)
    );

    // ------------------------------------------------------------ the UART
    reg        txs;
    reg  [7:0] txd;
    wire       txb;
    updp11_uart #(.DIV(UART_DIV)) uart (
        .clk(clk), .rst(rst), .spd(2'd0), .tx_start(txs), .tx_data(txd), .tx_busy(txb),
        .txd(uart_tx), .rxd(1'b1), .rx_valid(), .rx_data(), .rx_ferr()
    );
    reg  [8*100-1:0] msg;                   // text right-aligned; its non-null bytes go out
    reg  [6:0]       mi;
    reg              tguard;
    wire             msg_busy = (mi != 7'd0) || txb || tguard;
    function [7:0] hx(input [3:0] v); hx = (v < 4'd10) ? 8'h30 + v : 8'h37 + v; endfunction
    function [31:0] hx16(input [15:0] v);
        hx16 = {hx(v[15:12]), hx(v[11:8]), hx(v[7:4]), hx(v[3:0])};
    endfunction
    function [63:0] hx32(input [31:0] v); hx32 = {hx16(v[31:16]), hx16(v[15:0])}; endfunction

    // ------------------------------------------------------------ the patterns
    function [31:0] xs(input [31:0] v);
        reg [31:0] x;
        begin
            x = v;
            x = x ^ (x << 13); x = x ^ (x >> 17); x = x ^ (x << 5);
            x = x ^ (x << 13); x = x ^ (x >> 17); x = x ^ (x << 5);
            xs = x;
        end
    endfunction
    function [127:0] pat(input [23:0] b, input [31:0] sd);  // b: the burst
        pat = {xs({b, 2'd3, 6'h15} ^ sd), xs({b, 2'd2, 6'h2A} ^ sd),
               xs({b, 2'd1, 6'h15} ^ sd), xs({b, 2'd0, 6'h2A} ^ sd)};
    endfunction
    function [15:0] mk(input [23:0] b, input [15:0] p);     // 1: written
        mk = b[15:0] ^ {b[7:0], b[15:8]} ^ {p[3:0], p[7:4], p[11:8], p[15:12]} ^ 16'h5A3C;
    endfunction
    function [127:0] mix(input [127:0] o, input [127:0] n, input [15:0] m);
        integer j;
        begin
            for (j = 0; j < 16; j = j + 1)
                mix[8 * j +: 8] = m[j] ? n[8 * j +: 8] : o[8 * j +: 8];
        end
    endfunction

    reg  [15:0]  pass;
    // the orders of steps 3 and 4: bursts permuted (an odd multiplier, an offset, the size)
    function [24:0] perm(input [24:0] b, input [24:0] c, input [24:0] o, input [24:0] n);
        perm = (b * c + o) & (n - 1'b1);
    endfunction
    reg  [24:0]  bend;
    reg  [31:0]  sd1, sd2;
    always @(posedge clk) begin
        sd1 <= {pass, ~pass} ^ 32'h9E3779B9;
        sd2 <= {~pass, pass} ^ 32'h7F4A7C15;
    end

    // ------------------------------------------------------------ the tester
    localparam S_HELLO = 0, S_WAIT = 1, S_DIAG = 2, S_DIAG2 = 3, S_AL = 4, S_AL1 = 5, S_AL2 = 6,
               S_AL3 = 7, S_AL4 = 8, S_ALR = 9, S_PASS = 10, S_W = 11, S_WD = 12, S_R = 13,
               S_REP = 14, S_REP2 = 15, S_NEXT = 16;
    reg  [4:0]   st;
    reg  [1:0]   step;                      // 0 W, 1 R, 2 M, 3 R
    reg  [24:0]  ba;                        // the burst being given (commands); bend: the end
    reg  [24:0]  bw;                        // the burst whose data goes now (writes)
    reg  [24:0]  rb;                        // the burst read back next
    reg  [7:0]   wn;                        // a write command's words left
    reg  [4:0]   ak;                        // aliasing probe: the bit
    reg          az;                        //   writing the burst at 0
    function [24:0] lowest(input [31:0] m);
        integer q;
        reg [24:0] r;
        begin
            r = 25'd1 << (AMAX + 1 - 4);
            for (q = AMAX; q >= 4; q = q - 1)
                if (m[q]) r = 25'd1 << (q - 4);
            lowest = r;
        end
    endfunction
    reg  [31:0]  amask;
    reg  [3:0]   di;
    reg  [31:0]  cyc, t_w, t_r, t_m, t_q, e1, e2;
    reg  [127:0] bm, e_got, e_exp;
    reg  [24:0]  e_a;
    reg  [25:0]  beat = 0;
    reg          good, bad;
    assign led = {bad, good, ready, beat[25]};
    // the check, in three steps
    reg          v1, v2;
    reg  [127:0] d1, x1, df, d2, x2;
    reg  [24:0]  a1, a2;
    reg  [24:0]  wa0, wa1, ra_n;
    reg  [127:0] wd0, wd1n;
    reg  [15:0]  wk0, wk1;

    always @(posedge clk) begin
        beat <= beat + 1'b1;
        txs <= 1'b0; tguard <= 1'b0;
        cyc <= cyc + 1'b1;
        if (cmd_valid && cmd_ready) cmd_valid <= 1'b0;
        // the data of a write command
        if (wr_valid && wr_ready) begin
            bw <= bw + 1'b1;
            wn <= wn - 1'b1;
            if (wn == 8'd1) wr_valid <= 1'b0;
        end
        // the word now and the next one, both ready: wr_ready only picks (a short path)
        wa0 = (step == 2'd2 && !RR) ? perm(bw, 25'h0B504F3, {sd1[24:0]}, bend) : bw;
        wa1 = (step == 2'd2 && !RR) ? perm(bw + 25'd1, 25'h0B504F3, {sd1[24:0]}, bend) : bw + 25'd1;
        wd0 = (step == 2'd2) ? pat(wa0[23:0], sd2) : pat(wa0[23:0], sd1);
        wd1n = (step == 2'd2) ? pat(wa1[23:0], sd2) : pat(wa1[23:0], sd1);
        wk0 = (step == 2'd2) ? mk(wa0[23:0], pass) : 16'hFFFF;
        wk1 = (step == 2'd2) ? mk(wa1[23:0], pass) : 16'hFFFF;
        if (st == S_AL || st == S_AL1 || st == S_AL2) begin
            wr_data <= {4{az ? 8'hFF : {3'b000, ak}, 24'h5A5A5A}};
            wr_mask <= 16'hFFFF;
        end else begin
            wr_data <= (wr_valid && wr_ready) ? wd1n : wd0;
            wr_mask <= (wr_valid && wr_ready) ? wk1 : wk0;
        end
        // the reads back, checked in three steps
        ra_n = (step == 2'd3) ? perm(rb, 25'h1C6EF37, {sd2[24:0]}, bend) :
               (step == 2'd2 && RR) ? perm(rb, 25'h0B504F3, {sd1[24:0]}, bend) : rb;
        v1 <= rd_valid && st >= S_PASS; d1 <= rd_data; a1 <= ra_n;
        x1 <= (step == 2'd3 && !RR) ? mix(pat(ra_n[23:0], sd1), pat(ra_n[23:0], sd2), mk(ra_n[23:0], pass))
                                    : pat(ra_n[23:0], sd1);
        if (rd_valid) rb <= rb + 1'b1;
        v2 <= v1; df <= d1 ^ x1; d2 <= d1; x2 <= x1; a2 <= a1;
        if (v2 && df != 128'd0) begin
            if (e1 == 0 && e2 == 0) begin e_a <= a2; e_got <= d2; e_exp <= x2; end
            if (step == 2'd1) e1 <= e1 + 1'b1; else e2 <= e2 + 1'b1;
            bm <= bm | df;
        end

        if (rst) begin
            st <= S_HELLO; mi <= 0; pass <= 0; good <= 0; bad <= 0;
            cmd_valid <= 1'b0; wr_valid <= 1'b0; diag_sel <= 4'd0; step <= 2'd0;
        end else begin
            if (mi != 7'd0 && !txb && !tguard && !txs) begin
                if (msg[8 * (mi - 1) +: 8] != 8'd0) begin
                    txd <= msg[8 * (mi - 1) +: 8]; txs <= 1'b1; tguard <= 1'b1;
                end
                mi <= mi - 7'd1;
            end
            case (st)
            S_HELLO: begin
                msg <= {8'd13, 8'd10, "ddr3test: rtl/ddr3 on the Tang Primer 20K, DDR3 at 398.25 MHz",
                        8'd13, 8'd10};
                mi <= 7'd100; st <= S_WAIT;
            end
            S_WAIT: if (ready && !msg_busy) begin
                di <= 4'd0; diag_sel <= 4'd0; cyc <= 0;
                msg <= {"CAL ", hx(cal_ok)};
                mi <= 7'd100;
                st <= S_DIAG;
            end
            S_DIAG: if (cyc[3:0] == 4'hF && !msg_busy) begin       // (diag: settled by then)
                msg <= {" ", hx32(diag)};
                mi <= 7'd9;
                di <= di + 1'b1;
                diag_sel <= di + 1'b1;
                if (di == 4'd10) st <= S_DIAG2;
            end
            S_DIAG2: if (!msg_busy) begin
                msg <= {8'd13, 8'd10};
                mi <= 7'd2;
                ak <= 5'd4; amask <= 32'd0;
                st <= S_AL;
            end

            // ---- aliasing: 0 <- Z, 2^k <- k, read 0
            S_AL: if (!cmd_valid && !wr_valid) begin
                cmd_valid <= 1'b1; cmd_we <= 1'b1; cmd_addr <= 0; cmd_len <= 8'd1;
                wr_valid <= 1'b1; wn <= 8'd1; bw <= 0;
                az <= 1'b1;
                st <= S_AL1;
            end
            S_AL1: if (!cmd_valid && !wr_valid) begin
                az <= 1'b0;
                cmd_valid <= 1'b1; cmd_we <= 1'b1;
                cmd_addr <= {{(AW-1){1'b0}}, 1'b1} << ak; cmd_len <= 8'd1;
                wr_valid <= 1'b1; wn <= 8'd1;
                st <= S_AL2;
            end
            S_AL2: if (!cmd_valid && !wr_valid) begin
                cmd_valid <= 1'b1; cmd_we <= 1'b0; cmd_addr <= 0; cmd_len <= 8'd1;
                st <= S_AL3;
            end
            S_AL3: if (rd_valid) begin
                if (rd_data[31:24] == {3'b000, ak} && rd_data[23:0] == 24'h5A5A5A && ak != 5'd4)
                    amask[ak] <= 1'b1;
                st <= S_AL4;
            end
            S_AL4: begin
                if (ak == AMAX) st <= S_ALR;
                else begin ak <= ak + 1'b1; st <= S_AL; end
            end
            S_ALR: if (!msg_busy) begin
                msg <= {"ALIAS ", hx32(amask), 8'd13, 8'd10};
                mi <= 7'd100;
                bend <= lowest(amask);              // (the bursts below the first aliasing bit)
                st <= S_PASS;
            end

            // ---- a pass
            S_PASS: begin
                e1 <= 0; e2 <= 0; bm <= 0; cyc <= 0; step <= 2'd0;
                ba <= 0; bw <= 0; rb <= 0;
                st <= S_W;
            end
            S_W: begin                              // the commands of a step
                if (!cmd_valid && !wr_valid && ba != bend) begin
                    cmd_valid <= 1'b1;
                    cmd_we    <= RR ? (step == 2'd0) : !step[0];
                    if (step[1]) begin                  // one burst, somewhere
                        cmd_addr <= {(step == 2'd2) ? perm(ba, 25'h0B504F3, {sd1[24:0]}, bend)
                                                    : perm(ba, 25'h1C6EF37, {sd2[24:0]}, bend), 4'd0};
                        cmd_len  <= 8'd1;
                        ba <= ba + 1'b1;
                        if (step == 2'd2 && !RR) begin wr_valid <= 1'b1; wn <= 8'd1; end
                    end else begin
                        cmd_addr  <= {ba, 4'd0};
                        cmd_len   <= LEN;
                        ba <= ba + LEN;
                        if (RR ? (step == 2'd0) : !step[0]) begin wr_valid <= 1'b1; wn <= LEN; end
                    end
                end
                if (ba == bend && !cmd_valid && !wr_valid && ((RR ? step == 2'd0 : !step[0]) || rb == bend) &&
                    !v1 && !v2) begin
                    case (step)
                    2'd0: t_w <= cyc;
                    2'd1: t_r <= cyc;
                    2'd2: t_m <= cyc;
                    default: t_q <= cyc;
                    endcase
                    cyc <= 0; ba <= 0; bw <= 0; rb <= 0;
                    step <= step + 1'b1;
                    if (step == 2'd3) st <= S_REP;
                end
            end
            S_REP: if (!msg_busy) begin
                msg <= {"P ", hx16(pass), " W ", hx32(t_w), " R ", hx32(t_r), " M ", hx32(t_m),
                        " Q ", hx32(t_q), " E ", hx32(e1), " F ", hx32(e2), 8'd13, 8'd10};
                mi <= 7'd100;
                good <= (e1 == 0) && (e2 == 0);
                if (e1 != 0 || e2 != 0) bad <= 1'b1;
                st <= S_REP2;
            end
            S_REP2: if (!msg_busy) begin
                if (e1 != 0 || e2 != 0) begin
                    msg <= {"  @", hx32({e_a[23:0], 4'd0}), " B ", hx32(bm[127:96] | bm[95:64] | bm[63:32] | bm[31:0]),
                            " G ", hx32(e_got[31:0]), hx32(e_got[63:32]), " X ", hx32(e_exp[31:0]),
                            hx32(e_exp[63:32]), 8'd13, 8'd10};
                    mi <= 7'd100;
                end
                pass <= pass + 1'b1;
                st <= S_PASS;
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
    inout  wire [1:0]  ddr_dqs,
    inout  wire [1:0]  ddr_dqs_n
);
    wire fclk, pll_lock, pclk, clk;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2A-18C"),
        .IDIV_SEL(3), .FBDIV_SEL(58), .ODIV_SEL(2),     // 27 x 59 / 4 = 398.25 MHz, VCO 796.5
        .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
        .DYN_SDIV_SEL(4), .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll (                                             // CLKOUTD: a quarter, 99.56 MHz
        .CLKIN(clk27), .CLKOUT(fclk), .LOCK(pll_lock), .CLKOUTP(), .CLKOUTD(pclk), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0),
        .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    CLKDIV #(.DIV_MODE("2"), .GSREN("false")) div2 (            // 49.78 MHz
        .HCLKIN(pclk), .RESETN(pll_lock), .CALIB(1'b0), .CLKOUT(clk)
    );

    // reset: until the PLL locks, while S1 is pressed, and then 1024 cycles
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
    ddr3test_core core (
        .clk(clk), .pclk(pclk), .fclk(fclk), .rst(rst), .uart_tx(uart_tx), .led(led),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n), .ddr_cas_n(ddr_cas_n), .ddr_we_n(ddr_we_n), .ddr_a(ddr_a),
        .ddr_ba(ddr_ba), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n)
    );
endmodule
