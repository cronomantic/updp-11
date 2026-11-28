// updp11_uart.v - UART 8N1 sencilla (transmisor y receptor)
//
// DIV = ciclos de reloj por bit. El receptor sincroniza la entrada, detecta el
// bit de arranque y muestrea en el centro de cada bit.

module updp11_uart #(
    parameter DIV = 289                 // p. ej. 33,33 MHz / 115200
) (
    input  wire       clk,
    input  wire       rst,

    // Transmisión
    input  wire       tx_start,         // pulso: enviar tx_data
    input  wire [7:0] tx_data,
    output wire       tx_busy,
    output reg        txd,

    // Recepción
    input  wire       rxd,
    output reg        rx_valid,         // pulso: rx_data válido
    output reg  [7:0] rx_data,
    output reg        rx_ferr           // error de trama del último carácter
);

    localparam CW = $clog2(DIV + 1);
    localparam [CW-1:0] DIVM = DIV - 1;     // recarga del contador
    localparam [CW-1:0] HALF = DIV / 2;     // medio bit

    // -------------------------------- TX
    reg [CW-1:0] tcnt;
    reg [3:0]    tbit;                  // 0 = libre; 1..10 = bit en curso
    reg [9:0]    tsh;

    assign tx_busy = (tbit != 4'd0);

    always @(posedge clk) begin
        if (rst) begin
            tbit <= 4'd0; txd <= 1'b1; tcnt <= {CW{1'b0}}; tsh <= 10'h3FF;
        end else if (tbit == 4'd0) begin
            txd <= 1'b1;
            if (tx_start) begin
                tsh  <= {1'b1, tx_data, 1'b0};      // parada, datos, arranque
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
    reg [3:0]    rbit;                  // 0 = esperando arranque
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
                if (!rin) begin                         // arranque: ir al centro
                    rbit <= 4'd1;
                    rcnt <= HALF;
                end
            end else if (rcnt != 0) begin
                rcnt <= rcnt - 1'b1;
            end else begin
                rcnt <= DIVM;
                if (rbit == 4'd1) begin
                    rbit <= rin ? 4'd0 : 4'd2;          // arranque falso
                end else if (rbit <= 4'd9) begin
                    rsh  <= {rin, rsh[7:1]};
                    rbit <= rbit + 4'd1;
                end else begin                          // bit de parada
                    rx_data  <= rsh;
                    rx_valid <= 1'b1;
                    rx_ferr  <= !rin;
                    rbit     <= 4'd0;
                end
            end
        end
    end

endmodule
