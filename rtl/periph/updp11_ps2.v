// updp11_ps2.v - PS/2 keyboard receiver, Wishbone slave
//
// See docs/soc.md section 8. Receives the bytes sent by the keyboard (scan
// codes, normally set 2: translation is done in software). Listen only: it
// never pulls the lines (no commands to the keyboard, no LEDs).
// Registers (8-byte window), like the DL11 console receiver:
//   +0 CSR  bit 7 DONE: a byte is in BUF (read only; reading BUF clears it)
//           bit 6 IE: with IE, DONE requests an interrupt (also if it was
//           already 1 when IE is set)
//   +2 BUF  bits 7-0 the byte; bit 15 ERROR (= 14 or 13); bit 14 OVERRUN: it
//           arrived with DONE still 1 (the previous one was lost); bit 13
//           FRAMING: bad start, parity (odd) or stop bit. Read only
//   +4, +6  read 0
// Frame: start (0), 8 bits LSB first, odd parity and stop (1), each one
// sampled on the falling edge of the keyboard clock (10-17 kHz). A partial
// frame is dropped after 200 us without an edge. Both lines are synchronised
// and the clock is filtered (8 cycles stable) against bounce on long cables.

module updp11_ps2 #(
    parameter CLK_HZ = 31250000
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [2:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         irq,
    input  wire        irq_ack,

    input  wire        ps2_clk,
    input  wire        ps2_dat
);

    localparam integer TMO = (CLK_HZ / 5000 > 1) ? CLK_HZ / 5000 : 1;    // 200 us
    localparam integer TW  = $clog2(TMO + 1);

    // Synchroniser and clock filter
    reg [2:0] cs, ds;
    reg [2:0] cnt;                      // cycles the clock has differed from cf
    reg       cf;                       // filtered clock
    reg       fall;                     // falling edge of the filtered clock
    always @(posedge clk) begin
        cs   <= {cs[1:0], ps2_clk};
        ds   <= {ds[1:0], ps2_dat};
        fall <= 1'b0;
        if (rst) begin
            cf <= 1'b1; cnt <= 3'd0;
        end else if (cs[2] == cf)
            cnt <= 3'd0;
        else if (cnt == 3'd7) begin
            cf <= cs[2]; cnt <= 3'd0;
            fall <= cf;                 // it went from 1 to 0
        end else
            cnt <= cnt + 3'd1;
    end

    // Frame
    reg [3:0]    nb;                    // bits received (0-10)
    reg [9:0]    sh;                    // after 9 bits: [8:1] the byte (LSB first), [9] the parity
    reg          start_ok;
    reg [TW-1:0] tmo;
    reg [7:0]    buf_d;
    reg          done, ie, ovr, frm;
    wire         got  = fall && nb == 4'd10;            // eleventh bit: the stop bit

    wire acc   = cyc_i & stb_i;
    wire rbuf  = acc & !we_i & (adr_i == 2'd1);
    wire wcsr  = acc & we_i & sel_i[0] & (adr_i == 2'd0);
    wire ie_n   = wcsr ? dat_i[6] : ie;
    wire done_n = got | (done & ~rbuf);

    always @(posedge clk) begin
        ack_o <= acc;
        case (adr_i)
        2'd0:    dat_o <= {8'd0, done, ie, 6'd0};
        2'd1:    dat_o <= {ovr | frm, ovr, frm, 5'd0, buf_d};
        default: dat_o <= 16'd0;
        endcase
        if (rst) begin
            nb <= 4'd0; tmo <= {TW{1'b0}}; done <= 1'b0; ie <= 1'b0;
            ovr <= 1'b0; frm <= 1'b0; irq <= 1'b0; buf_d <= 8'd0;
        end else begin
            if (fall) begin
                tmo <= {TW{1'b0}};
                if (nb == 4'd0) start_ok <= !ds[2];
                else            sh <= {ds[2], sh[9:1]};
                nb <= (nb == 4'd10) ? 4'd0 : nb + 4'd1;
            end else if (nb != 4'd0) begin
                if (tmo == TMO[TW-1:0]) nb <= 4'd0;     // partial frame: drop it
                else                    tmo <= tmo + 1'b1;
            end
            if (got) begin
                buf_d <= sh[8:1];
                frm   <= !start_ok || !ds[2] || (^sh[9:1] == 1'b0);
                ovr   <= done & ~rbuf;
            end
            ie   <= ie_n;
            done <= done_n;
            // Request: on every byte with IE, or when IE is set with DONE at
            // 1; withdrawn by the ack, by clearing IE or by reading BUF
            if ((got && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)        irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
