// updp11_sqi.v - Controller for the 23AA02M serial SRAM in SQI mode (4 bits)
//
// See docs/soc.md section 6. Transfers bursts of WORDS words (one cache line)
// in sequential mode: READ (03h: command, 24-bit address, one dummy byte,
// data) and WRITE (02h: command, address, data). Mode 0: SCK idles low; the
// FPGA changes its outputs on the falling edge of SCK and the SRAM samples on
// the rising edge; the SRAM drives its data after the falling edge and the
// FPGA captures it on the rising edge, half a period later.
//
// At start-up it waits INIT_CYC cycles (stable supply: 100 us per the
// datasheet) and sends RSTIO (FFh with all four lines at 1: returns to SPI
// from any mode, in case only the FPGA was reconfigured), EQIO (38h in SPI)
// to switch to SQI, and WRSR (01h in SQI) with STATUS: sequential mode and the
// drive strength and slew rate of the SRAM outputs. With breadboard wiring,
// the fastest slew rate (SR = 11) gave bad reads; the default is the slowest
// (SR = 00) and 35 % strength (DRV = 010). ready goes high when done.
//
// PDP-11 words are little-endian: the word at address A is bytes A (low) and
// A+1 (high), and the SRAM sends each byte as nibbles, high nibble first.
//
// Write: wdata must hold word 0 when start is given; each wnext asks for the
// next one (there are at least 3 SCK periods to provide it). Read: rvalid
// with each word in rdata.

module updp11_sqi #(
    parameter HALF     = 1,             // cycles per SCK half period (SCK = clk / (2 HALF))
    parameter INIT_CYC = 6250,          // initial wait (200 us at 31.25 MHz)
    parameter WORDS    = 8,             // words per burst
    parameter [15:0] STATUS = 16'h4002  // WRSR: sequential (01), page 32, SR 00, DRV 010
) (
    input  wire        clk,
    input  wire        rst,
    output reg         ready,           // initialisation done
    output wire        busy,

    input  wire        start,           // pulse: start a burst (with !busy and ready)
    input  wire        we,              // 1 write, 0 read
    input  wire [17:0] addr,            // byte address (even)
    input  wire [15:0] wdata,
    output reg         wnext,           // pulse: wdata taken, provide the next one
    output reg  [15:0] rdata,
    output reg         rvalid,          // pulse: rdata valid

    // Pins
    output reg         cs_n,
    output reg         sck,
    output reg  [3:0]  sio_o,
    output reg  [3:0]  sio_oe,
    input  wire [3:0]  sio_i
);

    localparam S_WAIT = 4'd0, S_RST = 4'd1, S_GAP1 = 4'd2, S_EQIO = 4'd3, S_GAP2 = 4'd4,
               S_IDLE = 4'd5, S_HDR = 4'd6, S_DUMMY = 4'd7, S_DATA = 4'd8, S_END = 4'd9,
               S_GAP = 4'd10, S_WRSR = 4'd11, S_GAP3 = 4'd12;

    reg  [3:0]  st;
    reg  [15:0] wait_c;
    reg  [7:0]  h;                      // cycle within the SCK period: 0 .. 2*HALF-1
    reg  [7:0]  per;                    // periods left in the segment
    reg  [31:0] hdr;                    // command and address
    reg  [15:0] wsh, rsh;
    reg  [1:0]  nib;                    // nibble within the word
    reg         wr;

    assign busy = (st != S_IDLE);

    wire last_h  = (h == 2 * HALF - 1);
    wire launch  = (h == 0);            // SCK falls: change outputs
    wire rise    = (h == HALF);         // SCK rises: capture inputs

    // Nibble driven in this data period (write)
    wire [3:0] wnib = wsh[15:12];

    always @(posedge clk) begin
        rvalid <= 1'b0;
        wnext  <= 1'b0;
        if (rst) begin
            st     <= S_WAIT;
            wait_c <= 16'd0;
            ready  <= 1'b0;
            cs_n   <= 1'b1;
            sck    <= 1'b0;
            sio_o  <= 4'b1111;
            sio_oe <= 4'b0000;
            h      <= 8'd0;
        end else begin
            // Clock: within an active segment, SCK falls at h=0 and rises at h=HALF
            if (st == S_RST || st == S_EQIO || st == S_WRSR || st == S_HDR || st == S_DUMMY ||
                st == S_DATA) begin
                h <= last_h ? 8'd0 : h + 8'd1;
                if (launch) sck <= 1'b0;
                if (rise)   sck <= 1'b1;
            end

            case (st)
            S_WAIT: begin
                wait_c <= wait_c + 16'd1;
                if (wait_c == INIT_CYC[15:0]) begin
                    st <= S_RST; cs_n <= 1'b0; per <= 8'd8; h <= 8'd0;
                end
            end

            // RSTIO: eight periods with all four lines at 1
            S_RST: begin
                if (launch) begin sio_o <= 4'b1111; sio_oe <= 4'b1111; end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP1;
                end
            end
            // Between commands: SCK to 0, then CS to 1 and one cycle like that
            S_GAP1: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin
                    st <= S_EQIO; cs_n <= 1'b0; per <= 8'd8; h <= 8'd0; hdr <= {8'h38, 24'd0};
                end
            end

            // EQIO in SPI: 38h on SIO0, HOLD (SIO3) and SIO2 at 1, SIO1 not driven
            S_EQIO: begin
                if (launch) begin
                    sio_o  <= {1'b1, 1'b1, 1'b0, hdr[31]};
                    sio_oe <= 4'b1101;
                    hdr    <= {hdr[30:0], 1'b0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP2;
                end
            end
            S_GAP2: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin
                    st <= S_WRSR; cs_n <= 1'b0; per <= 8'd6; h <= 8'd0; hdr <= {8'h01, STATUS, 8'h00};
                end
            end

            // WRSR in SQI: command and the two status register bytes
            S_WRSR: begin
                if (launch) begin
                    sio_o  <= hdr[31:28];
                    sio_oe <= 4'b1111;
                    hdr    <= {hdr[27:0], 4'h0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_GAP3;
                end
            end
            S_GAP3: begin
                sio_oe <= 4'b0000;
                if (sck) sck <= 1'b0;
                else if (!cs_n) cs_n <= 1'b1;
                else begin st <= S_IDLE; ready <= 1'b1; end
            end

            S_IDLE: begin
                sio_oe <= 4'b0000;
                if (start) begin
                    wr   <= we;
                    hdr  <= {we ? 8'h02 : 8'h03, 6'd0, addr};
                    cs_n <= 1'b0;
                    st   <= S_HDR;
                    per  <= 8'd8;
                    h    <= 8'd0;
                end
            end

            // Command and address: eight nibbles
            S_HDR: begin
                if (launch) begin
                    sio_o  <= hdr[31:28];
                    sio_oe <= 4'b1111;
                    hdr    <= {hdr[27:0], 4'h0};
                end
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) begin
                        nib <= 2'd0;
                        if (wr) begin st <= S_DATA; per <= WORDS * 4; end
                        else    begin st <= S_DUMMY; per <= 8'd2; end
                    end
                end
            end

            // READ dummy byte: the bus is released
            S_DUMMY: begin
                if (launch) sio_oe <= 4'b0000;
                if (last_h) begin
                    per <= per - 8'd1;
                    if (per == 8'd1) begin st <= S_DATA; per <= WORDS * 4; end
                end
            end

            S_DATA: begin
                if (wr) begin
                    if (launch) begin
                        if (nib == 2'd0) begin
                            // new word: low byte first, each byte high nibble first
                            sio_o <= wdata[7:4];
                            wsh   <= {wdata[3:0], wdata[15:8], 4'h0};
                            wnext <= 1'b1;
                        end else begin
                            sio_o <= wnib;
                            wsh   <= {wsh[11:0], 4'h0};
                        end
                        sio_oe <= 4'b1111;
                    end
                end else begin
                    if (launch) sio_oe <= 4'b0000;
                    if (rise) begin
                        rsh <= {rsh[11:0], sio_i};
                        if (nib == 2'd3) begin
                            rdata  <= {rsh[3:0], sio_i, rsh[11:4]};
                            rvalid <= 1'b1;
                        end
                    end
                end
                if (last_h) begin
                    nib <= nib + 2'd1;
                    per <= per - 8'd1;
                    if (per == 8'd1) st <= S_END;
                end
            end

            // End: SCK to 0 (after the last rising edge), then CS to 1 and at
            // least one cycle like that (tCSD = 20 ns)
            S_END: begin
                sck    <= 1'b0;
                sio_oe <= 4'b0000;
                st     <= S_GAP;
            end
            S_GAP: begin
                cs_n <= 1'b1;
                if (cs_n) st <= S_IDLE;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule
