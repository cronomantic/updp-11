// updp11_xyloni.v - Top de la placa Efinix Xyloni (Trion T8F81C2)
//
// SoC perfil PDP-11 a 31,25 MHz. El reloj sale del PLL (definido en
// updp11_xyloni.isf a partir del oscilador de 33,33 MHz en GPIOL_20).
//
//   BTN1 (GPIOR_02, activo a nivel bajo)  reset
//   UART del FT4232H (su interfaz 2, el tercer puerto COM): 115200 8N1
//   LED1  latido (el reloj funciona; más rápido en modo depuración)
//   LED2  CPU parada (HALT, depurador, ruptura)
//   LED3  CPU en WAIT
//   LED4  actividad en la consola serie

module updp11_xyloni (
    input  wire       clk,              // salida del PLL, 31,25 MHz
    input  wire       pll_locked,
    input  wire       btn1_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire [3:0] led
);

    localparam CLK_HZ = 31250000;       // 33,33 MHz * 30 / 32

    // Reset: hasta que el PLL engancha, con BTN1 pulsado, y después durante
    // 1024 ciclos (> tUSER = 12 us que pide Efinix tras la configuración)
    reg [2:0]  btn_s = 3'b000;
    reg [10:0] rcnt  = 11'd0;
    reg        rst   = 1'b1;
    always @(posedge clk) begin
        btn_s <= {btn_s[1:0], btn1_n};
        if (!pll_locked || !btn_s[2]) begin
            rcnt <= 11'd0;
            rst  <= 1'b1;
        end else if (!rcnt[10]) begin
            rcnt <= rcnt + 11'd1;
            rst  <= 1'b1;
        end else
            rst  <= 1'b0;
    end

    wire halted, waiting, bus_init, dbg_active;

    updp11_soc_pdp11 #(
        .CLK_HZ(CLK_HZ), .BAUD(115200), .LINE_HZ(50),
        .ROM_LO("monitor_lo.hex"), .ROM_HI("monitor_hi.hex")
    ) soc (
        .clk(clk), .rst(rst),
        .uart_rxd(uart_rx), .uart_txd(uart_tx),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active)
    );

    // Latido: ~1,4 Hz
    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;

    // Actividad serie: se alarga ~45 ms cada vez que una línea baja
    reg [19:0] act = 20'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 20'hFFFFF;
        else if (act != 0)        act <= act - 20'd1;

    // LED1: latido (~1,4 Hz; 4 veces más rápido en modo depuración)
    assign led = {act != 0, waiting, halted, dbg_active ? beat[21] : beat[23]};

endmodule
