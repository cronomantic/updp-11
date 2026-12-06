// ddr3_gw2a.v - A DDR3 SDRAM controller for Gowin's GW2A FPGAs: the user's interface
// (on the user's clock), the queues across to the engine's clock, the engine
// (ddr3_ctrl.v) and the pins (ddr3_gw2a_phy.v). See README.md in this directory.
//
// The user's side, on clk (any clock, unrelated to pclk):
//   - A command: cmd_valid with cmd_we, cmd_addr (a byte address: its low bits below a
//     word of UW bits are ignored) and cmd_len (words of UW bits, 1 or more), taken in
//     the cycle cmd_ready is high too. The memory's bursts are 8 x DW bits (16 bytes for
//     a x16 DDR3); a command is cut into them (the first and the last may be partial).
//   - A write takes its cmd_len words from wr_data, in order, each in a cycle with
//     wr_valid and wr_ready high; wr_mask has a bit per byte (1: write it). wr_ready
//     only rises after the command is taken.
//   - A read gives its words in rd_data, in order, in cycles with rd_valid high (one a
//     cycle at most, with no way to hold them back). Reads and writes are done in the
//     order of their commands; a read after a write sees what it wrote.
//   - ready: the calibration is over (cal_ok: and it went well; diag tells how).
//     diag_sel picks a 32-bit word of the results (ddr3_ctrl.v); they are static once
//     ready is high.

module ddr3_gw2a #(
    parameter UW       = 32,                // user's word: 16, 32, 64 or 128 bits (<= 8 x DW)
    parameter LEN_W    = 8,                 // bits of cmd_len
    parameter DW       = 16,
    parameter AW       = 14,                // address pins
    parameter ROW_W    = 14,
    parameter COL_W    = 10,
    parameter BANK_W   = 3,
    parameter TCK_PS   = 2500,
    parameter CL       = 6,
    parameter CWL      = 5,
    parameter T_RCD    = 13750,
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
    parameter T_RESET  = 200000000,
    parameter T_CKE    = 500000000,
    parameter DRIVE    = 0,
    parameter RTT_NOM  = 3'b011,
    parameter RTT_WR   = 2'b00,
    parameter ODT_ON   = 1,
    parameter CMD_DLY  = 40,
    parameter DQ_DLY   = 6,
    parameter WS_MAX   = 255,
    parameter S0       = 10,
    parameter KN       = 5,
    parameter RT_LO    = 10,
    parameter NG       = 32,
    parameter CAL_RD   = 2,
    parameter RS       = 32,
    parameter HOLD_REF = 0,
    parameter DLL_CODE = "101",
    parameter DLL_FAST = 0,
    parameter RQ_AB    = 3,                 // read bursts in flight: 2^RQ_AB
    // (derived: leave as it is) byte address bits: the burst's (DW bytes), column bits
    // above it, bank, row
    parameter ADDR_W   = ROW_W + BANK_W + COL_W - 3 + $clog2(DW)
) (
    // the user's side
    input  wire              clk,
    input  wire              rst,
    output wire              ready,
    output wire              cal_ok,
    input  wire              cmd_valid,
    output wire              cmd_ready,
    input  wire              cmd_we,
    input  wire [ADDR_W-1:0] cmd_addr,
    input  wire [LEN_W-1:0]  cmd_len,
    input  wire              wr_valid,
    output wire              wr_ready,
    input  wire [UW-1:0]     wr_data,
    input  wire [UW/8-1:0]   wr_mask,
    output reg               rd_valid,
    output reg  [UW-1:0]     rd_data,
    input  wire [3:0]        diag_sel,
    output reg  [31:0]       diag,

    // the clocks of the memory: fclk (CK) and pclk (a quarter of it, in phase)
    input  wire              pclk,
    input  wire              fclk,

    // the DDR3
    output wire              ddr_ck,
    output wire              ddr_ck_n,
    output wire              ddr_cke,
    output wire              ddr_cs_n,
    output wire              ddr_ras_n,
    output wire              ddr_cas_n,
    output wire              ddr_we_n,
    output wire [AW-1:0]     ddr_a,
    output wire [BANK_W-1:0] ddr_ba,
    output wire              ddr_odt,
    output wire              ddr_reset_n,
    output wire [DW/8-1:0]   ddr_dm,
    inout  wire [DW-1:0]     ddr_dq,
    inout  wire [DW/8-1:0]   ddr_dqs,
    inout  wire [DW/8-1:0]   ddr_dqs_n
);
    localparam LN   = DW / 8;
    localparam BAW  = ROW_W + BANK_W + COL_W - 3;   // burst address bits
    localparam BBB  = $clog2(DW);                   // byte address bits within a burst (DW bytes)
    localparam UB   = $clog2(UW / 8);               // byte address bits within a word
    localparam WPB  = 8 * DW / UW;                  // words per burst
    localparam WB   = (WPB > 1) ? $clog2(WPB) : 1;  // bits of a word's place in its burst
    localparam QW   = 1 + BAW + 8 * DW + 8 * LN;    // a burst in the queue

    // ================================================================ resets, status
    reg [2:0] prst = 3'b111;                        // rst on pclk
    always @(posedge pclk) prst <= {prst[1:0], rst};
    wire p_rst = prst[2];
    wire p_done, p_ok;
    reg  [1:0] rdy_s = 2'b00, ok_s = 2'b00;
    always @(posedge clk) begin
        rdy_s <= {rdy_s[0], p_done};
        ok_s  <= {ok_s[0], p_ok};
    end
    assign ready  = rdy_s[1];
    assign cal_ok = ok_s[1];
    reg  [3:0]  dsel_p1, dsel_p2;                   // (static values across: two registers)
    wire [31:0] p_diag;
    reg  [31:0] diag1;
    always @(posedge pclk) begin dsel_p1 <= diag_sel; dsel_p2 <= dsel_p1; end
    always @(posedge clk)  begin diag1 <= p_diag; diag <= diag1; end

    // ================================================================ the queues
    reg          q_w;
    reg  [QW-1:0] q_wdata;
    wire         q_full;
    wire [3:0]   q_count;
    wire         q_valid, q_pop;
    wire [QW-1:0] q_rdata;
    ddr3_afifo #(.W(QW), .AB(3)) q (
        .w_clk(clk), .w_rst(rst), .w_en(q_w), .w_data(q_wdata), .w_full(q_full), .w_count(q_count),
        .r_clk(pclk), .r_rst(p_rst), .r_en(q_pop), .r_valid(q_valid), .r_data(q_rdata)
    );
    wire         r_w;
    wire [8*DW-1:0] r_wdata;
    wire         rq_valid;
    reg          rq_pop;
    wire [8*DW-1:0] rq_data;
    ddr3_afifo #(.W(8 * DW), .AB(RQ_AB)) rq (
        .w_clk(pclk), .w_rst(p_rst), .w_en(r_w), .w_data(r_wdata), .w_full(), .w_count(),
        .r_clk(clk), .r_rst(rst), .r_en(rq_pop), .r_valid(rq_valid), .r_data(rq_data)
    );

    // ================================================================ the user's side
    reg              busy;
    reg              c_we;
    reg  [ADDR_W-UB-1:0] c_wa;                      // word address
    reg  [LEN_W-1:0] c_left;
    wire [WB-1:0]    c_f = (WPB > 1) ? c_wa[WB-1:0] : {WB{1'b0}};     // first word in the burst
    wire [LEN_W:0]   c_room = WPB - c_f;
    wire [LEN_W:0]   c_n = (c_left < c_room) ? c_left : c_room;       // words of this burst
    wire [BAW-1:0]   c_ba = c_wa >> (BBB - UB);

    // the reads' places in their bursts (kept here): {first word, words - 1}
    reg  [2*WB-1:0]  tag [0:(1<<RQ_AB)-1];
    reg  [RQ_AB:0]   tw, tr;                        // tag pointers; tw - tr: reads in flight
    wire [RQ_AB:0]   rd_n = tw - tr;
    wire             rd_room = (rd_n != (1 << RQ_AB));

    // a write burst being gathered
    reg  [WB:0]      g_i;
    reg  [8*DW-1:0]  g_d;
    reg  [8*LN-1:0]  g_m;
    wire             g_done = busy && c_we && (g_i == c_n);
    assign wr_ready  = busy && c_we && (g_i != c_n) && !q_full;
    assign cmd_ready = ready && !busy;

    integer j;
    always @(posedge clk) begin
        q_w <= 1'b0;
        if (cmd_valid && cmd_ready) begin
            busy   <= 1'b1;
            c_we   <= cmd_we;
            c_wa   <= cmd_addr[ADDR_W-1:UB];
            c_left <= cmd_len;
            g_i    <= 0;
            g_m    <= {8*LN{1'b1}};
        end
        if (wr_valid && wr_ready) begin
            g_d[UW * (c_f + g_i) +: UW] <= wr_data;
            for (j = 0; j < UW / 8; j = j + 1)
                g_m[(UW / 8) * (c_f + g_i) + j] <= ~wr_mask[j];
            g_i <= g_i + 1'b1;
        end
        // a burst into the queue
        if (busy && !q_w && !q_full && (c_we ? g_done : rd_room)) begin
            q_w     <= 1'b1;
            q_wdata <= {c_we, c_ba, g_d, g_m};
            if (!c_we) begin
`ifdef DDR3_DEBUG
                $display("%0t ddr3_gw2a: tag %0d <= f %0d n %0d (left %0d)", $time, tw, c_f, c_n, c_left);
`endif
                tag[tw[RQ_AB-1:0]] <= {c_f, c_n[WB-1:0] - 1'b1};
                tw <= tw + 1'b1;
            end
            c_wa   <= c_wa + c_n;
            c_left <= c_left - c_n;
            g_i    <= 0;
            g_m    <= {8*LN{1'b1}};
            if (c_left == c_n)
                busy <= 1'b0;
        end
        if (rst) begin
            busy <= 1'b0; tw <= 0; g_i <= 0;
        end
    end

    // the read data out: a burst at a time, a word a cycle
    reg              o_on;
    reg  [WB-1:0]    o_i, o_n;
    reg  [8*DW-1:0]  o_d;
    always @(posedge clk) begin
        rd_valid <= 1'b0;
        rq_pop   <= 1'b0;
        if (o_on) begin
            rd_valid <= 1'b1;
            rd_data  <= o_d[UW * o_i +: UW];
            o_i <= o_i + 1'b1;
            if (o_n == 0) o_on <= 1'b0;
            else o_n <= o_n - 1'b1;
        end else if (rq_valid && !rq_pop) begin
            o_on <= 1'b1;
            o_d  <= rq_data;
            {o_i, o_n} <= tag[tr[RQ_AB-1:0]];
`ifdef DDR3_DEBUG
            $display("%0t ddr3_gw2a: tag %0d -> %h", $time, tr, tag[tr[RQ_AB-1:0]]);
`endif
            tr <= tr + 1'b1;
            rq_pop <= 1'b1;
        end
        if (rst) begin
            o_on <= 1'b0; tr <= 0;
        end
    end

    // ================================================================ the engine and the pins
    wire dll_rst, dll_lock, phy_rst, cke, odt, reset_n, hold;
    wire [7:0] dll_step;
    wire [LN-1:0] lane_rst, rburst, rloadn, rmove, rdir;
    wire [3:0] cs_n, ras_n, cas_n, we_n;
    wire [4*AW-1:0] a;
    wire [4*BANK_W-1:0] ba;
    wire [8*DW-1:0] wd, rd;
    wire [8*LN-1:0] wm, dqs_d, wstep;
    wire [4*LN-1:0] dq_oe, dqs_oe, gate;
    wire [3*LN-1:0] rclksel;
    wire [DW-1:0] dq_in;

    ddr3_ctrl #(
        .DW(DW), .AW(AW), .ROW_W(ROW_W), .COL_W(COL_W), .BANK_W(BANK_W), .TCK_PS(TCK_PS),
        .CL(CL), .CWL(CWL), .T_RCD(T_RCD), .T_RP(T_RP), .T_RAS(T_RAS), .T_RC(T_RC),
        .T_RRD(T_RRD), .T_FAW(T_FAW), .T_WR(T_WR), .T_WTR(T_WTR), .T_RTP(T_RTP),
        .T_RFC(T_RFC), .T_REFI(T_REFI), .T_XPR(T_XPR), .T_MOD(T_MOD), .T_RESET(T_RESET),
        .T_CKE(T_CKE), .DRIVE(DRIVE), .RTT_NOM(RTT_NOM), .RTT_WR(RTT_WR), .ODT_ON(ODT_ON),
        .WS_MAX(WS_MAX), .S0(S0), .KN(KN), .RT_LO(RT_LO), .NG(NG),
        .CAL_RD(CAL_RD), .RS(RS), .HOLD_REF(HOLD_REF)
    ) ctl (
        .clk(pclk), .rst(p_rst), .cal_done(p_done), .cal_ok(p_ok), .diag_sel(dsel_p2),
        .diag(p_diag),
        .q_valid(q_valid), .q_we(q_rdata[QW-1]), .q_addr(q_rdata[QW-2 -: BAW]),
        .q_wd(q_rdata[8*LN +: 8*DW]), .q_wm(q_rdata[8*LN-1:0]), .q_pop(q_pop),
        .r_valid(r_w), .r_data(r_wdata),
        .dll_rst(dll_rst), .dll_lock(dll_lock), .dll_step(dll_step), .phy_rst(phy_rst),
        .lane_rst(lane_rst), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n), .a(a),
        .ba(ba), .cke(cke), .odt(odt), .reset_n(reset_n), .wd(wd), .wm(wm), .dq_oe(dq_oe),
        .dqs_d(dqs_d), .dqs_oe(dqs_oe), .rd(rd), .gate(gate), .rclksel(rclksel),
        .wstep(wstep), .hold(hold), .rloadn(rloadn), .rmove(rmove), .rdir(rdir), .dq_in(dq_in)
    );

    ddr3_gw2a_phy #(.DW(DW), .AW(AW), .BW(BANK_W), .CMD_DLY(CMD_DLY), .DQ_DLY(DQ_DLY),
                    .DLL_CODE(DLL_CODE), .DLL_FAST(DLL_FAST)) phy (
        .pclk(pclk), .fclk(fclk), .dll_rst(dll_rst), .dll_lock(dll_lock), .dll_step(dll_step),
        .rst(phy_rst), .lane_rst(lane_rst), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n),
        .we_n(we_n), .a(a), .ba(ba), .cke(cke), .odt(odt), .reset_n(reset_n), .wd(wd),
        .wm(wm), .dq_oe(dq_oe), .dqs_d(dqs_d), .dqs_oe(dqs_oe), .rd(rd), .gate(gate),
        .rclksel(rclksel), .wstep(wstep), .hold(hold), .rloadn(rloadn), .rmove(rmove),
        .rdir(rdir), .rburst(rburst), .dq_in(dq_in),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_cs_n(ddr_cs_n),
        .ddr_ras_n(ddr_ras_n), .ddr_cas_n(ddr_cas_n), .ddr_we_n(ddr_we_n), .ddr_a(ddr_a),
        .ddr_ba(ddr_ba), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm),
        .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n)
    );

endmodule
