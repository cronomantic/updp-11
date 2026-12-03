// updp11_ddr3.v - Controller for a x16 DDR3 (the Tang Primer 20K's) at a 1:4
// ratio, with the clients of updp11_sdram: the cache, the video, the sound and
// the blitter
//
// Two clocks from the same PLL, in phase: clk (the system's, 50.625 MHz) and
// pclk, twice it (101.25 MHz), a quarter of the memory clock (405 MHz: tCK
// 2.469 ns, so CL 7 and CWL 6). The clients' side (the front end) runs on clk
// with the same interfaces as updp11_sdram; the engine runs on pclk and drives
// the pins through updp11_ddr3_phy. Between the two, two small queues: the
// transactions (16 bytes at an aligned address, one BL8 burst: a cache line,
// or up to four 32-bit words of a run, read or written with byte masks) and
// the read data.
//
// The engine: one command a pclk cycle, in a fixed slot (ACT, PRE, REF, MRS
// and READ in slot 0, WRITE in slot 2: then its data, aligned to a pclk cycle,
// go to the PHY two cycles after the WRITE, DQS's preamble in the last clock
// of the cycle before and its postamble in the first one after), the
// transactions in order, rows left open until another row of the bank or a
// refresh needs them; each bank's waits as counters (tRCD, tRP, tRAS, tRC, tWR,
// tRTP), and tFAW, tWTR, the bus turning round, tRFC. A refresh every REF_CYC
// cycles, between transactions.
//
// Reads: each lane's read gate (its DQS READ input, one bit per memory clock)
// is opened for four clocks RT clocks after the start of the cycle that
// follows the READ's, at the phase RCLKSEL picks; the burst comes in over two
// words of the IDES8_MEM, OFF beats into the first one, LAT cycles after the
// READ. All of them per lane, found at start-up, try by try; each try applies
// its gate position or WSTEP with the lanes' IO logic in reset (lane_rst: these
// move the clocks it counts on), which also empties what it had read. The tries
// write and read a ramp: a WRITE with DQS as always but DQ driven for three
// cycles (the one before the burst's to the one after), beat b of the 24 being
// {lane, 2'b10, b} on each lane; the burst the DDR3 keeps is eight beats in a
// row of it, from WR (8 when DQ and DQS leave as given); read back, a try is
// good when those eight come in, whole and in order (at any LAT and OFF: a gate
// out of place repeats or loses beats; MPR's 0, 1, 0, 1... would not show it):
//   1. the ramp written once, at WSTEP 0 (a write does not depend on the gate);
//   2. every gate position from RT_LO to RT_HI clocks, in quarters, reads it
//      back (RBURST is only noted); the middle of the longest good run is kept;
//   3. WSTEP (DQS and DQ of a lane together) from 0 in steps of WS_STEP, each
//      one writing and reading. The good run read back this way is far wider
//      than tDQSS (the DDR3 keeps the data well past it), so its middle is not
//      where DQS is right: with CK and DQS leaving together, WSTEP 0 is. So 0
//      is kept when the longest good run starts there, else that run's middle
//      (a board whose DQS lags CK); then one more try gives LAT, OFF and WR
//      there, and from then on each lane's DQ (and DM) are moved by WR - 8
//      beats.
// cal_info has the results, three words per lane (the SoC reads them):
//   A: 15 good, 14-12 where it ended (0 the read sweep found nothing, 1 the
//      write sweep found nothing, 7 good), 11-6 the gate position (quarters
//      from RT_LO), 5-0 the length of its good run
//   B: 15-8 WSTEP, 7-4 LAT, 3-1 OFF, 0 RBURST was seen at all
//   C: 15-11 where WSTEP's good run starts (in WS_STEPs), 10-5 its length, 4-0 WR
//
// Addresses: a transaction's 16 bytes are column bits 9-3; then bank (3 bits),
// then row: byte address bits 10-4 column, 13-11 bank, 27-14 row.

module updp11_ddr3 #(
    parameter AW       = 23,                // byte address bits of the cache's side
    parameter INIT_RST = 20250,             // pclk cycles: RESET# low (200 us)
    parameter INIT_CKE = 50625,             // CKE low after it (500 us)
    parameter REF_CYC  = 760,               // cycles between refreshes (7.5 us)
    parameter RT_LO    = 2,                 // read gate sweep: clocks
    parameter RT_HI    = 15,
    parameter WS_STEP  = 4,                 // WSTEP sweep: step and count
    parameter WS_N     = 32,
    parameter RD_HOLD  = 1,                 // HOLD with each READ, two cycles (the DQS FIFOs' pointers reset)
    parameter TRY_RST  = 0,                 // the lanes' IO logic reset before each calibration try
    parameter Q_HW     = 1                  // RCLKSEL's quarters in the board's order (0: the models')
                                            // (Gowin's models need it: a new RCLKSEL or WSTEP upsets them)
) (
    input  wire          clk,
    input  wire          pclk,
    input  wire          rst,               // (clk)
    output wire          ready,             // (clk) calibrated

    // The cache (as updp11_sdram)
    output wire          busy,
    input  wire          start,
    input  wire          we,
    input  wire [AW-1:0] addr,
    input  wire [15:0]   wdata,
    output reg           wnext,
    output reg  [15:0]   rdata,
    output reg           rvalid,

    // The video, the sound: reads; the blitter: reads and writes (as updp11_sdram)
    input  wire          v_req,
    input  wire [20:0]   v_addr,
    input  wire [9:0]    v_len,
    output wire          v_busy,
    output reg  [31:0]   v_rdata,
    output reg           v_rvalid,
    input  wire          a_req,
    input  wire [20:0]   a_addr,
    input  wire [9:0]    a_len,
    output wire          a_busy,
    output reg  [31:0]   a_rdata,
    output reg           a_rvalid,
    input  wire          b_req,
    input  wire          b_we,
    input  wire [20:0]   b_addr,
    input  wire [9:0]    b_len,
    output wire          b_busy,
    input  wire [31:0]   b_wdata,
    input  wire [3:0]    b_wmask,
    output wire          b_wnext,
    output reg  [31:0]   b_rdata,
    output reg           b_rvalid,

    output wire [95:0]   cal_info,          // (static once ready) {lane 1 C, B, A, lane 0 C, B, A}
    output wire [12:0]   cal_dbg,           // (diagnostics) {a try's word on rd: 1, phase, try, word}

    // The PHY (updp11_ddr3_phy), on pclk
    output wire          dll_rst,
    output reg           phy_rst = 1'b1,
    output reg           lane_rst = 1'b1,   // the lanes' IO logic (each calibration try)
    output reg  [3:0]    cmd_cs_n,
    output reg  [3:0]    cmd_ras_n,
    output reg  [3:0]    cmd_cas_n,
    output reg  [3:0]    cmd_we_n,
    output reg  [55:0]   cmd_a,
    output reg  [11:0]   cmd_ba,
    output reg           cke = 1'b0,
    output wire          odt,
    output reg           reset_n = 1'b0,
    output reg  [127:0]  wd,
    output reg  [15:0]   wm,
    output reg  [7:0]    dq_oe,              // 4 bits per lane
    output reg  [7:0]    dqs_d,
    output reg  [3:0]    dqs_oe,
    input  wire [127:0]  rd,
    output reg  [7:0]    rd_gate,
    output wire [5:0]    rclksel,
    output wire [15:0]   wstep,
    output reg  [1:0]    hold,
    input  wire [1:0]    rburst,
    input  wire          dll_lock
);
    assign odt = 1'b0;                      // (no termination: one chip, short lines)

    // ================================================================ the queues
    // Transactions (clk -> pclk): we, block (16 bytes), data, masks (1 = keep the
    // byte), tag (reads: who gets them). Read data (pclk -> clk). clk and pclk are
    // taken as unrelated (on the board pclk comes straight from the PLL, as the IO
    // logic needs, and clk through a CLKDIV, some ns apart): each side sees the
    // other's pointer in Gray code through two registers, and reads an entry only
    // once that pointer says it was written (so the entries are steady by then).
    localparam TQN = 4, RQN = 8;
    reg           tq_we  [0:TQN-1];
    reg  [23:0]   tq_blk [0:TQN-1];
    reg  [127:0]  tq_wd  [0:TQN-1];
    reg  [15:0]   tq_wm  [0:TQN-1];
    reg  [7:0]    tq_tag [0:TQN-1];
    reg  [2:0]    tq_w = 3'd0;              // (clk)
    reg  [2:0]    tq_r = 3'd0;              // (pclk)
    reg  [2:0]    tq_r_c = 3'd0;            // (clk) tq_r
    wire [2:0]    tq_n = tq_w - tq_r_c;     // (3 bits: tq_w may have wrapped below tq_r)
    wire          tq_full = (tq_n == TQN[2:0]);
    reg  [127:0]  rq_d   [0:RQN-1];
    reg  [7:0]    rq_tag [0:RQN-1];
    reg  [3:0]    rq_w = 4'd0;              // (pclk)
    reg  [3:0]    rq_w_c = 4'd0;            // (clk) rq_w
    reg  [3:0]    rq_r = 4'd0;              // (clk)
    // the pointers across: Gray codes, and their two synchronizing registers
    function [2:0] g3(input [2:0] b); g3 = b ^ (b >> 1); endfunction
    function [3:0] g4(input [3:0] b); g4 = b ^ (b >> 1); endfunction
    function [2:0] b3(input [2:0] g); b3 = {g[2], g[2] ^ g[1], g[2] ^ g[1] ^ g[0]}; endfunction
    function [3:0] b4(input [3:0] g);
        b4 = {g[3], g[3] ^ g[2], g[3] ^ g[2] ^ g[1], g[3] ^ g[2] ^ g[1] ^ g[0]};
    endfunction
    reg  [2:0]    tq_wg = 3'd0;             // (clk) tq_w
    reg  [2:0]    tq_rg = 3'd0;             // (pclk) tq_r
    reg  [3:0]    rq_wg = 4'd0;             // (pclk) rq_w
    reg  [2:0]    tq_wg1 = 3'd0, tq_wg2 = 3'd0;     // (pclk)
    reg  [2:0]    tq_rg1 = 3'd0, tq_rg2 = 3'd0;     // (clk)
    reg  [3:0]    rq_wg1 = 4'd0, rq_wg2 = 4'd0;     // (clk)
    always @(posedge clk) begin
        tq_wg  <= g3(tq_w);
        tq_rg1 <= tq_rg;  tq_rg2 <= tq_rg1;
        rq_wg1 <= rq_wg;  rq_wg2 <= rq_wg1;
    end
    always @(posedge pclk) begin
        tq_rg  <= g3(tq_r);
        rq_wg  <= g4(rq_w);
        tq_wg1 <= tq_wg;  tq_wg2 <= tq_wg1;
    end

    // tag: 7-6 client (0 cache, 1 video, 2 sound, 3 blitter), 5-4 first word, 3-2
    // words - 1
    localparam [1:0] K_C = 2'd0, K_V = 2'd1, K_A = 2'd2, K_B = 2'd3;

    // ================================================================ front end (clk)
    reg  [2:0] rdy_s = 3'd0;
    reg        cal_done = 1'b0;             // (pclk)
    assign ready = rdy_s[2];

    // ---- the cache: as updp11_sdram (its words to write two cycles after wnext)
    reg         pend, c_fill, c_fl;
    reg  [AW-1:0] p_a;
    reg         p_we;
    reg  [15:0] wbuf [0:7];
    reg  [3:0]  fc;
    reg  [3:0]  ro;                         // 16-bit words still to give out
    reg  [127:0] ro_d;
    assign busy = pend | c_fill | c_fl | (ro != 4'd0) | rvalid;

    // ---- the runs
    reg         v_on, a_on, b_on, b_wr;
    reg  [20:0] v_wa, a_wa, b_wa;
    reg  [9:0]  v_left, a_left, b_left;
    reg  [3:0]  v_fl, a_fl, b_fl;           // its blocks read and not given out yet
    assign v_busy = v_on | (v_fl != 4'd0);
    assign a_busy = a_on | (a_fl != 4'd0);
    assign b_busy = b_on | (b_fl != 4'd0);
    reg  [3:0]  inflight;                   // reads queued and not popped (room in rq)

    // the next block of a run: its first word, and its words - 1
    function [3:0] blk_n(input [20:0] wa, input [9:0] left);
        reg [2:0] room;
        begin
            room  = 3'd4 - {1'b0, wa[1:0]};
            blk_n = {wa[1:0], (left < {7'd0, room}) ? left[1:0] - 2'd1 : room[1:0] - 2'd1};
        end
    endfunction
    wire [3:0] vb = blk_n(v_wa, v_left), ab = blk_n(a_wa, a_left), bb = blk_n(b_wa, b_left);
    wire       v_end = (v_left == {8'd0, vb[1:0]} + 10'd1);
    wire       a_end = (a_left == {8'd0, ab[1:0]} + 10'd1);
    wire       b_end = (b_left == {8'd0, bb[1:0]} + 10'd1);

    // ---- the blitter's words to write: gathered one a cycle (b_wnext)
    reg         g_on, g_end;
    reg  [1:0]  g_i;
    reg  [3:0]  g_b;                        // the block's bb
    reg  [127:0] g_d;
    reg  [15:0] g_m;
    assign b_wnext = g_on;

    // ---- the read data out: one block at a time, one word a cycle
    reg         o_on;
    reg  [1:0]  o_k, o_i, o_n;
    reg  [127:0] o_d;

    // who puts the next transaction in: the video, then the cache, the sound, the
    // blitter (one at a time; a cache line is never cut)
    reg  [1:0] pick;
    reg        pick_ok;
    always @* begin
        pick_ok = 1'b0;
        pick = K_C;
        if (!tq_full && !g_on && !g_end && !c_fill) begin
            if (v_on && inflight < 4'd6)                            begin pick = K_V; pick_ok = 1'b1; end
            else if (pend && (p_we || inflight < 4'd6))             begin pick = K_C; pick_ok = 1'b1; end
            else if (a_on && inflight < 4'd6)                       begin pick = K_A; pick_ok = 1'b1; end
            else if (b_on && (b_wr || inflight < 4'd6))             begin pick = K_B; pick_ok = 1'b1; end
        end
    end

    reg        push, push_rd, pop;
    reg [1:0]  inc_k;                       // (blocking) a run's block read: its client
    reg        inc_v, inc_a, inc_b, dec_v, dec_a, dec_b;
    wire [1:0] tqi = tq_w[1:0];
    wire [2:0] rqi = rq_r[2:0];
    always @(posedge clk) begin
        wnext    <= 1'b0;
        rvalid   <= 1'b0;
        v_rvalid <= 1'b0;
        a_rvalid <= 1'b0;
        b_rvalid <= 1'b0;
        rdy_s    <= {rdy_s[1:0], cal_done};
        tq_r_c   <= b3(tq_rg2);
        rq_w_c   <= b4(rq_wg2);
        push = 1'b0; push_rd = 1'b0; pop = 1'b0;
        inc_v = 1'b0; inc_a = 1'b0; inc_b = 1'b0; dec_v = 1'b0; dec_a = 1'b0; dec_b = 1'b0;

        // the cache's request, and its words to write (as updp11_sdram)
        if (start) begin
            pend <= 1'b1;
            p_a  <= addr;
            p_we <= we;
            wbuf[0] <= wdata;
            fc   <= 4'd0;
            if (we)
                c_fill <= 1'b1;
        end
        if (c_fill) begin
            fc <= fc + 4'd1;
            if (fc < 4'd7)
                wnext <= 1'b1;
            if (fc >= 4'd3 && fc <= 4'd9)
                wbuf[fc - 4'd2] <= wdata;
            if (fc == 4'd9)
                c_fill <= 1'b0;
        end

        // the runs' requests
        if (v_req && !v_busy) begin v_on <= 1'b1; v_wa <= v_addr; v_left <= v_len; end
        if (a_req && !a_busy) begin a_on <= 1'b1; a_wa <= a_addr; a_left <= a_len; end
        if (b_req && !b_busy) begin b_on <= 1'b1; b_wa <= b_addr; b_left <= b_len; b_wr <= b_we; end

        // ---- a blitter block being gathered, then queued
        if (g_on) begin
            g_d[32 * (g_b[3:2] + g_i) +: 32] <= b_wdata;
            g_m[4 * (g_b[3:2] + g_i) +: 4]   <= b_wmask;
            g_i <= g_i + 2'd1;
            if (g_i == g_b[1:0]) begin
                g_on  <= 1'b0;
                g_end <= 1'b1;
            end
        end
        if (g_end) begin
            g_end <= 1'b0;
            tq_we[tqi]  <= 1'b1;
            tq_blk[tqi] <= {5'd0, b_wa[20:2]};
            tq_wd[tqi]  <= g_d;
            tq_wm[tqi]  <= g_m;
            push = 1'b1;
            b_wa   <= {b_wa[20:2] + 19'd1, 2'b00};
            b_left <= b_left - {8'd0, g_b[1:0]} - 10'd1;
            if (b_left == {8'd0, g_b[1:0]} + 10'd1)
                b_on <= 1'b0;
        end

        // ---- the next transaction
        if (pick_ok) begin
            case (pick)
            K_V: begin
                tq_we[tqi]  <= 1'b0;
                tq_blk[tqi] <= {5'd0, v_wa[20:2]};
                tq_tag[tqi] <= {K_V, vb, 2'b00};
                push = 1'b1; push_rd = 1'b1; inc_v = 1'b1;
                v_wa   <= {v_wa[20:2] + 19'd1, 2'b00};
                v_left <= v_left - {8'd0, vb[1:0]} - 10'd1;
                if (v_end) v_on <= 1'b0;
            end
            K_C: begin
                tq_we[tqi]  <= p_we;
                tq_blk[tqi] <= p_a[AW-1:4];             // (zero-extended)
                tq_wd[tqi]  <= {wbuf[7], wbuf[6], wbuf[5], wbuf[4], wbuf[3], wbuf[2], wbuf[1], wbuf[0]};
                tq_wm[tqi]  <= 16'h0000;
                tq_tag[tqi] <= {K_C, 6'd0};
                push = 1'b1;
                pend <= 1'b0;
                if (!p_we) begin
                    push_rd = 1'b1;
                    c_fl <= 1'b1;
                end
            end
            K_A: begin
                tq_we[tqi]  <= 1'b0;
                tq_blk[tqi] <= {5'd0, a_wa[20:2]};
                tq_tag[tqi] <= {K_A, ab, 2'b00};
                push = 1'b1; push_rd = 1'b1; inc_a = 1'b1;
                a_wa   <= {a_wa[20:2] + 19'd1, 2'b00};
                a_left <= a_left - {8'd0, ab[1:0]} - 10'd1;
                if (a_end) a_on <= 1'b0;
            end
            default: begin                  // the blitter
                if (b_wr) begin             // its words first (b_wnext from the next cycle)
                    g_on <= 1'b1;
                    g_i  <= 2'd0;
                    g_b  <= bb;
                    g_d  <= 128'd0;
                    g_m  <= 16'hFFFF;
                end else begin
                    tq_we[tqi]  <= 1'b0;
                    tq_blk[tqi] <= {5'd0, b_wa[20:2]};
                    tq_tag[tqi] <= {K_B, bb, 2'b00};
                    push = 1'b1; push_rd = 1'b1; inc_b = 1'b1;
                    b_wa   <= {b_wa[20:2] + 19'd1, 2'b00};
                    b_left <= b_left - {8'd0, bb[1:0]} - 10'd1;
                    if (b_end) b_on <= 1'b0;
                end
            end
            endcase
        end
        if (push)
            tq_w <= tq_w + 3'd1;

        // ---- the read data, out: a block at a time
        if (ro != 4'd0) begin               // the cache: 8 words, one a cycle
            rdata  <= ro_d[16 * (4'd8 - ro) +: 16];
            rvalid <= 1'b1;
            ro     <= ro - 4'd1;
        end
        if (o_on) begin                     // a run's words
            case (o_k)
            K_V:     begin v_rdata <= o_d[32 * o_i +: 32]; v_rvalid <= 1'b1; end
            K_A:     begin a_rdata <= o_d[32 * o_i +: 32]; a_rvalid <= 1'b1; end
            default: begin b_rdata <= o_d[32 * o_i +: 32]; b_rvalid <= 1'b1; end
            endcase
            o_i <= o_i + 2'd1;
            if (o_n == 2'd0) begin
                o_on <= 1'b0;
                case (o_k)
                K_V: dec_v = 1'b1;
                K_A: dec_a = 1'b1;
                default: dec_b = 1'b1;
                endcase
            end else
                o_n <= o_n - 2'd1;
        end else if (rq_r != rq_w_c && ro == 4'd0 && !rvalid) begin
            if (rq_tag[rqi][7:6] == K_C) begin
                ro_d <= rq_d[rqi];
                ro   <= 4'd8;
                c_fl <= 1'b0;
            end else begin
                o_on <= 1'b1;
                o_k  <= rq_tag[rqi][7:6];
                o_i  <= rq_tag[rqi][5:4];
                o_n  <= rq_tag[rqi][3:2];
                o_d  <= rq_d[rqi];
            end
            rq_r <= rq_r + 4'd1;
            pop = 1'b1;
        end
        inflight <= inflight + (push_rd ? 4'd1 : 4'd0) - (pop ? 4'd1 : 4'd0);
        v_fl <= v_fl + (inc_v ? 4'd1 : 4'd0) - (dec_v ? 4'd1 : 4'd0);
        a_fl <= a_fl + (inc_a ? 4'd1 : 4'd0) - (dec_a ? 4'd1 : 4'd0);
        b_fl <= b_fl + (inc_b ? 4'd1 : 4'd0) - (dec_b ? 4'd1 : 4'd0);

        if (rst) begin
            pend <= 1'b0; c_fill <= 1'b0; c_fl <= 1'b0; ro <= 4'd0;
            v_on <= 1'b0; a_on <= 1'b0; b_on <= 1'b0; v_fl <= 4'd0; a_fl <= 4'd0; b_fl <= 4'd0;
            g_on <= 1'b0; g_end <= 1'b0; o_on <= 1'b0;
            tq_w <= 3'd0; rq_r <= 4'd0; inflight <= 4'd0;
        end
    end

    // ================================================================ engine (pclk)
    // the reset, on pclk: the system's, and until the DLL locks
    reg [2:0] rst_s = 3'b111;
    always @(posedge pclk) rst_s <= {rst_s[1:0], rst};
    assign dll_rst = rst_s[2];
    wire run_ok = dll_lock && !rst_s[2];

    localparam [3:0] C_MRS = 4'b0000, C_REF = 4'b0001, C_PRE = 4'b0010, C_ACT = 4'b0011,
                     C_WR = 4'b0100, C_RD = 4'b0101, C_ZQ = 4'b0110;
    task cmd(input integer sl, input [3:0] c, input [13:0] a, input [2:0] b);
        begin
            cmd_cs_n[sl]  <= c[3];
            cmd_ras_n[sl] <= c[2];
            cmd_cas_n[sl] <= c[1];
            cmd_we_n[sl]  <= c[0];
            cmd_a[14 * sl +: 14] <= a;
            cmd_ba[3 * sl +: 3]  <= b;
        end
    endtask

    // ---- the calibrated settings, per lane
    reg  [5:0]  gq0, gq1;                   // gate position: quarters of a clock from RT_LO
    reg  [3:0]  lat0, lat1;                 // cycles from the READ to the burst's second word
    reg  [2:0]  off0, off1;                 // beats of the burst in the first word
    reg  [7:0]  ws0, ws1;                   // WSTEP
    reg  [4:0]  wr0, wr1;                   // the write stream's beat the burst starts at (8: unmoved)
    // the quarter: RCLKSEL 2 (0 degrees), 3, 0, 1
    function [2:0] q_sel(input [1:0] q);
        q_sel = (q == 2'd0) ? 3'd2 : (q == 2'd1) ? 3'd3 : (q == 2'd2) ? 3'd0 : 3'd1;
    endfunction
    // (on the board RCLKSEL 0 and 1 come a clock earlier than in Gowin's models: their
    // quarters then go with the next clock's READ bit, so the positions run in order)
    wire [5:0] rt0 = RT_LO + {2'd0, gq0[5:2]} + (Q_HW ? {5'd0, gq0[1]} : 6'd0),
               rt1 = RT_LO + {2'd0, gq1[5:2]} + (Q_HW ? {5'd0, gq1[1]} : 6'd0);
    assign rclksel = {q_sel(gq1[1:0]), q_sel(gq0[1:0])};
    assign wstep   = {ws1, ws0};

    // ---- reads in flight: the READs of the last 16 cycles (bit n: n + 1 cycles ago)
    reg  [15:0] rhist;
    reg  [7:0]  rtag [0:15];
    // the gate for the next cycle: its memory clock j is open for the READ n + 1
    // cycles back when 4 (n + 1) + j - RT is 0-3
    function [3:0] gate(input [15:0] h, input [5:0] rt);
        integer jj, nn;
        reg [3:0] g;
        begin
            g = 4'd0;
            for (jj = 0; jj < 4; jj = jj + 1)
                for (nn = 0; nn < 15; nn = nn + 1)
                    if (h[nn] && (4 * (nn + 1) + jj) >= rt && (4 * (nn + 1) + jj) < rt + 4)
                        g[jj] = 1'b1;
            gate = g;
        end
    endfunction

    // a lane's burst: the IDES8_MEM's last two words, OFF beats into the first
    reg  [127:0] rd_p;
    function [63:0] lane_burst(input [127:0] cur, input [127:0] prev, input integer ln,
                               input [2:0] o);
        integer bt;
        reg [63:0] r;
        begin
            for (bt = 0; bt < 8; bt = bt + 1)
                r[8 * bt +: 8] = (bt + o < 8) ? prev[16 * (bt + o) + 8 * ln +: 8]
                                              : cur[16 * (bt + o - 8) + 8 * ln +: 8];
            lane_burst = r;
        end
    endfunction
    // each lane's burst, held until both have come (LMAX)
    reg  [63:0] lb0_d [0:3];
    reg  [63:0] lb1_d [0:3];
    wire [3:0]  lmax = (lat0 > lat1) ? lat0 : lat1;
    wire [63:0] b0 = lb0_d[lmax - lat0], b1 = lb1_d[lmax - lat1];
    reg  [127:0] burst;
    integer bi;
    always @* begin
        for (bi = 0; bi < 8; bi = bi + 1)
            burst[16 * bi +: 16] = {b1[8 * bi +: 8], b0[8 * bi +: 8]};
    end

    // ---- write data: the WRITE's cycle + 1 (DQS preamble), + 2 (the burst), + 3 (postamble).
    // Each lane's DQ is then moved by whole beats against its DQS (the OSER8_MEM on DQSW0
    // and those on DQSW270 need not start their words in the same memory clock): out of
    // the last three words given (V: 24 beats, wd1's the newest), the cycle's beat j is
    // V's 16 + j - WR (WR 8: the burst in the cycle after next, as it was given).
    reg         w1, w2, w3;
    reg         c1, c2, c3;                 // calibration: the ramp, cycles + 1 to + 3
    reg  [127:0] wd1, ep1, ep2;
    reg  [15:0] wm1, mp1, mp2;
    reg  [127:0] sh_d;
    reg  [15:0] sh_m;
    reg  [7:0]  sh_oe;
    integer sj, sl, sp;
    always @* begin
        for (sl = 0; sl < 2; sl = sl + 1) begin
            for (sj = 0; sj < 8; sj = sj + 1) begin
                sp = 16 + sj - (sl ? wr1 : wr0);
                sh_d[16 * sj + 8 * sl +: 8] = (sp >= 16) ? wd1[16 * (sp - 16) + 8 * sl +: 8] :
                                              (sp >= 8)  ? ep1[16 * (sp - 8) + 8 * sl +: 8] :
                                                           ep2[16 * sp + 8 * sl +: 8];
                sh_m[2 * sj + sl] = (sp >= 16) ? wm1[2 * (sp - 16) + sl] :
                                    (sp >= 8)  ? mp1[2 * (sp - 8) + sl] : mp2[2 * sp + sl];
            end
            for (sj = 0; sj < 4; sj = sj + 1) begin   // a clock: the words of its two beats
                sp = 16 + 2 * sj - (sl ? wr1 : wr0);
                sh_oe[4 * sl + sj] = ((sp >= 16) ? w1 : (sp >= 8) ? w2 : w3) |
                                     ((sp + 1 >= 16) ? w1 : (sp + 1 >= 8) ? w2 : w3);
            end
        end
    end
    // calibration's ramp: beat b of the three words (0-23) is {lane, 2'b10, b} on each lane
    function [127:0] ramp(input integer m);
        integer bt;
        reg [127:0] r;
        reg [4:0] b;
        begin
            for (bt = 0; bt < 8; bt = bt + 1) begin
                b = 8 * m + bt;
                r[16 * bt +: 16] = {3'b110, b, 3'b010, b};
            end
            ramp = r;
        end
    endfunction

    // ---- banks (a counter's value s: the command allowed s + 1 cycles after it was set)
    reg  [7:0]  bopen;                      // (flat vectors: registers, not memories)
    reg  [111:0] brow;
    reg  [3:0]  c_rd [0:7], c_wr [0:7], c_pre [0:7], c_act [0:7];
    reg  [3:0]  g_rd, g_wr;                 // any bank: READ (tWTR), WRITE (the bus turning)
    reg  [4:0]  g_ref;                      // tRFC
    reg  [2:0]  faw0, faw1, faw2, faw3;     // cycles since each of the last four ACTs
    reg  [10:0] rc;                         // refresh countdown
    reg         ref_due;
    wire        all_closed = (bopen == 8'd0);
    wire        pre_all_ok = (c_pre[0] == 0) && (c_pre[1] == 0) && (c_pre[2] == 0) &&
                             (c_pre[3] == 0) && (c_pre[4] == 0) && (c_pre[5] == 0) &&
                             (c_pre[6] == 0) && (c_pre[7] == 0);
    wire        act_all_ok = (c_act[0] == 0) && (c_act[1] == 0) && (c_act[2] == 0) &&
                             (c_act[3] == 0) && (c_act[4] == 0) && (c_act[5] == 0) &&
                             (c_act[6] == 0) && (c_act[7] == 0);

    // the next transaction: out of the queue into registers first (hd_*), so that a
    // cycle's decision starts from registers (one cycle between transactions: at
    // most a burst every two cycles, 810 MB/s); each bank's row compared with it
    // at once, and each bank's waits as flags
    wire        h_ok  = (g3(tq_r) != tq_wg2);
    wire [1:0]  h_i   = tq_r[1:0];
    reg         hd_v, hd_we;
    reg  [2:0]  hd_bk;
    reg  [13:0] hd_row;
    reg  [9:0]  hd_col;
    reg  [127:0] hd_wd;
    reg  [15:0] hd_wm;
    reg  [7:0]  hd_tag;
    reg  [7:0]  rowhit, rdz, wrz, prez, actz;
    reg         hd_hit;                     // rowhit[hd_bk], a cycle late
    reg         hd_new;                     // hd new this cycle: hd_hit stale (and after a command,
                                            // visible in cmd_cs_n, which may have changed the banks)
    integer bk;
    always @* begin
        for (bk = 0; bk < 8; bk = bk + 1) begin
            rowhit[bk] = bopen[bk] && (brow[14 * bk +: 14] == hd_row);
            rdz[bk]  = (c_rd[bk] == 4'd0);
            wrz[bk]  = (c_wr[bk] == 4'd0);
            prez[bk] = (c_pre[bk] == 4'd0);
            actz[bk] = (c_act[bk] == 4'd0);
        end
    end

    reg         hold2 = 1'b0;
    reg  [1:0]  ph;                         // calibration: the first write, the gate sweep, WSTEP's

    // ---- calibration: the ramp
    // a burst of the ramp: eight bytes in a row from {lane, 2'b10, b}, b 0-16: {good, b}
    function [5:0] ramp_chk(input [63:0] x, input integer ln);
        integer bt;
        reg ok;
        begin
            ok = (x[7:5] == {ln[0], 2'b10}) && (x[4:0] <= 5'd16);
            for (bt = 1; bt < 8; bt = bt + 1)
                if (x[8 * bt +: 8] != x[7:0] + bt) ok = 1'b0;
            ramp_chk = {ok, x[4:0]};
        end
    endfunction
    // a try's look at each lane, word by word (rd and the word before; the checks
    // registered, so looked at a cycle later): the first place the ramp's burst is
    // at, {found, LAT, OFF}, and its first beat there
    reg  [7:0]  m0, m1;
    reg  [4:0]  mr0, mr1;
    reg  [7:0]  hit0, hit1;
    reg  [39:0] hb0, hb1;
    integer ho;
    always @* begin
        for (ho = 0; ho < 8; ho = ho + 1) begin
            {hit0[ho], hb0[5 * ho +: 5]} = ramp_chk(lane_burst(rd, rd_p, 0, ho), 0);
            {hit1[ho], hb1[5 * ho +: 5]} = ramp_chk(lane_burst(rd, rd_p, 1, ho), 1);
        end
    end
    function [3:0] first(input [7:0] h);    // {any, the first}
        integer q;
        reg [3:0] r;
        begin
            r = 4'd0;
            for (q = 7; q >= 0; q = q - 1)
                if (h[q]) r = {1'b1, q[2:0]};
            first = r;
        end
    endfunction
    reg  [7:0]  hq0, hq1;
    reg  [39:0] hbq0, hbq1;
    always @(posedge pclk) begin
        hq0 <= hit0; hq1 <= hit1; hbq0 <= hb0; hbq1 <= hb1;
    end
    wire [3:0] fh0 = first(hq0), fh1 = first(hq1);

    // ---- the steps
    localparam S_LOCK = 5'd0, S_RST = 5'd1, S_CKE = 5'd2, S_XPR = 5'd3, S_MR3 = 5'd4,
               S_MR1 = 5'd5, S_MR0 = 5'd6, S_ZQ = 5'd7, S_ZQW = 5'd8, S_G = 5'd9,
               S_GRD = 5'd10, S_LOOK = 5'd11, S_GEND = 5'd12, S_GFIN = 5'd13,
               S_GR = 5'd15, S_W = 5'd16, S_WEND = 5'd18, S_WFIN = 5'd19,
               S_RUN = 5'd21, S_WAIT = 5'd22;
    reg  [4:0]  st, st_after;
    reg  [16:0] cnt;
    reg  [5:0]  sq;                         // the gate position being tried
    reg  [7:0]  sw;                         // the WSTEP being tried
    reg         wlast;                      // the last try
    reg  [4:0]  tn;                         // cycles since the try's READ
    wire [4:0] tq1 = tn - 5'd1;             // the word hq* was about
    reg  [1:0]  rb_any, rb_seen;
    reg  [5:0]  run_n0, run_n1, best_n0, best_n1, run_s0, run_s1, best_s0, best_s1;
    reg  [7:0]  wrun_s0, wrun_s1, wbest_s0, wbest_s1;
    reg  [5:0]  wrun_n0, wrun_n1, wbest_n0, wbest_n1;
    reg  [2:0]  end0, end1;
    reg  [1:0]  pass;

    integer k;
    always @(posedge pclk) begin
        // every cycle: no command, the gate from the reads in flight, the words in
        cmd_cs_n <= 4'hF; cmd_ras_n <= 4'hF; cmd_cas_n <= 4'hF; cmd_we_n <= 4'hF;
        hold    <= {2{hold2}};              // (HOLD's second cycle)
        hold2   <= 1'b0;
        rhist   <= {rhist[14:0], 1'b0};
        for (k = 15; k > 0; k = k - 1)
            rtag[k] <= rtag[k - 1];
        rd_gate <= {gate(rhist, rt1), gate(rhist, rt0)};
        rd_p    <= rd;
        lb0_d[0] <= lane_burst(rd, rd_p, 0, off0);
        lb1_d[0] <= lane_burst(rd, rd_p, 1, off1);
        for (k = 3; k > 0; k = k - 1) begin
            lb0_d[k] <= lb0_d[k - 1];
            lb1_d[k] <= lb1_d[k - 1];
        end
        if (cnt != 17'd0) cnt <= cnt - 17'd1;

        // write data: DQS preamble a clock before the burst, the burst, the postamble
        // (calibration: the ramp on DQ, unmoved, over the three cycles)
        w2 <= w1; w3 <= w2; w1 <= 1'b0;
        c2 <= c1; c3 <= c2; c1 <= 1'b0;
        ep1 <= wd1; ep2 <= ep1; mp1 <= wm1; mp2 <= mp1;
        dqs_oe <= w2 ? 4'hF : {w1, 2'b00, w3};
        dqs_d  <= w2 ? 8'b10101010 : 8'h00;
        if (c1 | c2 | c3) begin
            wd    <= ramp(c1 ? 0 : c2 ? 1 : 2);
            wm    <= 16'h0000;
            dq_oe <= 8'hFF;
        end else begin
            wd    <= sh_d;
            wm    <= sh_m;
            dq_oe <= sh_oe;
        end

        // the next transaction into hd; its data and tag go on every cycle (taken
        // by the WRITE or READ issued from it)
        if (!hd_v && h_ok) begin
            hd_v   <= 1'b1;
            hd_we  <= tq_we[h_i];
            hd_bk  <= tq_blk[h_i][9:7];
            hd_row <= tq_blk[h_i][23:10];
            hd_col <= {tq_blk[h_i][6:0], 3'b000};
            hd_wd  <= tq_wd[h_i];
            hd_wm  <= tq_wm[h_i];
            hd_tag <= tq_tag[h_i];
            tq_r   <= tq_r + 3'd1;
        end
        wd1     <= hd_wd;
        wm1     <= hd_wm;
        rtag[0] <= hd_tag;
        hd_hit  <= rowhit[hd_bk];
        hd_new  <= !hd_v && h_ok;

        // counters
        for (k = 0; k < 8; k = k + 1) begin
            if (c_rd[k] != 0)  c_rd[k]  <= c_rd[k] - 4'd1;
            if (c_wr[k] != 0)  c_wr[k]  <= c_wr[k] - 4'd1;
            if (c_pre[k] != 0) c_pre[k] <= c_pre[k] - 4'd1;
            if (c_act[k] != 0) c_act[k] <= c_act[k] - 4'd1;
        end
        if (faw0 != 3'd7) faw0 <= faw0 + 3'd1;
        if (faw1 != 3'd7) faw1 <= faw1 + 3'd1;
        if (faw2 != 3'd7) faw2 <= faw2 + 3'd1;
        if (faw3 != 3'd7) faw3 <= faw3 + 3'd1;
        if (g_rd != 0)  g_rd  <= g_rd - 4'd1;
        if (g_wr != 0)  g_wr  <= g_wr - 4'd1;
        if (g_ref != 0) g_ref <= g_ref - 5'd1;
        if (st == S_RUN) begin
            if (rc != 0)
                rc <= rc - 11'd1;
            else begin
                ref_due <= 1'b1;
                rc <= REF_CYC[10:0];
            end
        end

        // the read data out (running): both lanes' bursts, LMAX + 2 cycles after the READ
        // (rhist[n]: n + 1 cycles ago; each burst went into lb*_d one cycle after LAT)
        if (rhist[lmax + 4'd1] && st == S_RUN) begin
            rq_d[rq_w[2:0]]   <= burst;
            rq_tag[rq_w[2:0]] <= rtag[lmax + 4'd1];
            rq_w <= rq_w + 4'd1;
        end

        case (st)
        S_LOCK: begin                       // the IO logic out of reset, RESET# low
            phy_rst <= 1'b0;
            lane_rst <= 1'b0;
            cnt <= INIT_RST;
            st  <= S_RST;
        end
        S_RST: if (cnt == 0) begin
            reset_n <= 1'b1;
            cnt <= INIT_CKE;
            st  <= S_CKE;
        end
        S_CKE: if (cnt == 0) begin
            cke <= 1'b1;
            cnt <= 17'd20;                  // tXPR (170 ns: 18 cycles)
            st  <= S_XPR;
        end
        S_XPR: if (cnt == 0) begin
            cmd(0, C_MRS, 14'h0008, 3'd2);  // MR2: CWL 6
            cnt <= 17'd4; st <= S_MR3;
        end
        S_MR3: if (cnt == 0) begin
            cmd(0, C_MRS, 14'h0000, 3'd3);  // MR3: no MPR
            cnt <= 17'd4; st <= S_MR1;
        end
        S_MR1: if (cnt == 0) begin
            cmd(0, C_MRS, 14'h0000, 3'd1);  // MR1: DLL on, 40 ohm, no ODT
            cnt <= 17'd4; st <= S_MR0;
        end
        S_MR0: if (cnt == 0) begin
            cmd(0, C_MRS, 14'h0730, 3'd0);  // MR0: BL8, CL 7, WR 7, DLL reset
            cnt <= 17'd4; st <= S_ZQ;
        end
        S_ZQ: if (cnt == 0) begin
            cmd(0, C_ZQ, 14'h0400, 3'd0);   // ZQCL
            cnt <= 17'd140;                 // tZQinit, tDLLK: 512 clocks
            st  <= S_ZQW;
        end
        S_ZQW: if (cnt == 0) begin
            cmd(0, C_ACT, 14'd0, 3'd0);     // bank 0, row 0: where the tries write
            cnt <= 17'd4;
            sq  <= 6'd0;
            run_n0 <= 6'd0; run_n1 <= 6'd0; best_n0 <= 6'd0; best_n1 <= 6'd0;
            best_s0 <= 6'd0; best_s1 <= 6'd0;
            ws0 <= 8'd0; ws1 <= 8'd0;
            ph  <= 2'd0; wlast <= 1'b0;
            st  <= S_G;
        end

        // ---- a try: the gate at sq (or WSTEP at sw: set before), applied with the
        // lanes in reset; the ramp's WRITE (first, and the WSTEP sweep), the READ
        // (not first) and 16 cycles of words
        S_G: if (cnt == 0) begin
            if (ph == 2'd1) begin gq0 <= sq; gq1 <= sq; end
            rb_any <= 2'b00;
            m0 <= 8'd0; m1 <= 8'd0;
            if (TRY_RST) lane_rst <= 1'b1;
            cnt <= 17'd4;
            st  <= S_GR;
        end
        S_GR: if (cnt == 0) begin
            lane_rst <= 1'b0;
            cnt <= 17'd12;                  // (the lanes' counters running again)
            st  <= (ph == 2'd1) ? S_GRD : S_W;
        end
        S_W: if (cnt == 0) begin            // the ramp, written at column 0
            cmd(2, C_WR, 14'h0000, 3'd0);
            w1  <= 1'b1;                    // (DQS)
            c1  <= 1'b1;                    // the ramp on DQ
            cnt <= 17'd8;                   // (tWTR)
            if (ph == 2'd0) begin           // the first: then the gate sweep reads it
                ph <= 2'd1;
                st <= S_G;
            end else
                st <= S_GRD;
        end
        S_GRD: if (cnt == 0) begin
            cmd(0, C_RD, 14'h0000, 3'd0);
            if (RD_HOLD) begin hold <= 2'b11; hold2 <= 1'b1; end
            rhist[0] <= 1'b1;
            tn <= 5'd0;
            st <= S_LOOK;
        end
        S_LOOK: begin                       // rd: the word tn cycles after the READ
            if (tn >= 5'd3) begin           // (words 2-14)
                if (!m0[7] && fh0[3]) begin
                    m0  <= {1'b1, tq1[3:0], fh0[2:0]};
                    mr0 <= hbq0[5 * fh0[2:0] +: 5];
                end
                if (!m1[7] && fh1[3]) begin
                    m1  <= {1'b1, tq1[3:0], fh1[2:0]};
                    mr1 <= hbq1[5 * fh1[2:0] +: 5];
                end
            end
            if (rburst[0]) rb_any[0] <= 1'b1;
            if (rburst[1]) rb_any[1] <= 1'b1;
            tn <= tn + 5'd1;
            if (tn == 5'd15)
                st <= (ph == 2'd1) ? S_GEND : S_WEND;
        end
        S_GEND: begin                       // a gate position: good or not, the runs
            pass = {m1[7], m0[7]};
            rb_seen <= rb_seen | rb_any;
            if (pass[0]) begin
                if (run_n0 == 6'd0) run_s0 <= sq;
                run_n0 <= run_n0 + 6'd1;
                if (run_n0 + 6'd1 > best_n0) begin
                    best_n0 <= run_n0 + 6'd1;
                    best_s0 <= (run_n0 == 6'd0) ? sq : run_s0;
                end
            end else
                run_n0 <= 6'd0;
            if (pass[1]) begin
                if (run_n1 == 6'd0) run_s1 <= sq;
                run_n1 <= run_n1 + 6'd1;
                if (run_n1 + 6'd1 > best_n1) begin
                    best_n1 <= run_n1 + 6'd1;
                    best_s1 <= (run_n1 == 6'd0) ? sq : run_s1;
                end
            end else
                run_n1 <= 6'd0;
            if (sq == 4 * (RT_HI - RT_LO) + 3)
                st <= S_GFIN;
            else begin
                sq  <= sq + 6'd1;
                cnt <= 17'd2;
                st  <= S_G;
            end
        end
        S_GFIN: begin                       // the middles; then the WSTEP sweep
            gq0 <= best_s0 + {1'b0, best_n0[5:1]};
            gq1 <= best_s1 + {1'b0, best_n1[5:1]};
            end0 <= (best_n0 == 6'd0) ? 3'd0 : 3'd1;
            end1 <= (best_n1 == 6'd0) ? 3'd0 : 3'd1;
            sw  <= 8'd0;
            ws0 <= 8'd0; ws1 <= 8'd0;
            wrun_n0 <= 6'd0; wrun_n1 <= 6'd0; wbest_n0 <= 6'd0; wbest_n1 <= 6'd0;
            wbest_s0 <= 8'd0; wbest_s1 <= 8'd0;
            ph  <= 2'd2;
            cnt <= 17'd2;
            st  <= S_G;
        end
        S_WEND: begin
            if (wlast) begin                // the last try, at the chosen WSTEP: LAT, OFF, WR
                lat0 <= m0[6:3]; off0 <= m0[2:0];
                lat1 <= m1[6:3]; off1 <= m1[2:0];
                if (m0[7]) wr0 <= mr0;
                if (m1[7]) wr1 <= mr1;
                end0 <= (end0 == 3'd0) ? 3'd0 : m0[7] ? 3'd7 : 3'd1;
                end1 <= (end1 == 3'd0) ? 3'd0 : m1[7] ? 3'd7 : 3'd1;
                cmd(0, C_PRE, 14'h0400, 3'd0);  // all banks
                cnt <= 17'd4;
                st  <= S_WAIT;
                st_after <= S_RUN;
            end else begin
                if (m0[7]) begin
                    if (wrun_n0 == 6'd0) wrun_s0 <= sw;
                    wrun_n0 <= wrun_n0 + 6'd1;
                    if (wrun_n0 + 6'd1 > wbest_n0) begin
                        wbest_n0 <= wrun_n0 + 6'd1;
                        wbest_s0 <= (wrun_n0 == 6'd0) ? sw : wrun_s0;
                    end
                end else
                    wrun_n0 <= 6'd0;
                if (m1[7]) begin
                    if (wrun_n1 == 6'd0) wrun_s1 <= sw;
                    wrun_n1 <= wrun_n1 + 6'd1;
                    if (wrun_n1 + 6'd1 > wbest_n1) begin
                        wbest_n1 <= wrun_n1 + 6'd1;
                        wbest_s1 <= (wrun_n1 == 6'd0) ? sw : wrun_s1;
                    end
                end else
                    wrun_n1 <= 6'd0;
                if (sw == WS_STEP * (WS_N - 1))
                    st <= S_WFIN;
                else begin
                    sw  <= sw + WS_STEP;
                    ws0 <= sw + WS_STEP; ws1 <= sw + WS_STEP;
                    cnt <= 17'd2;
                    st  <= S_G;
                end
            end
        end
        S_WFIN: begin                       // the middles, and the last try there
            ws0 <= (wbest_s0 == 8'd0) ? 8'd0 : wbest_s0 + WS_STEP * {2'd0, wbest_n0[5:1]};
            ws1 <= (wbest_s1 == 8'd0) ? 8'd0 : wbest_s1 + WS_STEP * {2'd0, wbest_n1[5:1]};
            if (wbest_n0 == 6'd0 && end0 != 3'd0) end0 <= 3'd1;
            if (wbest_n1 == 6'd0 && end1 != 3'd0) end1 <= 3'd1;
            wlast <= 1'b1;
            cnt <= 17'd4;
            st  <= S_G;
        end
        S_WAIT: if (cnt == 0) begin
            st <= st_after;
            if (st_after == S_RUN)
                cal_done <= 1'b1;
        end

        // ---- running: a refresh when due, else the head transaction
        S_RUN: begin
            if (ref_due) begin
                if (!all_closed) begin
                    if (pre_all_ok) begin
                        cmd(0, C_PRE, 14'h0400, 3'd0);
                        bopen <= 8'd0;
                        for (k = 0; k < 8; k = k + 1)
                            c_act[k] <= 4'd1;           // tRP
                    end
                end else if (act_all_ok && g_ref == 0) begin
                    cmd(0, C_REF, 14'h0000, 3'd0);
                    g_ref   <= 5'd17;                   // tRFC (160 ns: 17 cycles)
                    ref_due <= 1'b0;
                end
            end else if (hd_v && !hd_new && cmd_cs_n[0] && cmd_cs_n[2] && g_ref == 0) begin
                if (hd_hit) begin
                    if (hd_we ? (wrz[hd_bk] && g_wr == 0) : (rdz[hd_bk] && g_rd == 0)) begin
                        if (hd_we) begin
                            cmd(2, C_WR, hd_col, hd_bk);
                            w1  <= 1'b1;                // (its data: wd1, wm1 from hd)
                            c_pre[hd_bk] <= 4'd4;       // tWR after the data: PRE 5 cycles on
                            g_rd <= 4'd3;               // tWTR: READ 4 cycles on
                        end else begin
                            cmd(0, C_RD, hd_col, hd_bk);
                            if (RD_HOLD) begin hold <= 2'b11; hold2 <= 1'b1; end
                            rhist[0] <= 1'b1;           // (its tag: rtag[0] from hd)
                            g_wr <= 4'd1;               // the bus turns: WRITE 2 cycles on
                        end
                        hd_v <= 1'b0;
                    end
                end else if (bopen[hd_bk]) begin
                    if (prez[hd_bk]) begin
                        cmd(0, C_PRE, 14'h0000, hd_bk);
                        bopen[hd_bk] <= 1'b0;
                        c_act[hd_bk] <= 4'd1;           // tRP
                    end
                end else if (actz[hd_bk] && faw3 >= 3'd4) begin
                    cmd(0, C_ACT, hd_row, hd_bk);
                    bopen[hd_bk] <= 1'b1;
                    brow[14 * hd_bk +: 14] <= hd_row;
                    c_rd[hd_bk]  <= 4'd1;               // tRCD: READ 2 cycles on
                    c_wr[hd_bk]  <= 4'd0;               // (WRITE in slot 2: 6 clocks)
                    c_pre[hd_bk] <= 4'd3;               // tRAS: PRE 4 cycles on
                    c_act[hd_bk] <= 4'd4;               // tRC: ACT 5 cycles on
                    faw0 <= 3'd0; faw1 <= faw0; faw2 <= faw1; faw3 <= faw2;
                end
            end
        end
        default: st <= S_LOCK;
        endcase

        if (!run_ok) begin
            st <= S_LOCK;
            phy_rst <= 1'b1;
            lane_rst <= 1'b1;
            reset_n <= 1'b0;
            cmd_a   <= 56'd0;               // (slots 1 and 3 carry no command: their address stays 0)
            cmd_ba  <= 12'd0;
            cke <= 1'b0;
            cal_done <= 1'b0;
            tq_r <= 3'd0;
            rq_w <= 4'd0;
            ref_due <= 1'b0;
            rc <= REF_CYC[10:0];
            w1 <= 1'b0; w2 <= 1'b0; w3 <= 1'b0;
            c1 <= 1'b0; c2 <= 1'b0; c3 <= 1'b0;
            rhist <= 16'd0;
            rb_seen <= 2'b00;
            g_rd <= 4'd0; g_wr <= 4'd0; g_ref <= 5'd0;
            bopen <= 8'd0;
            hd_v  <= 1'b0;
            for (k = 0; k < 8; k = k + 1) begin
                c_rd[k] <= 4'd0; c_wr[k] <= 4'd0; c_pre[k] <= 4'd0; c_act[k] <= 4'd0;
            end
            faw0 <= 3'd7; faw1 <= 3'd7; faw2 <= 3'd7; faw3 <= 3'd7;
            gq0 <= 6'd0; gq1 <= 6'd0; lat0 <= 4'd8; lat1 <= 4'd8;
            off0 <= 3'd0; off1 <= 3'd0; ws0 <= 8'd0; ws1 <= 8'd0;
            wr0 <= 5'd8; wr1 <= 5'd8;
            end0 <= 3'd0; end1 <= 3'd0;
            best_n0 <= 6'd0; best_n1 <= 6'd0;
        end
    end

    // calibration results: per lane {C, B, A}
    wire [7:0] wsr0 = wbest_s0 / WS_STEP, wsr1 = wbest_s1 / WS_STEP;
    assign cal_info = {wsr1[4:0], wbest_n1, wr1, ws1, lat1, off1, rb_seen[1],
                       end1 == 3'd7, end1, gq1, best_n1,
                       wsr0[4:0], wbest_n0, wr0, ws0, lat0, off0, rb_seen[0],
                       end0 == 3'd7, end0, gq0, best_n0};

    // diagnostics: rd holds a calibration try's word (phase 1: the gate sweep, try sq;
    // 2: WSTEP's, try sw / WS_STEP; word tn after the READ)
    wire [7:0] swn = sw / WS_STEP;
    assign cal_dbg = {st == S_LOOK, ph, (ph == 2'd1) ? sq : swn[5:0], tn[3:0]};

endmodule
