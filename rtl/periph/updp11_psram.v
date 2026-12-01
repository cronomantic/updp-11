// updp11_psram.v - Controller for a HyperBus PSRAM (the Winbond W955D8MBYA
// inside the Gowin GW1NR-9 of the Tang Nano 9K), behind the cache
//
// The same interface as updp11_sqi (the serial SRAM of the Xyloni): bursts of
// WORDS words (one cache line, 16 bytes) to write or read, at an address
// aligned to the line. The pins go through updp11_psram_phy: CK runs at half
// the clock (12.6 MHz at 25.2), one 16-bit word per CK cycle, each byte
// centered on a CK edge with only the system clock (no second one shifted 90
// degrees, which the Gowin PLL could not give along with the HDMI's).
//
// The transactions (W955D8MBYA datasheet, HyperBus): CS# low, three CK cycles
// of command and address (CA, 48 bits, 6 bytes, first byte on the rising
// edge), the initial latency and the data, first byte (bits 15-8 of the word)
// on the rising edge of CK; a write with RWDS low (no byte masked), a read
// with RWDS as the strobe of the PSRAM. CR0 is written at start-up: fixed
// latency (twice the count, always), a count of 3 (the smallest), wrapped
// bursts of 16 bytes (a line), so a burst that starts at the beginning of a
// line is linear.
//
// The latency is measured, not assumed: at start-up a read (of address 0)
// finds the CK cycle of the first data word by its RWDS strobe, and the
// writes put their data in that same CK cycle, as the datasheet has writes
// and reads with the same initial latency. Every read also finds its words by
// RWDS. ready goes high when that is done.
//
// Write: wdata holds word 0 when start is given; the controller then asks for
// the other seven with wnext, one per cycle (the cache gives each one two
// cycles after it is asked), and keeps them before it starts on the pins.
// Read: rvalid with each word in rdata, in order (one every two cycles).
//
// Times: a cycle of the controller is c; what it sets in cycle c is on the
// pins from c + 4 (its own register and the PHY's three). CK cycle j takes
// cycles 2j + 2 (byte A, CK low) and 2j + 3 (byte B, CK high): CK rises at
// 2j + 7 and falls at 2j + 8, in the middle of A and B on the pins. The
// PSRAM's byte A of CK cycle j is seen in c = 2j + 8, its B in 2j + 9.

module updp11_psram #(
    parameter        AW       = 18,         // byte address bits (up to 22: 4 MB)
    parameter        WORDS    = 8,          // words per burst (a 16-byte line)
    parameter        INIT_CYC = 4000,       // wait after the reset (150 us at 25.2 MHz: 3780)
    parameter        RST_CYC  = 16,         // RESET# low (at least 200 ns)
    parameter [15:0] CR0      = 16'h8FEE,   // normal, 50 ohm, latency 3, fixed, wrapped 16 bytes
    parameter        LAT_DEF  = 8           // first data CK cycle if the measure fails
) (
    input  wire          clk,
    input  wire          rst,
    output reg           ready,             // initialisation done
    output wire          busy,

    input  wire          start,             // pulse: start a burst (with !busy and ready)
    input  wire          we,                // 1 write, 0 read
    input  wire [AW-1:0] addr,              // byte address (aligned to the line)
    input  wire [15:0]   wdata,
    output reg           wnext,             // pulse: wdata taken, provide the next one
    output reg  [15:0]   rdata,
    output reg           rvalid,            // pulse: rdata valid

    // To updp11_psram_phy
    output reg           reset_n,
    output reg           ck,
    output reg           cs_n,
    output reg  [7:0]    dq_o,
    output reg           dq_oe,
    output reg           rwds_oe,
    input  wire [7:0]    dq_i,
    input  wire          rwds_i
);

    localparam S_RST = 3'd0, S_WAIT = 3'd1, S_IDLE = 3'd2, S_FILL = 3'd3, S_BUS = 3'd4,
               S_GAP = 3'd5;
    localparam K_CR0 = 2'd0, K_WRITE = 2'd1, K_READ = 2'd2, K_CAL = 2'd3;
    localparam WATCH   = 13;                // reads: RWDS is looked at from this cycle (after
                                            // the CA's, high with the fixed latency, seen
                                            // up to c = 12)
    localparam TIMEOUT = 100;               // a read with no data: give up

    reg  [2:0]  st;
    reg  [1:0]  kind;
    reg  [15:0] wait_c;
    reg  [6:0]  c;                          // cycle of the transaction
    reg  [4:0]  lat;                        // CK cycle of the first data word
    reg  [47:0] ca;
    reg  [15:0] wbuf [0:WORDS-1];
    reg  [3:0]  nw;                         // reads: words received
    reg  [7:0]  a_byte;                     // read: the first byte of the word
    reg         have_a;
    reg         done;                       // reads: all words received
    reg         cal;                        // the start-up read: measure the latency
    reg         byte_was;                   // a byte was given in the cycle before (DQ on)

    assign busy = (st != S_IDLE);

    // The CA of a memory transaction (word address A20-A0 from addr)
    wire [21:0] wa = {{(23 - AW){1'b0}}, addr[AW-1:1]};
    wire [47:0] ca_mem = {~we, 1'b0, 1'b0, 11'd0, wa[20:9], wa[8:3], 13'd0, wa[2:0]};
    // CR0 write: write, register space, CR0 (bytes 60 00 01 00 00 00)
    wire [47:0] ca_cr0 = 48'h6000_0100_0000;

    // CK cycle j of the transaction (cycles 2j + 2 and 2j + 3), and its half
    wire [6:0]  cm2 = c - 7'd2;
    wire [5:0]  j   = cm2[6:1];
    wire        hb  = cm2[0];               // 0: byte A (CK low), 1: byte B (CK high)
    wire        inj = (c >= 7'd2);
    // Write data: word j - lat of the buffer
    wire [5:0]  wj  = j - {1'b0, lat};
    wire [15:0] ww  = wbuf[wj[2:0]];

    always @(posedge clk) begin
        rvalid <= 1'b0;
        wnext  <= 1'b0;
        if (rst) begin
            st      <= S_RST;
            wait_c  <= 16'd0;
            ready   <= 1'b0;
            reset_n <= 1'b0;
            ck      <= 1'b0;
            cs_n    <= 1'b1;
            dq_oe   <= 1'b0;
            rwds_oe <= 1'b0;
            dq_o    <= 8'd0;
            lat     <= LAT_DEF[4:0];
            have_a  <= 1'b0;
            byte_was <= 1'b0;
            cal     <= 1'b0;
        end else begin
            case (st)
            // ---- Start-up: RESET# low, then the wait, CR0 and the measure
            S_RST: begin
                wait_c <= wait_c + 16'd1;
                if (wait_c == RST_CYC - 1) begin
                    reset_n <= 1'b1;
                    wait_c  <= 16'd0;
                    st      <= S_WAIT;
                end
            end
            S_WAIT: begin
                wait_c <= wait_c + 16'd1;
                if (wait_c == INIT_CYC - 1) begin
                    kind <= K_CR0;
                    ca   <= ca_cr0;
                    c    <= 7'd0;
                    st   <= S_BUS;
                end
            end

            // ---- Idle: a request
            S_IDLE: begin
                if (start) begin
                    ca <= ca_mem;
                    c  <= 7'd0;
                    if (we) begin
                        wbuf[0] <= wdata;
                        kind    <= K_WRITE;
                        st      <= S_FILL;
                    end else begin
                        kind <= K_READ;
                        st   <= S_BUS;
                    end
                end
            end

            // ---- Write: the other words of the line, before the bus
            S_FILL: begin
                c <= c + 7'd1;
                if (c < WORDS - 1)
                    wnext <= 1'b1;              // seen in cycle c + 1: word c + 1 here in c + 3
                if (c >= 3 && c <= WORDS + 1) begin
                    wbuf[c - 3 + 1] <= wdata;
                    if (c == WORDS + 1) begin
                        c  <= 7'd0;
                        st <= S_BUS;
                    end
                end
            end

            // ---- On the pins: CS#, the CA, the latency, the data
            S_BUS: begin
                c <= c + 7'd1;
                cs_n <= 1'b0;
                ck   <= inj & hb;               // CK high in the second half of a CK cycle
                rwds_oe <= 1'b0;
                byte_was <= 1'b0;
                dq_oe <= byte_was;              // (the byte of the cycle before is still out)
                if (inj && j < 3) begin         // the CA: CK cycles 0-2
                    dq_o  <= ca[47:40];
                    ca    <= {ca[39:0], 8'd0};
                    dq_oe <= 1'b1;
                    byte_was <= 1'b1;
                end
                case (kind)
                K_CR0: if (inj && j == 3) begin // the register: right after the CA
                    dq_o  <= hb ? CR0[7:0] : CR0[15:8];
                    dq_oe <= 1'b1;
                    byte_was <= 1'b1;
                end else if (inj && j >= 4) begin
                    ck <= 1'b0;
                    if (hb) begin               // (after CK fell)
                        cs_n <= 1'b1;
                        st   <= S_GAP;
                        cal  <= 1'b1;
                    end
                end
                K_WRITE: if (inj && j >= 3) begin
                    if (c >= 7'd10)             // RWDS low (no mask), once the PSRAM let it go
                                                // (on the pins from 14; it does at 12)
                        rwds_oe <= 1'b1;
                    if (j >= lat && j < lat + WORDS) begin
                        dq_o  <= hb ? ww[7:0] : ww[15:8];
                        dq_oe <= 1'b1;
                        byte_was <= 1'b1;
                    end else if (j >= lat + WORDS) begin
                        ck <= 1'b0;
                        if (hb) begin
                            rwds_oe <= 1'b0;
                            cs_n    <= 1'b1;
                            st      <= S_GAP;
                        end
                    end
                end
                default: if (inj && j >= 3) begin   // reads: CK until the last word is in
                    if (done || c >= TIMEOUT) begin
                        ck <= 1'b0;
                        if (hb) begin
                            cs_n <= 1'b1;
                            st   <= S_GAP;
                            if (kind == K_CAL) begin
                                cal <= 1'b0;
                                if (!done)
                                    lat <= LAT_DEF[4:0];
                            end
                        end
                    end
                end
                endcase
            end

            // ---- CS# high between transactions (tRWR, 36 ns), then the next
            S_GAP: begin
                c <= c + 7'd1;
                dq_oe <= 1'b0;
                if (c[0]) begin
                    c <= 7'd0;
                    if (cal) begin              // after CR0: the measure
                        kind <= K_CAL;
                        ca   <= {1'b1, 47'd0};  // read, memory, address 0
                        st   <= S_BUS;
                    end else begin
                        ready <= 1'b1;
                        st    <= S_IDLE;
                    end
                end
            end
            default: st <= S_RST;
            endcase

            // ---- Reads: the words by their RWDS strobe (byte A with RWDS
            // high, sampled in the middle; byte B in the next cycle)
            have_a <= 1'b0;
            if (st == S_BUS && (kind == K_READ || kind == K_CAL)) begin
                if (c == 0) begin
                    nw   <= 4'd0;
                    done <= 1'b0;
                end
                if (have_a && !done) begin
                    if (kind == K_READ) begin
                        rdata  <= {a_byte, dq_i};
                        rvalid <= 1'b1;
                    end
                    nw <= nw + 4'd1;
                    if (nw == WORDS - 1)
                        done <= 1'b1;
                end
                if (c >= WATCH && rwds_i && !have_a && !done) begin
                    a_byte <= dq_i;
                    have_a <= 1'b1;
                    if (kind == K_CAL && nw == 0)
                        lat <= cm2[5:1] - 5'd3; // seen in c = 2j + 8: j = (c - 8) / 2
                end
            end else
                done <= 1'b0;
        end
    end

endmodule
