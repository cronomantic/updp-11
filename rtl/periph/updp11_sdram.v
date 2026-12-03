// updp11_sdram.v - Controller for an SDR SDRAM of 32 bits (the one inside the
// GW2AR-18 of the Tang Nano 20K: 4 banks x 2048 rows x 256 columns, 8 MB),
// with four clients: the cache, the video, the sound and the blitter
//
// Everything runs on the system's clock (clk): the SDRAM's own clock is clk
// inverted (the board makes it), so it samples the commands, the addresses
// and the write data that leave on a rising edge of clk half a cycle later,
// and the read data it gives TAC after its edge are taken RD_LAT rising edges
// of clk after the READ: with CAS latency 2 that would be 2, but on the Tang
// Nano 20K at 50.4 MHz the data came a cycle later (the clock going out and the
// data coming back take 5 to 24 ns more than TAC), so RD_LAT is 3; at 25.2 MHz
// the same delay needs 2.
//
// One word a cycle: bursts of 1 (the mode register: CAS latency 2, bursts of
// 1), a READ or a WRITE command every cycle while the rows are open, so a run
// of words goes at 4 bytes a cycle. Rows are left open until another row of
// the same bank or a refresh needs the bank (PRECHARGE, then ACTIVE: two
// cycles, three if the row opened less than tRAS before). Word address ->
// column bits 7-0, bank 9-8, row 20-10 (byte address: 9-2, 11-10, 22-12): 1 KB
// of a row, then the next bank.
//
// The clients:
//  - The cache (c): the interface of updp11_sqi and updp11_psram. Bursts of
//    WORDS = 8 words of 16 bits (one 16-byte line, four 32-bit words: word w
//    is the cache's words 2w, low half, and 2w + 1, high half), at an address
//    aligned to the line. Write: wdata holds word 0 when start is given; the
//    controller asks for the other seven with wnext, one per cycle (the cache
//    gives each one two cycles after it is asked), then writes the line.
//    Read: rvalid with each 16-bit word in rdata, in order, one per cycle,
//    from the cycle after the first 32-bit word comes in. A request is kept
//    from start until it can be served (the cache gives start two cycles
//    after it saw busy low).
//  - The video (v), the sound (a) and the blitter (b): runs of 1 to 1023
//    32-bit words at a word address, given with a pulse of *_req while *_busy
//    is low. The video and the sound only read; the blitter reads or writes
//    (b_we). Read words come out in
//    order in *_rdata with *_rvalid. Write words are taken from b_wdata and
//    b_wmask (a 1 keeps that byte: the SDRAM's DQM) in the cycle b_wnext is
//    high (combinational): the next one must be there in the next cycle.
//    *_busy stays high until the last word is written or has come out.
//
// Who goes: the video, then the cache, then the sound, then the blitter. A
// client keeps the SDRAM until its run ends or, for the video, the sound and
// the blitter, until the end of a group of 8 words (aligned) when another one
// is waiting; a cache line is never cut. A refresh (AUTO REFRESH every REF_CYC cycles, at most 15.6 us)
// goes in between: PRECHARGE ALL, then REFRESH.
//
// Start-up: INIT_CYC cycles of NOP (at least 200 us), PRECHARGE ALL, two AUTO
// REFRESH, LOAD MODE REGISTER, then ready. The waits in cycles hold up to 55
// MHz: one cycle covers tRCD and tRP (18 ns) and tWR (12 ns), T_RAS cycles
// tRAS (42 ns), T_RFC cycles tRFC (60 ns), and a WRITE goes 3 cycles after a
// READ at least (the data bus turns round).

module updp11_sdram #(
    parameter        AW       = 23,         // byte address bits of the cache's side (up to 23)
    parameter        WORDS    = 8,          // words of 16 bits per cache burst (must be 8)
    parameter        INIT_CYC = 5100,       // power-up wait (200 us at 25.2 MHz: 5040)
    parameter        REF_CYC  = 380,        // cycles between refreshes (15.6 us at 25.2 MHz: 393)
    parameter        RD_LAT   = 3,          // cycles from the READ command to its word in
                                            // (3 at 50.4 MHz on the board, 2 at 25.2)
    parameter        T_RFC    = 4,          // cycles from AUTO REFRESH to the next command
    parameter        T_RAS    = 3,          // cycles from ACTIVE to PRECHARGE (1 to 3)
    parameter        RW_GAP   = 3,          // cycles from a READ to a WRITE (1 to 3)
    parameter [10:0] MODE     = 11'h020     // burst write, CAS latency 2, sequential, burst of 1
) (
    input  wire          clk,
    input  wire          rst,
    output wire          ready,             // initialisation done

    // The cache
    output wire          busy,
    input  wire          start,             // pulse: start a burst (with !busy and ready)
    input  wire          we,                // 1 write, 0 read
    input  wire [AW-1:0] addr,              // byte address (aligned to the line)
    input  wire [15:0]   wdata,
    output reg           wnext,             // pulse: wdata taken, provide the next one
    output reg  [15:0]   rdata,
    output reg           rvalid,            // pulse: rdata valid

    // The video: reads
    input  wire          v_req,
    input  wire [20:0]   v_addr,            // word address
    input  wire [9:0]    v_len,             // words (1-1023)
    output wire          v_busy,
    output reg  [31:0]   v_rdata,
    output reg           v_rvalid,

    // The sound: reads
    input  wire          a_req,
    input  wire [20:0]   a_addr,
    input  wire [9:0]    a_len,
    output wire          a_busy,
    output reg  [31:0]   a_rdata,
    output reg           a_rvalid,

    // The blitter: reads and writes
    input  wire          b_req,
    input  wire          b_we,
    input  wire [20:0]   b_addr,
    input  wire [9:0]    b_len,
    output wire          b_busy,
    input  wire [31:0]   b_wdata,
    input  wire [3:0]    b_wmask,           // 1: keep that byte
    output wire          b_wnext,           // (combinational) b_wdata taken this cycle
    output reg  [31:0]   b_rdata,
    output reg           b_rvalid,

    // The SDRAM (its clock: clk inverted, made by the board)
    output reg           sd_cke,
    output reg           sd_cs_n,
    output reg           sd_ras_n,
    output reg           sd_cas_n,
    output reg           sd_we_n,
    output reg  [3:0]    sd_dqm,
    output reg  [10:0]   sd_addr,
    output reg  [1:0]    sd_ba,
    output reg  [31:0]   sd_dq_o,
    output reg           sd_dq_oe,
    input  wire [31:0]   sd_dq_i
);

    // Commands: {CS#, RAS#, CAS#, WE#}
    localparam [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_READ = 4'b0101, C_WRITE = 4'b0100,
                     C_PRE = 4'b0010, C_REF = 4'b0001, C_LMR = 4'b0000;
    // Clients
    localparam [2:0] P_NONE = 3'd0, P_C = 3'd1, P_V = 3'd2, P_B = 3'd3, P_A = 3'd4;

    // ------------------------------------------------------------ The cache
    wire [23:0] a_x = {{(24 - AW){1'b0}}, addr};
    reg         pend;                       // a request waiting to be taken
    reg  [20:0] p_wa;
    reg         p_we;
    reg  [15:0] p_w0;
    reg         c_fill;                     // asking the cache for the words to write
    reg  [3:0]  fc;
    reg  [15:0] wbuf [0:WORDS-1];
    reg         c_on;                       // the line is ready to go to the SDRAM
    reg         c_we;
    reg  [20:0] c_wa;                       // its next word
    reg  [2:0]  c_left;
    reg  [31:0] rbuf [0:3];
    reg  [2:0]  c_in;                       // read words in
    reg  [3:0]  ro;                         // 16-bit words out (rvalid)

    // ------------------------------------- The video, the sound and the blitter
    reg         v_on, a_on, b_on, b_wr;
    reg  [20:0] v_wa, a_wa, b_wa;
    reg  [9:0]  v_left, a_left, b_left;

    // ------------------------------------------------------- Banks and timers
    reg  [3:0]  open;
    reg  [10:0] row [0:3];
    reg  [1:0]  ras [0:3];                  // cycles since ACTIVE (saturates at 3)
    reg  [1:0]  rdgap;                      // cycles since the last READ (saturates at 3)
    reg  [RD_LAT-1:0] t_v;                  // the reads in flight: valid, client, word
    reg  [2:0]  t_p [0:RD_LAT-1];
    reg  [1:0]  t_i [0:RD_LAT-1];

    // ----------------------------------------------------------------- Steps
    localparam S_RST = 3'd0, S_WAIT = 3'd1, S_PALL = 3'd2, S_REF1 = 3'd3, S_REF2 = 3'd4,
               S_LMR = 3'd5, S_RUN = 3'd6, S_REFW = 3'd7;
    reg  [2:0]  st;
    reg  [15:0] cnt;                        // waits (the power-up one: 65535 cycles, 320 MHz)
    reg  [10:0] rc;                         // refresh countdown (up to 2047: 130 MHz)
    reg         ref_due;
    reg         rdy;
    reg  [2:0]  cur;                        // the client being served
    assign ready = rdy;

    // Reads in flight per client
    reg         fl_c, fl_v, fl_a, fl_b;
    integer     j;
    always @* begin
        fl_c = 1'b0; fl_v = 1'b0; fl_a = 1'b0; fl_b = 1'b0;
        for (j = 0; j < RD_LAT; j = j + 1)
            if (t_v[j]) begin
                if (t_p[j] == P_C) fl_c = 1'b1;
                if (t_p[j] == P_V) fl_v = 1'b1;
                if (t_p[j] == P_A) fl_a = 1'b1;
                if (t_p[j] == P_B) fl_b = 1'b1;
            end
    end
    assign busy   = pend | c_fill | c_on | fl_c | (c_in != 3'd0) | (ro != 4'd0) | rvalid;
    assign v_busy = v_on | fl_v;
    assign a_busy = a_on | fl_a;
    assign b_busy = b_on | fl_b;

    // ---- What the current client wants: its next word
    reg  [20:0] t_wa;
    reg         t_we;
    reg         t_last;                     // its run ends with this word
    reg         t_grp;                      // ... or a group of 8 does
    always @* begin
        case (cur)
        P_C:     begin t_wa = c_wa; t_we = c_we; t_last = (c_left == 3'd1); t_grp = 1'b0; end
        P_V:     begin t_wa = v_wa; t_we = 1'b0; t_last = (v_left == 10'd1); t_grp = (v_wa[2:0] == 3'd7); end
        P_A:     begin t_wa = a_wa; t_we = 1'b0; t_last = (a_left == 10'd1); t_grp = (a_wa[2:0] == 3'd7); end
        P_B:     begin t_wa = b_wa; t_we = b_wr; t_last = (b_left == 10'd1); t_grp = (b_wa[2:0] == 3'd7); end
        default: begin t_wa = 21'd0; t_we = 1'b0; t_last = 1'b0; t_grp = 1'b0; end
        endcase
    end
    wire [1:0]  tb  = t_wa[9:8];
    wire [10:0] tr  = t_wa[20:10];
    wire        hit = open[tb] && row[tb] == tr;
    wire        run = (st == S_RUN) && (cur != P_NONE);
    wire        do_col = run && hit && (!t_we || rdgap >= RW_GAP);
    wire        do_act = run && !open[tb];
    wire        do_pre = run && open[tb] && !hit && ras[tb] >= T_RAS;
    assign b_wnext = do_col && cur == P_B && b_wr;

    // Who goes next, once this word is done (the clients still on after it)
    wire v_more = v_on && !(do_col && cur == P_V && t_last);
    wire c_more = c_on && !(do_col && cur == P_C && t_last);
    wire a_more = a_on && !(do_col && cur == P_A && t_last);
    wire b_more = b_on && !(do_col && cur == P_B && t_last);
    wire [2:0] pick = v_more ? P_V : c_more ? P_C : a_more ? P_A : b_more ? P_B : P_NONE;

    // All the open banks can be precharged (for a refresh)
    wire pall_ok = (!open[0] || ras[0] >= T_RAS) && (!open[1] || ras[1] >= T_RAS) &&
                   (!open[2] || ras[2] >= T_RAS) && (!open[3] || ras[3] >= T_RAS);

    task cmd(input [3:0] k);
        {sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n} <= k;
    endtask

    integer k;
    always @(posedge clk) begin
        wnext    <= 1'b0;
        rvalid   <= 1'b0;
        v_rvalid <= 1'b0;
        a_rvalid <= 1'b0;
        b_rvalid <= 1'b0;
        cmd(C_NOP);
        sd_dq_oe <= 1'b0;
        sd_dqm   <= 4'b0000;
        if (cnt != 16'd0)
            cnt <= cnt - 16'd1;
        for (k = 0; k < 4; k = k + 1)
            if (ras[k] != 2'd3)
                ras[k] <= ras[k] + 2'd1;
        if (rdgap != 2'd3)
            rdgap <= rdgap + 2'd1;

        // refresh timer
        if (rc != 11'd0)
            rc <= rc - 11'd1;
        else if (rdy) begin
            ref_due <= 1'b1;
            rc      <= REF_CYC[10:0];
        end

        // ---- The cache: the request, the words to write, the line read out
        if (start) begin
            pend <= 1'b1;
            p_wa <= {a_x[22:4], 2'b00};
            p_we <= we;
            p_w0 <= wdata;
        end
        if (pend && !c_fill && !c_on && !fl_c && c_in == 3'd0 && ro == 4'd0 && !rvalid) begin
            pend <= 1'b0;
            c_wa <= p_wa;
            c_we <= p_we;
            c_left <= 3'd4;
            if (p_we) begin
                wbuf[0] <= p_w0;
                c_fill  <= 1'b1;
                fc      <= 4'd0;
            end else
                c_on <= 1'b1;
        end
        if (c_fill) begin                   // the other words, two cycles after each wnext
            fc <= fc + 4'd1;
            if (fc < WORDS - 1)
                wnext <= 1'b1;
            if (fc >= 3 && fc <= WORDS + 1)
                wbuf[fc - 2] <= wdata;
            if (fc == WORDS + 1) begin
                c_fill <= 1'b0;
                c_on   <= 1'b1;
            end
        end
        if (ro != 4'd0) begin
            rdata  <= (ro[0] == 1'b0) ? rbuf[(8 - ro) >> 1][15:0] : rbuf[(8 - ro) >> 1][31:16];
            rvalid <= 1'b1;
            ro     <= ro - 4'd1;
        end

        // ---- The video, the sound and the blitter: their runs
        if (v_req && !v_busy) begin
            v_on <= 1'b1; v_wa <= v_addr; v_left <= v_len;
        end
        if (a_req && !a_busy) begin
            a_on <= 1'b1; a_wa <= a_addr; a_left <= a_len;
        end
        if (b_req && !b_busy) begin
            b_on <= 1'b1; b_wa <= b_addr; b_left <= b_len; b_wr <= b_we;
        end

        // ---- The read words in, RD_LAT cycles after their READ
        t_v <= {t_v[RD_LAT-2:0], 1'b0};
        for (k = RD_LAT - 1; k > 0; k = k - 1) begin
            t_p[k] <= t_p[k - 1];
            t_i[k] <= t_i[k - 1];
        end
        if (t_v[RD_LAT-1])
            case (t_p[RD_LAT-1])
            P_C: begin
                rbuf[t_i[RD_LAT-1]] <= sd_dq_i;
                c_in <= (c_in == 3'd3) ? 3'd0 : c_in + 3'd1;
                if (t_i[RD_LAT-1] == 2'd0)
                    ro <= 4'd8;             // the words go out from the next cycle
            end
            P_V: begin v_rdata <= sd_dq_i; v_rvalid <= 1'b1; end
            P_A: begin a_rdata <= sd_dq_i; a_rvalid <= 1'b1; end
            default: begin b_rdata <= sd_dq_i; b_rvalid <= 1'b1; end
            endcase

        if (rst) begin
            st      <= S_RST;
            rdy     <= 1'b0;
            sd_cke  <= 1'b0;
            ref_due <= 1'b0;
            pend    <= 1'b0;
            c_fill  <= 1'b0;
            c_on    <= 1'b0;
            c_in    <= 3'd0;
            ro      <= 4'd0;
            v_on    <= 1'b0;
            a_on    <= 1'b0;
            b_on    <= 1'b0;
            t_v     <= {RD_LAT{1'b0}};
            open    <= 4'b0000;
            cur     <= P_NONE;
            rdgap   <= 2'd3;
            for (k = 0; k < 4; k = k + 1)
                ras[k] <= 2'd3;
            rc      <= REF_CYC[10:0];
            cnt     <= INIT_CYC[15:0];
        end else case (st)
        S_RST: begin                        // CKE high, NOP, the power-up wait
            sd_cke <= 1'b1;
            st     <= S_WAIT;
        end
        S_WAIT: if (cnt == 16'd0) begin
            cmd(C_PRE);
            sd_addr <= 11'h400;             // A10: all banks
            cnt     <= 16'd1;
            st      <= S_PALL;
        end
        S_PALL: if (cnt == 16'd0) begin
            cmd(C_REF);
            cnt <= T_RFC - 1;
            st  <= S_REF1;
        end
        S_REF1: if (cnt == 16'd0) begin
            cmd(C_REF);
            cnt <= T_RFC - 1;
            st  <= S_REF2;
        end
        S_REF2: if (cnt == 16'd0) begin
            cmd(C_LMR);
            sd_addr <= MODE;
            sd_ba   <= 2'd0;
            cnt     <= 16'd2;
            st      <= S_LMR;
        end
        S_LMR: if (cnt == 16'd0) begin
            rdy <= 1'b1;
            rc  <= REF_CYC[10:0];
            st  <= S_RUN;
        end
        S_REFW: if (cnt == 16'd0)
            st <= S_RUN;

        S_RUN: if (cur == P_NONE) begin
            // Between runs and groups: a refresh first, then the next client
            if (ref_due) begin
                if (open != 4'b0000) begin
                    if (pall_ok) begin
                        cmd(C_PRE);
                        sd_addr <= 11'h400;
                        open    <= 4'b0000;
                    end
                end else begin
                    cmd(C_REF);
                    ref_due <= 1'b0;
                    cnt     <= T_RFC - 2;
                    st      <= S_REFW;
                end
            end else
                cur <= pick;
        end else if (do_col) begin
            // READ or WRITE, no auto precharge
            sd_ba   <= tb;
            sd_addr <= {3'b000, t_wa[7:0]};
            if (t_we) begin
                cmd(C_WRITE);
                sd_dq_oe <= 1'b1;
                if (cur == P_C) begin
                    sd_dq_o <= {wbuf[{t_wa[1:0], 1'b1}], wbuf[{t_wa[1:0], 1'b0}]};
                    sd_dqm  <= 4'b0000;
                end else begin
                    sd_dq_o <= b_wdata;
                    sd_dqm  <= b_wmask;
                end
            end else begin
                cmd(C_READ);
                rdgap  <= 2'd1;
                t_v[0] <= 1'b1;
                t_p[0] <= cur;
                t_i[0] <= t_wa[1:0];
            end
            case (cur)
            P_C: begin
                c_wa <= c_wa + 21'd1; c_left <= c_left - 3'd1;
                if (t_last) c_on <= 1'b0;
            end
            P_V: begin
                v_wa <= v_wa + 21'd1; v_left <= v_left - 10'd1;
                if (t_last) v_on <= 1'b0;
            end
            P_A: begin
                a_wa <= a_wa + 21'd1; a_left <= a_left - 10'd1;
                if (t_last) a_on <= 1'b0;
            end
            default: begin
                b_wa <= b_wa + 21'd1; b_left <= b_left - 10'd1;
                if (t_last) b_on <= 1'b0;
            end
            endcase
            // the next client: at the end of a run, or of a group when a refresh or
            // another client is waiting
            if (t_last || (t_grp && (ref_due || pick != cur)))
                cur <= ref_due ? P_NONE : pick;
        end else if (do_act) begin
            cmd(C_ACT);
            sd_ba    <= tb;
            sd_addr  <= tr;
            open[tb] <= 1'b1;
            row[tb]  <= tr;
            ras[tb]  <= 2'd1;
        end else if (do_pre) begin
            cmd(C_PRE);
            sd_ba    <= tb;
            sd_addr  <= 11'h000;
            open[tb] <= 1'b0;
        end
        default: st <= S_RST;
        endcase
    end

endmodule
