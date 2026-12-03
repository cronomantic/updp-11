// updp11_dl11.v - DEC DL11 compatible serial console, Wishbone slave
//
// Registers (offset within the 8-byte window):
//   +0 RCSR  bit 7 DONE (read only: a character is waiting), bit 6 IE
//   +2 RBUF  bits 7:0 character, bit 15 ERROR, bit 14 OVERRUN, bit 13 FRAMING;
//            reading it clears DONE
//   +4 XCSR  bit 7 READY (read only), bit 6 IE; bits 4-3 the line's speed (not
//            DEC: 0 the console's, 1 and 2 faster ones, for SERVE; 0 after a
//            reset and RESET; to be changed with the line idle)
//   +6 XBUF  writing bits 7:0 sends the character (READY drops until it is out)
//
// DEC-style interrupts: the request is raised when the condition (DONE&IE or
// READY&IE) becomes true, also when IE is set with the flag already active,
// and is withdrawn when the processor accepts it (ack) or the condition stops
// holding. Two requests: receive and transmit.
//
// The UART is not included: this block receives and sends bytes (rx_*, tx_*).
// The SoC puts the UART in between and, if present, the debug module that
// shares the line.

module updp11_dl11 (
    input  wire        clk,
    input  wire        rst,             // also the INIT signal (RESET instruction)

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

    output wire        rx_irq,
    input  wire        rx_irq_ack,
    output wire        tx_irq,
    input  wire        tx_irq_ack,

    // Serial line bytes
    input  wire        rx_valid,        // pulse: rx_data arrives
    input  wire [7:0]  rx_data,
    input  wire        rx_ferr,         // framing error of that byte
    output wire        tx_start,        // pulse: send tx_data
    output wire [7:0]  tx_data,
    input  wire        tx_busy,         // busy: READY = 0
    output reg  [1:0]  spd              // XCSR bits 4-3: the UART's speed
);

    wire       acc = cyc_i & stb_i;
    wire       wr  = acc & we_i & sel_i[0];
    wire       rd  = acc & ~we_i;

    reg        rdone, rie, tie, overrun;
    reg  [7:0] rbuf;
    reg        rferr;
    // The character written to XBUF is latched and the UART starts on the
    // next cycle, so the bus write does not reach the UART combinationally
    reg        tx_pend;
    reg  [7:0] tx_buf;
    wire       tx_go = wr && adr_i == 2'd3 && !tx_busy && !tx_pend;

    assign tx_start = tx_pend & ~tx_busy;
    assign tx_data  = tx_buf;

    wire tready = !tx_busy && !tx_pend;

    // Interrupt requests: rising edge of the condition
    reg  rx_cond_q, tx_cond_q, rx_req, tx_req;
    wire rx_cond = rdone & rie;
    wire tx_cond = tready & tie;
    assign rx_irq = rx_req;
    assign tx_irq = tx_req;

    always @(posedge clk) begin
        if (rst) begin
            rdone <= 1'b0; rie <= 1'b0; tie <= 1'b0; overrun <= 1'b0;
            rbuf <= 8'h00; rferr <= 1'b0; ack_o <= 1'b0; tx_pend <= 1'b0;
            rx_cond_q <= 1'b0; tx_cond_q <= 1'b0; rx_req <= 1'b0; tx_req <= 1'b0;
            spd <= 2'd0;
        end else begin
            ack_o <= acc;

            // Transmit: the character waits one cycle in tx_buf
            if (tx_go) begin
                tx_pend <= 1'b1;
                tx_buf  <= dat_i[7:0];
            end else if (tx_start)
                tx_pend <= 1'b0;

            // Read (with side effect: RBUF clears DONE)
            case (adr_i)
                2'd0: dat_o <= {8'h00, rdone, rie, 6'd0};
                2'd1: dat_o <= {rferr | overrun, overrun, rferr, 5'd0, rbuf};
                2'd2: dat_o <= {8'h00, tready, tie, 1'b0, spd, 3'd0};
                default: dat_o <= 16'h0000;
            endcase
            if (rd && adr_i == 2'd1) begin
                rdone   <= 1'b0;
                overrun <= 1'b0;
            end

            // Writes
            if (wr && adr_i == 2'd0) rie <= dat_i[6];
            if (wr && adr_i == 2'd2) begin
                tie <= dat_i[6];
                spd <= dat_i[4:3];
            end

            // Receive
            if (rx_valid) begin
                if (rdone && !(rd && adr_i == 2'd1)) overrun <= 1'b1;
                rbuf  <= rx_data;
                rferr <= rx_ferr;
                rdone <= 1'b1;
            end

            // Interrupts
            rx_cond_q <= rx_cond;
            tx_cond_q <= tx_cond;
            if (rx_irq_ack || !rx_cond)        rx_req <= 1'b0;
            else if (rx_cond && !rx_cond_q)    rx_req <= 1'b1;
            if (tx_irq_ack || !tx_cond)        tx_req <= 1'b0;
            else if (tx_cond && !tx_cond_q)    tx_req <= 1'b1;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
