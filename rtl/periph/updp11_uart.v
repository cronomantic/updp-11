// updp11_uart.v - Simple 8N1 UART (transmitter and receiver)
//
// DIV = clock cycles per bit. The receiver synchronises the input, detects the
// start bit and samples in the middle of each bit. spd picks the speed: 0 DIV,
// 1 DIV1, 2 DIV2 (3: DIV) - the console's faster speeds (the DL11's XCSR bits
// 4-3, for SERVE); it should only change while the line is idle.

module updp11_uart #(
    parameter DIV  = 289,               // e.g. 33.33 MHz / 115200
    parameter DIV1 = DIV,               // e.g. 33.33 MHz / 460800
    parameter DIV2 = DIV                // e.g. 33.33 MHz / 921600
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [1:0] spd,              // the speed (0: DIV)

    // Transmit
    input  wire       tx_start,         // pulse: send tx_data
    input  wire [7:0] tx_data,
    output wire       tx_busy,
    output reg        txd,

    // Receive
    input  wire       rxd,
    output reg        rx_valid,         // pulse: rx_data valid
    output reg  [7:0] rx_data,
    output reg        rx_ferr           // framing error of the last character
);

    localparam DMAX = (DIV > DIV1) ? ((DIV > DIV2) ? DIV : DIV2) : ((DIV1 > DIV2) ? DIV1 : DIV2);
    localparam CW = $clog2(DMAX + 1);
    // the counter's reload and half a bit, for the speed (registered: spd only
    // changes while the line is idle)
    reg  [CW-1:0] DIVM, HALF;
    always @(posedge clk) begin
        DIVM <= (spd == 2'd1) ? DIV1 - 1 : (spd == 2'd2) ? DIV2 - 1 : DIV - 1;
        HALF <= (spd == 2'd1) ? DIV1 / 2 : (spd == 2'd2) ? DIV2 / 2 : DIV / 2;
    end

    // -------------------------------- TX
    reg [CW-1:0] tcnt;
    reg [3:0]    tbit;                  // 0 = idle; 1..10 = current bit
    reg [9:0]    tsh;

    assign tx_busy = (tbit != 4'd0);

    always @(posedge clk) begin
        if (rst) begin
            tbit <= 4'd0; txd <= 1'b1; tcnt <= {CW{1'b0}}; tsh <= 10'h3FF;
        end else if (tbit == 4'd0) begin
            txd <= 1'b1;
            if (tx_start) begin
                tsh  <= {1'b1, tx_data, 1'b0};      // stop, data, start
                tbit <= 4'd1;
                tcnt <= DIVM;
                txd  <= 1'b0;
            end
        end else if (tcnt != 0) begin
            tcnt <= tcnt - 1'b1;
        end else begin
            tcnt <= DIVM;
            tsh  <= {1'b1, tsh[9:1]};
            txd  <= tsh[1];
            tbit <= (tbit == 4'd10) ? 4'd0 : tbit + 4'd1;
        end
    end

    // -------------------------------- RX
    reg [2:0]    rsync;
    reg [CW-1:0] rcnt;
    reg [3:0]    rbit;                  // 0 = waiting for start
    reg [7:0]    rsh;
    wire         rin = rsync[2];

    always @(posedge clk) begin
        if (rst) begin
            rsync <= 3'b111; rbit <= 4'd0; rx_valid <= 1'b0; rx_ferr <= 1'b0;
            rcnt <= {CW{1'b0}}; rsh <= 8'h00; rx_data <= 8'h00;
        end else begin
            rsync    <= {rsync[1:0], rxd};
            rx_valid <= 1'b0;
            if (rbit == 4'd0) begin
                if (!rin) begin                         // start: go to the middle
                    rbit <= 4'd1;
                    rcnt <= HALF;
                end
            end else if (rcnt != 0) begin
                rcnt <= rcnt - 1'b1;
            end else begin
                rcnt <= DIVM;
                if (rbit == 4'd1) begin
                    rbit <= rin ? 4'd0 : 4'd2;          // false start
                end else if (rbit <= 4'd9) begin
                    rsh  <= {rin, rsh[7:1]};
                    rbit <= rbit + 4'd1;
                end else begin                          // stop bit
                    rx_data  <= rsh;
                    rx_valid <= 1'b1;
                    rx_ferr  <= !rin;
                    rbit     <= 4'd0;
                end
            end
        end
    end

endmodule
