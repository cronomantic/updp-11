// updp11_sdram.v - Controller for an SDR SDRAM of 32 bits (the one inside the
// GW2AR-18 of the Tang Nano 20K: 4 banks x 2048 rows x 256 columns, 8 MB),
// behind the cache
//
// The same interface as updp11_sqi and updp11_psram on the system's clock
// (clk): bursts of WORDS = 8 words of 16 bits (one 16-byte cache line), to
// write or read, at an address aligned to the line. Everything runs on clk:
// the SDRAM's own clock is clk inverted (the board makes it), so it samples
// the commands, the addresses and the write data that leave on a rising edge
// of clk half a cycle later, and the read data it gives TAC after its edge
// are taken at the next rising edge of clk (RD_LAT: the edge after the READ
// command when the first word is on sd_dq_i; 2 with CAS latency 2).
//
// A line is 4 words of 32 bits (word w: the cache's words 2w, low half, and
// 2w + 1, high half): ACTIVE, then READ or WRITE with auto precharge and a
// burst of 4 (the mode register: CAS latency 2, bursts of 4, sequential).
// Byte address -> column bits 9-2, bank 11-10, row 22-12 (consecutive lines
// in one row; the banks every 1 KB).
//
// Read: rvalid with each word in rdata, in order, one per cycle, from 2 cycles
// after the first 32-bit word comes in (about 13 cycles from start to the last
// one). Write: wdata holds word 0 when start is given; the controller asks
// for the other seven with wnext, one per cycle (the cache gives each one two
// cycles after it is asked), then writes them (about 16 cycles).
//
// Start-up: INIT_CYC cycles of NOP (at least 200 us), PRECHARGE ALL, two AUTO
// REFRESH, LOAD MODE REGISTER, then ready. An AUTO REFRESH every REF_CYC
// cycles (at most 15.6 us). A request is kept from start (whatever is going
// on) until it can begin, before a refresh that became due meanwhile: the
// cache gives start two cycles after it saw busy low. The waits in cycles
// hold up to 50 MHz (T_RFC: tRFC 60 ns; one cycle covers tRCD and tRP, 18 ns).

module updp11_sdram #(
    parameter        AW       = 23,         // byte address bits (up to 23: 8 MB)
    parameter        WORDS    = 8,          // words of 16 bits per burst (a 16-byte line)
    parameter        INIT_CYC = 5100,       // power-up wait (200 us at 25.2 MHz: 5040)
    parameter        REF_CYC  = 380,        // cycles between refreshes (15.6 us at 25.2 MHz: 393)
    parameter        RD_LAT   = 2,          // cycles from the READ command to the first word in
    parameter        T_RFC    = 3,          // cycles after AUTO REFRESH
    parameter [10:0] MODE     = 11'h022     // burst write, CAS latency 2, sequential, burst of 4
) (
    input  wire          clk,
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

    wire [23:0] a_x = {{(24 - AW){1'b0}}, addr};
    reg  [7:0]  col;                        // the operation's
    reg  [1:0]  bank;
    reg  [10:0] rowa;
    // The request, kept from start until it can begin: the cache gives start two
    // cycles after it saw busy low, and meanwhile a refresh may have begun
    reg         pend;
    reg  [7:0]  p_col;
    reg  [1:0]  p_bank;
    reg  [10:0] p_row;
    reg         p_we;
    reg  [15:0] p_w0;

    reg  [15:0] wbuf [0:WORDS-1];
    reg  [31:0] rbuf [0:3];

    // ---- The steps
    localparam S_RST = 4'd0, S_WAIT = 4'd1, S_PALL = 4'd2, S_REF1 = 4'd3, S_REF2 = 4'd4,
               S_LMR = 4'd5, S_IDLE = 4'd6, S_FILL = 4'd7, S_ACT = 4'd8, S_RW = 4'd9,
               S_RD = 4'd10, S_WR = 4'd11, S_GAP = 4'd12, S_REF = 4'd13;
    reg  [3:0]  st;
    reg  [15:0] cnt;                        // waits (the power-up one: 65535 cycles, 320 MHz)
    reg  [10:0] rc;                         // refresh countdown (up to 2047: 130 MHz)
    reg         ref_due;
    reg         we_s;
    reg  [4:0]  c;                          // words: fill, write, read in, read out
    reg  [3:0]  ro;                         // words out (rvalid)
    reg         rd_on;                      // a read's words are coming in
    reg  [2:0]  ri;                         // 32-bit words in
    reg  [2:0]  rwait;                      // cycles until the first word
    reg         rdy;
    assign ready = rdy;
    assign busy  = (st != S_IDLE) | ref_due | pend | rd_on | (ro != 4'd0) | rvalid;

    task cmd(input [3:0] k);
        {sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n} <= k;
    endtask

    always @(posedge clk) begin
        wnext  <= 1'b0;
        rvalid <= 1'b0;
        cmd(C_NOP);
        sd_dq_oe <= 1'b0;
        sd_dqm   <= 4'b0000;
        if (cnt != 16'd0)
            cnt <= cnt - 16'd1;

        // refresh timer
        if (rc != 11'd0)
            rc <= rc - 11'd1;
        else if (rdy) begin
            ref_due <= 1'b1;
            rc      <= REF_CYC[10:0];
        end

        // a request: kept until the steps can take it
        if (start) begin
            pend   <= 1'b1;
            p_col  <= a_x[9:2];
            p_bank <= a_x[11:10];
            p_row  <= a_x[22:12];
            p_we   <= we;
            p_w0   <= wdata;
        end

        // the read's words in (RD_LAT after the READ), and out as 16-bit words
        if (rd_on) begin
            if (rwait != 3'd0)
                rwait <= rwait - 3'd1;
            else begin
                rbuf[ri[1:0]] <= sd_dq_i;
                ri <= ri + 3'd1;
                if (ri == 3'd3)
                    rd_on <= 1'b0;
                if (ri == 3'd0)
                    ro <= 4'd8;             // the words go out from the next cycle
            end
        end
        if (ro != 4'd0) begin
            rdata  <= (ro[0] == 1'b0) ? rbuf[(8 - ro) >> 1][15:0] : rbuf[(8 - ro) >> 1][31:16];
            rvalid <= 1'b1;
            ro     <= ro - 4'd1;
        end

        if (rst) begin
            st      <= S_RST;
            rdy     <= 1'b0;
            sd_cke  <= 1'b0;
            ref_due <= 1'b0;
            pend    <= 1'b0;
            rd_on   <= 1'b0;
            ro      <= 4'd0;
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
            cnt <= T_RFC;
            st  <= S_REF1;
        end
        S_REF1: if (cnt == 16'd0) begin
            cmd(C_REF);
            cnt <= T_RFC;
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
            st  <= S_IDLE;
        end

        // A waiting request first (a refresh that became due meanwhile waits one
        // burst, at most about 20 cycles; busy keeps the next request away)
        S_IDLE: if (pend && !rd_on && ro == 4'd0 && !rvalid) begin
            pend <= 1'b0;
            col  <= p_col;
            bank <= p_bank;
            rowa <= p_row;
            we_s <= p_we;
            c    <= 5'd0;
            if (p_we) begin
                wbuf[0] <= p_w0;
                st      <= S_FILL;
            end else
                st <= S_ACT;
        end else if (ref_due) begin
            cmd(C_REF);
            ref_due <= 1'b0;
            cnt     <= T_RFC;
            st      <= S_REF;
        end
        S_REF: if (cnt == 16'd0)
            st <= S_IDLE;
        S_FILL: begin                       // the other words, two cycles after each wnext
            c <= c + 5'd1;
            if (c < WORDS - 1)
                wnext <= 1'b1;
            if (c >= 3 && c <= WORDS + 1)
                wbuf[c - 2] <= wdata;
            if (c == WORDS + 1)
                st <= S_ACT;
        end
        S_ACT: begin                        // open the row (tRCD: one cycle, below 50 MHz)
            cmd(C_ACT);
            sd_ba   <= bank;
            sd_addr <= rowa;
            st      <= S_RW;
        end
        S_RW: begin                         // READ or WRITE, auto precharge, from column 0 of the line
            sd_ba   <= bank;
            sd_addr <= {3'b100, col};    // A10: auto precharge
            if (we_s) begin
                cmd(C_WRITE);
                sd_dq_o  <= {wbuf[1], wbuf[0]};
                sd_dq_oe <= 1'b1;
                c        <= 5'd1;
                st       <= S_WR;
            end else begin
                cmd(C_READ);
                rd_on <= 1'b1;
                rwait <= RD_LAT - 1;
                ri    <= 3'd0;
                st    <= S_RD;
            end
        end
        S_WR: begin                         // the other three words of the burst
            sd_dq_o  <= {wbuf[2 * c + 1], wbuf[2 * c]};
            sd_dq_oe <= 1'b1;
            c        <= c + 5'd1;
            if (c == 5'd3) begin
                cnt <= 16'd2;               // tWR + tRP before the bank opens again
                st  <= S_GAP;
            end
        end
        S_RD: if (!rd_on)                   // (the words go out meanwhile)
            st <= S_IDLE;
        S_GAP: if (cnt == 16'd0)
            st <= S_IDLE;
        default: st <= S_RST;
        endcase
    end

endmodule
