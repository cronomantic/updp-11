// updp11_xyloni.v - Top level for the Efinix Xyloni board (Trion T8F81C2)
//
// Board SoC (socs/xyloni.toml, generated into rtl/soc/updp11_soc_xyloni.v): the
// PDP-11 profile with mapping, GPIO, timer, SPI, VGA, keyboard and sound, at
// 25 MHz. The clock comes from the PLL (defined in updp11_xyloni.isf from the
// 33.33 MHz oscillator on GPIOL_20).
//
//   BTN1 (GPIOR_02, active low)  reset
//   BTN2 (GPIOR_15, C9, active low)  gpio0[4]: 1 = pressed
//   FT4232H UART (its interface 2, the third COM port): 115200 8N1
//   LEDs: each one shows status, unless software makes it a GPIO output
//   (gpio0 DIR, bits 3-0); gpio0 IN reads what they show.
//     LED1  heartbeat (the clock runs; faster in debug mode)
//     LED2  CPU stopped (HALT, debugger, breakpoint)
//     LED3  CPU in WAIT
//     LED4  serial console activity
//   J3 IO0 (GPIOL_12, G1, pin 3)  sound (PWM: resistor and capacitor, then to
//                                  an amplifier or a speaker)
//   J3 IO1 (GPIOL_13, F1, pin 4)  timer wave output (tim0_out)
//   SPI (spi0), CS0: microSD SD1: CS GPIOL_00 (G5), DI GPIOL_03 (G4), SCLK GPIOL_09 (J2),
//     DO GPIOL_05 (J3)
//   SPI (spi0), CS1: configuration flash U5 (128 Mbit), through the configuration
//     pins, free after configuration: /CS GPIOL_01_SS_N (J4), CLK GPIOL_02_CCK (H4),
//     DI GPIOL_04_CDI0 (F4), DO GPIOL_06_CDI1 (H3). The FT4232H reaches it through
//     a bus switch (Q6) that only opens while programming it, with CRESET at 0. SCK
//     and MOSI go to both; MISO is taken from the one whose CS is active
//   Parallax VGA-PS/2 adapter (#28075) on J2 (adapter pins -> J2 pins):
//     1 GND -> 1, 2 5V -> 20 (VBUS), 3 KB CLK -> 8, 4 KB DATA -> 9 (both with
//     15 kOhm to GND: the adapter pulls them up to 5 V with 10 kOhm), 5-6 mouse:
//     not connected, 7 R1 -> 12, 8 R0 -> 13, 9 G1 -> 14, 10 G0 -> 15, 11 B1 -> 16,
//     12 B0 -> 17, 13 H -> 18, 14 V -> 19
//
// RAM: 23AA02M serial SRAM on Pmod J3 (HAS_SRAM = 1, docs/soc.md section 6),
// with a CACHE_KB cache (4 KB); with HAS_SRAM = 0, 8 KB of block RAM and the
// Pmod free.
//
//   J3 seen from the front (2x7; the guide numbers by columns: odd on top,
//   even below; the VBUS/GPIOL_7 column, on the right, not soldered):
//     top:    VCC(13) GND(11) IO6(9)  IO4(7)  IO2(5)  IO0(3)  VBUS(1)
//     bottom: VCC(14) GND(12) IO7(10) IO5(8)  IO3(6)  IO1(4)  GPIOL_7(2)
//   VCC (top)               -> VCC  (8)    GND (bottom)            -> VSS  (4)
//   IO6 GPIOL_19 D3, pin 9  -> SIO3 (7)    IO7 GPIOL_18 E3, pin 10 -> CS   (1), 10K to VCC
//   IO4 GPIOL_16 C2, pin 7  -> SCK  (6),   IO5 GPIOL_17 D2, pin 8  -> SIO1 (2)
//                              47 R in series
//   IO2 GPIOL_14 E2, pin 5  -> SIO0 (5)    IO3 GPIOL_15 E1, pin 6  -> SIO2 (3)
//   100 nF between VCC and VSS, next to the SRAM

module updp11_xyloni (
    input  wire       clk,              // PLL output, 25 MHz (also the VGA pixel clock)
    input  wire       pll_locked,
    input  wire       btn1_n,
    input  wire       btn2_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire [3:0] led,

    // Serial SRAM (bidirectional in updp11_xyloni.isf)
    output wire       sram_cs_n,
    output wire       sram_sck,
    output wire [3:0] sram_sio_o,
    output wire [3:0] sram_sio_oe,
    input  wire [3:0] sram_sio_i,

    // Sound, timer and microSD
    output wire       snd,
    output wire       tim_out,
    output wire       sd_cs_n,
    output wire       sd_sck,
    output wire       sd_mosi,
    input  wire       sd_miso,
    output wire       fl_cs_n,          // configuration flash
    output wire       fl_sck,
    output wire       fl_mosi,
    input  wire       fl_miso,

    // VGA-PS/2 adapter on J2
    output wire [1:0] vga_r,
    output wire [1:0] vga_g,
    output wire [1:0] vga_b,
    output wire       vga_hs,
    output wire       vga_vs,
    input  wire       kbd_clk,
    input  wire       kbd_dat
);

    localparam CLK_HZ   = 25000000;     // 33.33 MHz * 24 / 32 (also the VGA pixel clock)
    localparam HAS_SRAM = 1;            // RAM in the serial SRAM on Pmod J3
    localparam CACHE_KB = 4;            // SRAM cache: 9 RAM blocks (with 8 KB the screen does not fit)
    localparam SQI_HALF = 1;            // SCK = 12.5 MHz

    // Reset: until the PLL locks, while BTN1 is pressed, and then for 1024
    // cycles (> tUSER = 12 us required by Efinix after configuration)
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

    // SPI: CS0 to the microSD, CS1 to the flash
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
        .vga_vs(vga_vs), .kbd_clk(kbd_clk), .kbd_dat(kbd_dat),
        .sound_out(snd)
    );

    // Heartbeat: ~1.4 Hz
    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;

    // Serial activity: stretched ~45 ms each time a line goes low
    reg [19:0] act = 20'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 20'hFFFFF;
        else if (act != 0)        act <= act - 20'd1;

    // Status: LED1 heartbeat (~1.4 Hz; 4 times faster in debug mode)
    assign status = {act != 0, waiting, halted, dbg_active ? beat[21] : beat[23]};
    // Each LED comes from the GPIO if software has made it an output
    assign led = (g_oe[3:0] & g_o[3:0]) | (~g_oe[3:0] & status);

endmodule
