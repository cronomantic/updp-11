// updp11_psram.v - Controller for a HyperBus PSRAM (the Winbond W955D8MBYA
// inside the Gowin GW1NR-9 of the Tang Nano 9K), behind the cache
//
// The same interface as updp11_sqi (the serial SRAM of the Xyloni) on the
// system's clock (clk): bursts of WORDS words (one cache line, 16 bytes) to
// write or read, at an address aligned to the line. The bus runs on its own
// clock, clkp (63 MHz, with clkp90 for CK: updp11_psram_phy), one 16-bit word
// per CK cycle; the two sides meet through a request and an answer that cross
// with toggles (the address, the direction and the words wait in registers).
//
// The transactions (W955D8MBYA datasheet, HyperBus): CS# low, three CK cycles
// of command and address (CA, 48 bits, 6 bytes, the first on the rising edge),
// the initial latency and the data, first byte (bits 15-8 of the word) on the
// rising edge of CK; a write with RWDS low (no byte masked), a read with RWDS
// as the strobe of the PSRAM. The CA asks for a linear burst, but the dies of
// the GW1NR-9 wrap every burst at CR0's length anyway (seen on the board: with
// 16-byte wraps the 16-word calibration never passed); the system's bursts are
// 16 bytes, aligned, and the calibration's 32, aligned, so a wrap of 32 bytes
// fits them all. CR0 is written at start-up: fixed latency (twice the count,
// always), a count of 3 (up to 83 MHz), wrapped bursts of 32 bytes.
//
// Calibration, at start-up, as the PSRAM gives a read byte from 1 to 5.5 ns
// after each CK edge (its tCKD): the inputs go through an IODELAY (128 steps
// of 25 ps) and an IDDR, and byte A can be taken at the rising or the falling
// edge of clkp (phase p). Three steps:
//   1. Every delay with both phases, reading 16 words: a setting is good if RWDS
//      gives exactly 16 words, one after the other (that needs no data). The
//      middle of the longest good run is kept.
//   2. The write latency (the CK cycle of the first data word): written with
//      each candidate and read back until the pattern comes back.
//   3. Step 1 again, now comparing the pattern too, for the final setting.
// The test words go to the last 32 bytes of the last die (with mapping, inside
// the I/O page, never RAM) and to the first 32 bytes of the others (the low
// vectors, which the ROM writes at every boot). cal_info tells the result,
// two words per die (die 0 in the low bits; the SoC reads them at 176060):
//   A: 15 good, 14 phase, 13-7 delay, 6-2 write latency, 1 RWDS was seen high,
//      0 DQ brought some 1 (in the calibration reads)
//   B: 15-14 where it ended (0 the RWDS sweep found nothing, 1 no write latency
//      worked, 2 the final sweep failed, 3 good), 13 0, 12-8 the most words a
//      calibration read got, 7-0 the longest good run of the last sweep
//
// Two dies (DIES = 2, as in the GW1NR-9, 8 MB): each has its own pins (its own
// updp11_psram_phy) except the data out, which both take; the highest address
// bit picks the die. Each one is calibrated by itself, one after the other,
// and keeps its phase and latency (its delay is in its own IODELAYs).
//
// Write (system side): wdata holds word 0 when start is given; the controller
// asks for the other seven with wnext, one per cycle (the cache gives each one
// two cycles after it is asked), and keeps them before it sends the request.
// Read: rvalid with each word in rdata, in order, one per cycle.

module updp11_psram #(
    parameter        AW       = 18,         // byte address bits (up to 22: 4 MB; 23 with two dies)
    parameter        DIES     = 1,          // 1 or 2 (then the top address bit picks the die)
    parameter        WORDS    = 8,          // words per burst (a 16-byte line)
    parameter        INIT_CYC = 10000,      // clkp cycles after the reset (150 us at 63 MHz: 9450)
    parameter        RST_CYC  = 16,         // clkp cycles of RESET# low (at least 200 ns)
    parameter [15:0] CR0      = 16'h8FEF,   // normal, 50 ohm, latency 3, fixed, wrapped 32 bytes
    parameter        LAT_LO   = 6,          // write latencies tried (the CK cycle of the
    parameter        LAT_HI   = 12,         // first data word)
    parameter        LAT_DEF  = 8           // the one used if none works
) (
    input  wire          clk,               // system
    input  wire          rst,
    output wire          ready,             // initialisation done
    output wire          busy,

    input  wire          start,             // pulse: start a burst (with !busy and ready)
    input  wire          we,                // 1 write, 0 read
    input  wire [AW-1:0] addr,              // byte address (aligned to the line)
    input  wire [15:0]   wdata,
    output reg           wnext,             // pulse: wdata taken, provide the next one
    output reg  [15:0]   rdata,
    output reg           rvalid,            // pulse: rdata valid

    // Calibration result (clkp side, stable once ready), per die (die 0 in the low
    // bits): {B, A}, as above
    output wire [32*DIES-1:0] cal_info,

    // To updp11_psram_phy (clkp side): one per die; dq_a, dq_b and reset_n go to all
    input  wire              clkp,
    output reg               reset_n,
    output reg  [DIES-1:0]   ck_en,
    output reg  [DIES-1:0]   cs_n,
    output reg  [7:0]        dq_a,
    output reg  [7:0]        dq_b,
    output reg  [DIES-1:0]   dq_oe,
    output reg  [DIES-1:0]   rwds_oe,
    input  wire [8*DIES-1:0] q_r,
    input  wire [8*DIES-1:0] q_f,
    input  wire [DIES-1:0]   rwds_r,
    input  wire [DIES-1:0]   rwds_f,
    output reg  [DIES-1:0]   dly_set,
    output reg               dly_up,
    output reg  [DIES-1:0]   dly_tick
);

    localparam CAL_WORDS = 16;
    localparam WATCH     = 10;              // reads: words looked for from this CK cycle (the
                                            // high RWDS of the CA is seen up to about 9; the
                                            // data, from about 12)
    localparam TIMEOUT   = 72;              // a read with no data: give up
    localparam [20:0] CAL_TOP = 21'h1FFFF0; // the last 32 bytes of a die (word address)
    localparam WB        = (WORDS > 1) ? $clog2(WORDS) : 1;

    // ================================================================ system side
    localparam S_IDLE = 2'd0, S_FILL = 2'd1, S_WAIT = 2'd2, S_OUT = 2'd3;
    reg  [1:0]    st;
    reg  [4:0]    c;
    reg  [15:0]   wbuf [0:WORDS-1];
    reg  [15:0]   rbuf [0:WORDS-1];         // (written on the clkp side)
    reg  [AW-1:0] a_s;
    reg           we_s;
    reg           req_t = 1'b0;             // toggles: a request
    reg           ack_t = 1'b0;             // (clkp side) toggles: done
    reg  [2:0]    ack_s = 3'd0;             // ack_t synchronised
    reg  [2:0]    rdy_s = 3'd0;
    reg           cal_done = 1'b0;          // (clkp side)
    assign busy  = (st != S_IDLE) | rvalid;     // (until the last word is out)
    assign ready = rdy_s[2];

    always @(posedge clk) begin
        wnext  <= 1'b0;
        rvalid <= 1'b0;
        ack_s  <= {ack_s[1:0], ack_t};
        rdy_s  <= {rdy_s[1:0], cal_done};
        if (rst) begin
            st <= S_IDLE;
        end else case (st)
        S_IDLE: if (start) begin
            a_s  <= addr;
            we_s <= we;
            c    <= 5'd0;
            if (we) begin
                wbuf[0] <= wdata;
                st      <= S_FILL;
            end else begin
                req_t <= ~req_t;
                st    <= S_WAIT;
            end
        end
        S_FILL: begin                       // the other words, two cycles after each wnext
            c <= c + 5'd1;
            if (c < WORDS - 1)
                wnext <= 1'b1;
            if (c >= 3 && c <= WORDS + 1)
                wbuf[c - 2] <= wdata;
            if (c == WORDS + 1) begin
                req_t <= ~req_t;
                st    <= S_WAIT;
            end
        end
        S_WAIT: if (ack_s[2] != ack_s[1]) begin
            c  <= 5'd0;
            st <= we_s ? S_IDLE : S_OUT;
        end
        S_OUT: begin
            rdata  <= rbuf[c[WB-1:0]];
            rvalid <= 1'b1;
            c      <= c + 5'd1;
            if (c == WORDS - 1)
                st <= S_IDLE;
        end
        endcase
    end

    // ================================================================= clkp side
    reg  [2:0] rst_p = 3'b111;              // the reset, synchronised
    always @(posedge clkp)
        rst_p <= {rst_p[1:0], rst};
    wire rstp = rst_p[2];

    reg  [1:0] req_s = 2'd0;
    always @(posedge clkp)
        req_s <= {req_s[0], req_t};
    reg        req_seen = 1'b0;             // the last request taken
    reg        acked;                       // the answer of this one is out

    // ---- The test pattern: every bit changes from byte to byte
    function [15:0] pat(input [4:0] i);
        reg [7:0] lo;
        begin
            lo  = 8'h5A ^ {i[3:0], i[3:0]} ^ {8{i[0]}} ^ {i[4], 7'd0};
            pat = {~lo, lo};
        end
    endfunction

    // ---- The CA of a memory transaction: linear burst (CR0's wrap, on the chip),
    // word address A20-A0
    function [47:0] mkca(input rd, input [21:0] w);
        mkca = {rd, 1'b0, 1'b1, 11'd0, w[20:9], w[8:3], 13'd0, w[2:0]};
    endfunction
    wire [23:0] a_x    = {{(24 - AW){1'b0}}, a_s};
    wire [21:0] wa_sys = {1'b0, a_x[21:1]};         // the word in its die
    wire        dd_sys = (DIES > 1) & a_x[22];      // the die
    localparam [47:0] CA_CR0 = 48'h6000_0100_0000;      // write, register space, CR0

    // ---- The bus engine: one transaction
    localparam E_CR0 = 2'd0, E_WR = 2'd1, E_RD = 2'd2;
    reg         e_run = 1'b0, e_done_t = 1'b0;  // running; (pulse) finished
    reg  [1:0]  e_kind;
    reg         e_pat;                      // write the pattern / compare it on reads
    reg  [4:0]  e_nw;                       // words
    reg  [4:0]  e_lat;                      // write latency (CK cycle of the first word)
    reg  [47:0] e_ca;
    reg  [6:0]  j;                          // CK cycle of the transaction
    reg  [1:0]  e_src;                      // where the CA comes from: CR0, the test words, the system
    reg  [1:0]  e_tail;                     // 3: set-up (the CA); 0: on the bus; 1, 2: CS# high, the gap
    reg  [2:0]  e_gap;
    reg  [2:0]  e_ph;                       // one-hot: CA (CK cycles 0-2), the CR0 word (3), after
    // the die of the transaction
    reg         dd;                         // its number
    wire [DIES-1:0] dm = (DIES > 1 && dd) ? {1'b1, {(DIES-1){1'b0}}} : {{(DIES-1){1'b0}}, 1'b1};
    wire [7:0]  q_r_d    = (DIES > 1 && dd) ? q_r[8*DIES-1 -: 8] : q_r[7:0];
    wire [7:0]  q_f_d    = (DIES > 1 && dd) ? q_f[8*DIES-1 -: 8] : q_f[7:0];
    wire        rwds_r_d = (DIES > 1 && dd) ? rwds_r[DIES-1] : rwds_r[0];
    wire        rwds_f_d = (DIES > 1 && dd) ? rwds_f[DIES-1] : rwds_f[0];
    wire [21:0] wa_cal   = (dd == DIES - 1) ? {1'b0, CAL_TOP} : 22'd0;
    // read capture
    reg         p;                          // phase: 0 byte A at the rising edge, 1 at the falling
    reg  [7:0]  qf_d;                       // the falling-edge sample of the cycle before
    reg         rf_d;
    reg  [7:0]  ba, bb;                     // the two bytes of a possible word (registered)
    reg         isw;                        // they are a word: RWDS high with A, low with B
    reg  [4:0]  nw;                         // words received
    reg         got;                        // some word came already
    reg         e_ok;                       // the read was right
    reg         rd_end;                     // all words in
    // write data: a word counter that starts when the latency is over
    reg  [6:0]  w_first, w_last;            // CK cycles of the first word and of the end
    reg         w_on;                       // the data phase
    reg  [4:0]  wk;                         // the word being sent
    wire [15:0] ww  = e_pat ? pat(wk) : wbuf[wk[WB-1:0]];

    // ---- The steps of the start-up and the requests
    localparam F_RST = 5'd0, F_INIT = 5'd1, F_CR0 = 5'd2, F_SWEEP = 5'd3, F_SWRD = 5'd4,
               F_SWNEXT = 5'd5, F_MOVE = 5'd6, F_LATW = 5'd7, F_LATR = 5'd8, F_IDLE = 5'd9,
               F_OP = 5'd10, F_SETTLE = 5'd11, F_RUN = 5'd12, F_BEST = 5'd13, F_PICK = 5'd14,
               F_INIT2 = 5'd15, F_DIE = 5'd16;
    reg  [4:0]  fs = F_RST, fs_after;
    reg  [15:0] cnt;                        // waits: counts down...
    reg         cnt_z;                      // ...and this says it is over (a cycle after 1)
    reg         d_last;                     // d is 127
    reg         mode;                       // sweep: 0 RWDS only, 1 with the pattern
    reg  [6:0]  d, d_to;                    // the delay now, and the one wanted
    reg         d_at, d_wait;               // d is d_to (registered); wait for it
    reg  [6:0]  cur_s0, cur_s1, best_s0, best_s1;   // runs of good settings, per phase
    reg  [7:0]  cur_n0, cur_n1, best_n0, best_n1;
    reg         pass0, pass1;
    reg         cal_ok;
    reg  [4:0]  lat;
    // what each die got
    reg  [DIES-1:0]   ok_v, p_v;
    reg  [7*DIES-1:0] d_v;
    reg  [5*DIES-1:0] lat_v;
    // and how it went (diagnosis)
    reg               rw_any, dq_any;       // this die: RWDS high, DQ with a 1, in a calibration read
    reg  [4:0]        maxw;                 // the most words a calibration read got
    reg  [7:0]        run;                  // the longest good run of the last sweep
    reg               s1_ok, lat_bad;       // step 1 found a run; no latency worked
    reg  [DIES-1:0]   rw_v, dq_v;
    reg  [2*DIES-1:0] st_v;
    reg  [5*DIES-1:0] maxw_v;
    reg  [8*DIES-1:0] run_v;
    genvar gi;
    generate for (gi = 0; gi < DIES; gi = gi + 1) begin : g_info
        assign cal_info[32*gi +: 32] = {st_v[2*gi +: 2], 1'b0, maxw_v[5*gi +: 5], run_v[8*gi +: 8],
                                        ok_v[gi], p_v[gi], d_v[7*gi +: 7], lat_v[5*gi +: 5],
                                        rw_v[gi], dq_v[gi]};
    end endgenerate

    localparam C_CR0 = 2'd0, C_CAL = 2'd1, C_SYS = 2'd2;
    task start_op(input [1:0] kind, input pt, input [4:0] n, input [4:0] l, input [1:0] src);
        begin
            e_kind <= kind;
            e_pat  <= pt;
            e_nw   <= n;
            e_lat  <= l;
            e_src  <= src;
            e_run  <= 1'b1;
            j      <= 7'd0;
            e_tail <= 2'd3;
            e_gap  <= 3'd0;
            rd_end <= 1'b0;
        end
    endtask

    always @(posedge clkp) begin
        e_done_t <= 1'b0;
        dly_tick <= {DIES{1'b0}};
        qf_d     <= q_f_d;
        rf_d     <= rwds_f_d;
        ba       <= p ? qf_d   : q_r_d;
        bb       <= p ? q_r_d  : q_f_d;
        isw      <= p ? (rf_d & ~rwds_r_d) : (rwds_r_d & ~rwds_f_d);

        // ---------------------------------------------------- the engine
        if (e_run) begin
            if (e_tail == 2'd3) begin           // set-up: the CA, the data phase
                e_ca    <= (e_src == C_CR0) ? CA_CR0 :
                           mkca(e_kind == E_RD, (e_src == C_CAL) ? wa_cal : wa_sys);
                w_first <= {2'b00, e_lat} - 7'd1;
                w_last  <= {2'b00, e_lat} + {2'b00, e_nw} - 7'd1;
                w_on    <= 1'b0;
                wk      <= 5'd0;
                e_ph    <= 3'b001;
                e_tail  <= 2'd0;
            end else if (e_tail == 2'd0) begin
                j       <= j + 7'd1;
                cs_n    <= ~dm;
                ck_en   <= dm;
                dq_oe   <= {DIES{1'b0}};
                rwds_oe <= {DIES{1'b0}};
                if (j == 7'd2)
                    e_ph <= 3'b010;
                else if (e_ph[1])
                    e_ph <= 3'b100;
                if (e_ph[0]) begin              // the CA: CK cycles 0-2
                    {dq_a, dq_b} <= e_ca[47:32];
                    e_ca  <= {e_ca[31:0], 16'd0};
                    dq_oe <= dm;
                end
                case (e_kind)
                E_CR0: if (e_ph[1]) begin       // the register: right after the CA
                    {dq_a, dq_b} <= CR0;
                    dq_oe <= dm;
                end else if (e_ph[2]) begin
                    ck_en  <= {DIES{1'b0}};
                    e_tail <= 2'd1;
                end
                E_WR: if (j >= 7'd3) begin
                    if (j >= 7'd4)              // RWDS low: no byte masked
                        rwds_oe <= dm;
                    if (j == w_first)
                        w_on <= 1'b1;           // the words from the next cycle
                    if (w_on) begin
                        {dq_a, dq_b} <= ww;
                        dq_oe <= dm;
                        wk    <= wk + 5'd1;
                        if (j == w_last)
                            w_on <= 1'b0;
                    end else if (j > w_last) begin
                        ck_en   <= {DIES{1'b0}};
                        rwds_oe <= {DIES{1'b0}};
                        e_tail  <= 2'd1;
                    end
                end
                default: if (rd_end || j >= TIMEOUT) begin
                    ck_en  <= {DIES{1'b0}};
                    e_tail <= 2'd1;
                end
                endcase
            end else if (e_tail == 2'd1) begin  // CS# high after the last CK
                cs_n   <= {DIES{1'b1}};
                e_tail <= 2'd2;
            end else begin                      // tRWR: at least 36 ns high
                e_gap <= e_gap + 3'd1;
                if (e_gap == 3'd3) begin
                    e_run    <= 1'b0;
                    e_done_t <= 1'b1;
                end
            end
        end

        // ---------------------------------------------------- read capture
        if (e_run && e_kind == E_RD && e_tail == 2'd0) begin
            if (j == 7'd0) begin
                nw     <= 5'd0;
                got    <= 1'b0;
                e_ok   <= 1'b1;
                rd_end <= 1'b0;
            end else if (j >= WATCH && !rd_end) begin
                if (isw) begin
                    nw  <= nw + 5'd1;
                    got <= 1'b1;
                    if (e_pat) begin
                        if ({ba, bb} != pat(nw))
                            e_ok <= 1'b0;
                    end else if (nw < WORDS)
                        rbuf[nw[WB-1:0]] <= {ba, bb};
                    if (nw == e_nw - 5'd1)
                        rd_end <= 1'b1;
                end else if (got)
                    e_ok <= 1'b0;               // a gap among the words
                if (j >= TIMEOUT - 1)
                    e_ok <= 1'b0;               // not all of them
            end
            if (e_src == C_CAL) begin           // (diagnosis: what the PSRAM gives back)
                if (j >= 7'd4 && (rwds_r_d || rwds_f_d))
                    rw_any <= 1'b1;
                if (j >= WATCH && (q_r_d != 8'd0 || q_f_d != 8'd0))
                    dq_any <= 1'b1;
            end
        end
        if (e_done_t && e_kind == E_RD && e_src == C_CAL && nw > maxw)
            maxw <= nw;

        // ---------------------------------------------------- the steps
        if (cnt != 16'd0)
            cnt <= cnt - 16'd1;
        cnt_z <= (cnt == 16'd1);
        d_at  <= (d == d_to);               // (out of the steps' logic: timing)
        if (rstp) begin
            fs       <= F_RST;
            cnt      <= RST_CYC;
            cnt_z    <= 1'b0;
            reset_n  <= 1'b0;
            cs_n     <= {DIES{1'b1}};
            ck_en    <= {DIES{1'b0}};
            dq_oe    <= {DIES{1'b0}};
            rwds_oe  <= {DIES{1'b0}};
            dq_a     <= 8'd0;
            dq_b     <= 8'd0;
            e_run    <= 1'b0;
            cal_done <= 1'b0;
            cal_ok   <= 1'b0;
            dly_set  <= {DIES{1'b1}};
            dly_up   <= 1'b1;
            d        <= 7'd0;
            p        <= 1'b0;
            lat      <= LAT_DEF[4:0];
            dd       <= 1'b0;
            ok_v     <= {DIES{1'b0}};
            p_v      <= {DIES{1'b0}};
            d_v      <= {(7*DIES){1'b0}};
            lat_v    <= {DIES{LAT_DEF[4:0]}};
            rw_v     <= {DIES{1'b0}};
            dq_v     <= {DIES{1'b0}};
            st_v     <= {(2*DIES){1'b0}};
            maxw_v   <= {(5*DIES){1'b0}};
            run_v    <= {(8*DIES){1'b0}};
            rw_any   <= 1'b0;
            dq_any   <= 1'b0;
            maxw     <= 5'd0;
            run      <= 8'd0;
            s1_ok    <= 1'b0;
            lat_bad  <= 1'b0;
            rd_end   <= 1'b0;
            mode     <= 1'b0;
        end else case (fs)
        F_RST: if (cnt_z) begin
            reset_n <= 1'b1;
            cnt     <= INIT_CYC;
            cnt_z   <= 1'b0;
            fs      <= F_INIT;
        end
        F_INIT: if (cnt_z)
            fs <= F_INIT2;
        F_INIT2: begin                          // (again for each die)
            start_op(E_CR0, 1'b0, 5'd1, 5'd0, C_CR0);
            fs <= F_CR0;
        end
        F_CR0: if (e_done_t) begin
            mode <= 1'b0;
            fs   <= F_SWEEP;
        end

        // ---- A sweep: every delay, both phases
        F_SWEEP: begin
            dly_set  <= dm;                     // back to 0
            d        <= 7'd0;
            cur_n0   <= 8'd0;  cur_n1  <= 8'd0;
            best_n0  <= 8'd0;  best_n1 <= 8'd0;
            p        <= 1'b0;
            d_last   <= 1'b0;
            cnt      <= 16'd8;
            cnt_z    <= 1'b0;
            fs_after <= F_SWRD;
            fs       <= F_SETTLE;
        end
        F_SETTLE: begin                         // let the delay settle
            dly_set <= {DIES{1'b0}};
            if (cnt_z) begin
                start_op(E_RD, mode, CAL_WORDS[4:0], 5'd0, C_CAL);
                fs <= fs_after;
            end
        end
        F_SWRD: if (e_done_t) begin
            if (!p) begin                       // the same delay, the other phase
                pass0 <= e_ok;
                p     <= 1'b1;
                start_op(E_RD, mode, CAL_WORDS[4:0], 5'd0, C_CAL);
            end else begin
                pass1 <= e_ok;
                p     <= 1'b0;
                fs    <= F_RUN;
            end
        end
        F_RUN: begin                            // the runs of good delays, per phase
            if (pass0) begin
                if (cur_n0 == 8'd0) cur_s0 <= d;
                cur_n0 <= cur_n0 + 8'd1;
            end else
                cur_n0 <= 8'd0;
            if (pass1) begin
                if (cur_n1 == 8'd0) cur_s1 <= d;
                cur_n1 <= cur_n1 + 8'd1;
            end else
                cur_n1 <= 8'd0;
            fs <= F_BEST;
        end
        F_BEST: begin                           // the longest ones
            if (cur_n0 > best_n0) begin
                best_n0 <= cur_n0;
                best_s0 <= cur_s0;
            end
            if (cur_n1 > best_n1) begin
                best_n1 <= cur_n1;
                best_s1 <= cur_s1;
            end
            fs <= F_SWNEXT;
        end
        F_SWNEXT: if (d_last) begin             // the end: the longest run of the two phases
            cal_ok <= (best_n0 != 8'd0 || best_n1 != 8'd0);
            p      <= (best_n1 > best_n0);
            dly_up <= 1'b0;
            fs     <= F_PICK;
        end else begin                          // one more step
            dly_up   <= 1'b1;
            dly_tick <= dm;
            d        <= d + 7'd1;
            d_last   <= (d == 7'd126);
            cnt      <= 16'd8;
            cnt_z    <= 1'b0;
            fs_after <= F_SWRD;
            fs       <= F_SETTLE;
        end
        F_PICK: begin                           // and its middle
            d_to   <= !cal_ok ? 7'd0 : p ? best_s1 + best_n1[7:1] : best_s0 + best_n0[7:1];
            run    <= p ? best_n1 : best_n0;
            if (!mode)
                s1_ok <= cal_ok;
            d_wait <= 1'b1;
            fs     <= F_MOVE;
        end
        F_MOVE: if (dly_tick != {DIES{1'b0}} || d_wait) begin
            d_wait <= 1'b0;                 // (d_at follows d a cycle later)
        end else if (!d_at) begin
            dly_tick <= dm;
            d        <= d - 7'd1;
        end else if (!mode) begin               // after step 1: the latency
            lat <= LAT_LO[4:0];
            start_op(E_WR, 1'b1, CAL_WORDS[4:0], LAT_LO[4:0], C_CAL);
            fs  <= F_LATW;
        end else                                // after step 3: this die is done
            fs <= F_DIE;

        // ---- The write latency: write the pattern, read it back
        F_LATW: if (e_done_t) begin
            start_op(E_RD, 1'b1, CAL_WORDS[4:0], 5'd0, C_CAL);
            fs <= F_LATR;
        end
        F_LATR: if (e_done_t) begin
            if (e_ok) begin
                mode <= 1'b1;                   // step 3
                fs   <= F_SWEEP;
            end else if (lat == LAT_HI[4:0]) begin
                cal_ok  <= 1'b0;                // none: give up
                lat     <= LAT_DEF[4:0];
                lat_bad <= 1'b1;
                fs      <= F_DIE;
            end else begin
                lat <= lat + 5'd1;
                start_op(E_WR, 1'b1, CAL_WORDS[4:0], lat + 5'd1, C_CAL);
                fs  <= F_LATW;
            end
        end

        // ---- A die done: keep what it got, then the next one, or ready
        F_DIE: begin
            ok_v[dd]         <= cal_ok;
            p_v[dd]          <= p;
            d_v[7*dd +: 7]   <= d;
            lat_v[5*dd +: 5] <= lat;
            rw_v[dd]         <= rw_any;
            dq_v[dd]         <= dq_any;
            maxw_v[5*dd +: 5] <= maxw;
            run_v[8*dd +: 8] <= run;
            st_v[2*dd +: 2]  <= !s1_ok ? 2'd0 : lat_bad ? 2'd1 : !cal_ok ? 2'd2 : 2'd3;
            rw_any  <= 1'b0;                    // (for the next die)
            dq_any  <= 1'b0;
            maxw    <= 5'd0;
            run     <= 8'd0;
            s1_ok   <= 1'b0;
            lat_bad <= 1'b0;
            if (dd == DIES - 1) begin
                cal_done <= 1'b1;
                fs       <= F_IDLE;
            end else begin
                dd     <= 1'b1;
                cal_ok <= 1'b0;
                lat    <= LAT_DEF[4:0];
                mode   <= 1'b0;
                fs     <= F_INIT2;
            end
        end

        // ---- Requests from the system side
        // (the answer goes as soon as the words are in, or out: CS# and the gap
        // follow while the system side carries on)
        F_IDLE: if (req_s[1] != req_seen) begin
            req_seen <= req_s[1];
            acked    <= 1'b0;
            dd       <= dd_sys;
            p        <= p_v[dd_sys];
            start_op(we_s ? E_WR : E_RD, 1'b0, WORDS[4:0], lat_v[5*dd_sys +: 5], C_SYS);
            fs <= F_OP;
        end
        F_OP: begin
            if (!acked && (e_kind == E_RD ? rd_end : e_tail != 2'd0)) begin
                ack_t <= ~ack_t;
                acked <= 1'b1;
            end
            if (e_done_t) begin
                if (!acked)
                    ack_t <= ~ack_t;
                fs <= F_IDLE;
            end
        end
        endcase
    end

endmodule
