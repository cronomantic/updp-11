// updp11_xyloni.v - Top de la placa Efinix Xyloni (Trion T8F81C2)
//
// SoC de la placa (socs/xyloni.toml, generado en rtl/soc/updp11_soc_xyloni.v): el
// perfil PDP-11 con mapeo, GPIO, temporizador, SPI, VGA, teclado y sonido, a 25 MHz. El reloj sale del PLL
// (definido en updp11_xyloni.isf a partir del oscilador de 33,33 MHz en GPIOL_20).
//
//   BTN1 (GPIOR_02, activo a nivel bajo)  reset
//   BTN2 (GPIOR_15, C9, activo a nivel bajo)  gpio0[4]: 1 = pulsado
//   UART del FT4232H (su interfaz 2, el tercer puerto COM): 115200 8N1
//   LEDs: cada uno muestra el estado, salvo que el programa lo ponga como salida
//   del GPIO (gpio0 DIR, bits 3-0); gpio0 IN lee lo que muestran.
//     LED1  latido (el reloj funciona; más rápido en modo depuración)
//     LED2  CPU parada (HALT, depurador, ruptura)
//     LED3  CPU en WAIT
//     LED4  actividad en la consola serie
//   J3 IO0 (GPIOL_12, G1, pin 3)  sonido (PWM: resistencia y condensador, y al
//                                  amplificador o al altavoz)
//   J3 IO1 (GPIOL_13, F1, pin 4)  onda del temporizador (tim0_out)
//   SPI (spi0), CS0: microSD SD1: CS GPIOL_00 (G5), DI GPIOL_03 (G4), SCLK GPIOL_09 (J2),
//     DO GPIOL_05 (J3)
//   SPI (spi0), CS1: flash de configuración U5 (128 Mbit), por los pines de configuración,
//     libres tras configurar: /CS GPIOL_01_SS_N (J4), CLK GPIOL_02_CCK (H4), DI
//     GPIOL_04_CDI0 (F4), DO GPIOL_06_CDI1 (H3). El FT4232H llega a ella por un
//     conmutador de bus (Q6) que solo abre al programarla, con CRESET a 0. SCK y MOSI
//     van a las dos; MISO se toma de la que tenga el CS activo
//   Adaptador VGA-PS/2 de Parallax (#28075) en J2 (pines del adaptador -> de J2):
//     1 GND -> 1, 2 5V -> 20 (VBUS), 3 KB CLK -> 8, 4 KB DATA -> 9 (las dos con
//     15 kOhm a GND: el adaptador las sube a 5 V con 10 kOhm), 5-6 ratón: sin
//     conectar, 7 R1 -> 12, 8 R0 -> 13, 9 G1 -> 14, 10 G0 -> 15, 11 B1 -> 16,
//     12 B0 -> 17, 13 H -> 18, 14 V -> 19
//
// RAM: SRAM serie 23AA02M en el Pmod J3 (HAS_SRAM = 1, docs/soc.md §6), con
// una caché de CACHE_KB (4 KB); con HAS_SRAM = 0, 8 KB de RAM de bloques y el Pmod libre.
//
//   J3 visto de frente (2x7; la guía numera por columnas: impares arriba,
//   pares abajo; la columna de VBUS/GPIOL_7, a la derecha, sin soldar):
//     arriba: VCC(13) GND(11) IO6(9)  IO4(7)  IO2(5)  IO0(3)  VBUS(1)
//     abajo:  VCC(14) GND(12) IO7(10) IO5(8)  IO3(6)  IO1(4)  GPIOL_7(2)
//   VCC (arriba)            -> VCC  (8)    GND (abajo)             -> VSS  (4)
//   IO6 GPIOL_19 D3, pin 9  -> SIO3 (7)    IO7 GPIOL_18 E3, pin 10 -> CS   (1), 10K a VCC
//   IO4 GPIOL_16 C2, pin 7  -> SCK  (6),   IO5 GPIOL_17 D2, pin 8  -> SIO1 (2)
//                              47 R en serie
//   IO2 GPIOL_14 E2, pin 5  -> SIO0 (5)    IO3 GPIOL_15 E1, pin 6  -> SIO2 (3)
//   100 nF entre VCC y VSS, junto a la SRAM

module updp11_xyloni (
    input  wire       clk,              // salida del PLL, 25 MHz (también el píxel de la VGA)
    input  wire       pll_locked,
    input  wire       btn1_n,
    input  wire       btn2_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire [3:0] led,

    // SRAM serie (bidireccionales en updp11_xyloni.isf)
    output wire       sram_cs_n,
    output wire       sram_sck,
    output wire [3:0] sram_sio_o,
    output wire [3:0] sram_sio_oe,
    input  wire [3:0] sram_sio_i,

    // Sonido, temporizador y microSD
    output wire       snd,
    output wire       tim_out,
    output wire       sd_cs_n,
    output wire       sd_sck,
    output wire       sd_mosi,
    input  wire       sd_miso,
    output wire       fl_cs_n,          // flash de configuración
    output wire       fl_sck,
    output wire       fl_mosi,
    input  wire       fl_miso,

    // Adaptador VGA-PS/2 en J2
    output wire [1:0] vga_r,
    output wire [1:0] vga_g,
    output wire [1:0] vga_b,
    output wire       vga_hs,
    output wire       vga_vs,
    input  wire       kbd_clk,
    input  wire       kbd_dat
);

    localparam CLK_HZ   = 25000000;     // 33,33 MHz * 24 / 32 (también el píxel de la VGA)
    localparam HAS_SRAM = 1;            // RAM en la SRAM serie del Pmod J3
    localparam CACHE_KB = 4;            // caché de la SRAM: 9 bloques de RAM (con 8 KB no cabe la pantalla)
    localparam SQI_HALF = 1;            // SCK = 12,5 MHz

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
    wire [4:0] g_o, g_oe;
    wire [3:0] status;

    // SPI: CS0 a la microSD, CS1 a la flash
    wire       spi_sck, spi_mosi;
    wire [1:0] spi_cs_n;
    wire       spi_miso = spi_cs_n[1] ? sd_miso : fl_miso;
    assign sd_sck  = spi_sck;  assign sd_mosi = spi_mosi; assign sd_cs_n = spi_cs_n[0];
    assign fl_sck  = spi_sck;  assign fl_mosi = spi_mosi; assign fl_cs_n = spi_cs_n[1];

    updp11_soc_xyloni #(
        .CLK_HZ(CLK_HZ), .BAUD(115200), .LINE_HZ(50),
        .ROM_LO("monitor_lo.hex"), .ROM_HI("monitor_hi.hex"),
        .HAS_SRAM(HAS_SRAM), .CACHE_KB(CACHE_KB), .SQI_HALF(SQI_HALF)
    ) soc (
        .clk(clk), .rst(rst),
        .uart_rxd(uart_rx), .uart_txd(uart_tx),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(sram_cs_n), .sram_sck(sram_sck), .sram_sio_o(sram_sio_o),
        .sram_sio_oe(sram_sio_oe), .sram_sio_i(sram_sio_i),
        .gpio0_i({~btn2_n, led}), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(tim_out),
        .spi0_sck(spi_sck), .spi0_mosi(spi_mosi), .spi0_miso(spi_miso), .spi0_cs_n(spi_cs_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs),
        .vga_vs(vga_vs), .teclado_clk(kbd_clk), .teclado_dat(kbd_dat),
        .sonido_out(snd)
    );

    // Latido: ~1,4 Hz
    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;

    // Actividad serie: se alarga ~45 ms cada vez que una línea baja
    reg [19:0] act = 20'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 20'hFFFFF;
        else if (act != 0)        act <= act - 20'd1;

    // Estado: LED1 latido (~1,4 Hz; 4 veces más rápido en modo depuración)
    assign status = {act != 0, waiting, halted, dbg_active ? beat[21] : beat[23]};
    // Cada LED, del GPIO si el programa lo ha puesto como salida
    assign led = (g_oe[3:0] & g_o[3:0]) | (~g_oe[3:0] & status);

endmodule
