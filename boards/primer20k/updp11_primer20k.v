// updp11_primer20k.v - Top level for the Sipeed Tang Primer 20K (Gowin
// GW2A-LV18PG256C8/I7) in its Dock
//
// Board SoC (socs/primer20k.toml, generated into rtl/soc/updp11_soc_primer20k.v),
// first stage: the micro of the Tang Nano 20K without its GPU and its sound by
// samples, the RAM in 64 KB of block RAM (the DDR3, to come), the picture and the
// sound over HDMI and the sound also to the Dock's DAC (the headphone jack), the
// CPU at 50.4 MHz. Pins in updp11_primer20k.cst (the core board's schematic 3690
// and the Dock's 3713/3714).
//
// Clocks, as on the Tang Nano 20K: the 27 MHz oscillator (H11) -> rPLL, 252 MHz
// (27 x 28 / 3; VCO 1008 MHz), and that / 2 = 126 MHz (CLKOUTD):
//   clk    252 / 5 (CLKDIV) = 50.4 MHz: the system clock (CPU, bus)
//   pclk   126 / 5 (CLKDIV) = 25.2 MHz: the pixel clock (the VGA timing and
//          picture, HDMI, the DAC), a domain of its own (updp11_vga crosses to it)
//   clk_x5 126 MHz: the HDMI serializers' (OSER10, 10 bits in 5 cycles)
// The sound's wave and volume cross to pclk through two flip-flops (a volume
// caught halfway is one wrong sample at most).
//
//   S1 (key 0, T10, low when pressed; also the core board's reset chip)  reset
//   S2 (key 1, T3, a 1.5 V bank, low when pressed)   gpio0[4]: 1 = pressed (held
//      at reset: the monitor)
//   UART of the BL702 (FPGA TX M11, RX T13): 115200 8N1
//   LEDs 2-5 of the Dock (N16, N14, L16, L14, active low): each one shows status,
//     unless software makes it a GPIO output (gpio0 DIR, bits 3-0); gpio0 IN
//     reads what they show: LED2 heartbeat (the clock runs; faster in debug
//     mode), LED3 CPU stopped (HALT, debugger, breakpoint), LED4 CPU in WAIT,
//     LED5 serial console activity. (LEDs 0 and 1 are on the DONE and READY
//     pins: not used.)
//   HDMI (clock G16/H15, data 0 H14/H16, 1 J15/K16, 2 K14/K15): the screen and the
//     sound
//   PT8211 DAC (BCK N15, WS P16, DIN P15; the headphone amplifier's enable R16):
//     the sound, left-justified
//   SPI (spi0), CS0: the core board's microSD in SPI mode (CLK N10, CMD/MOSI R14,
//     D3/CS N11, D0/MISO M8)
//   SPI (spi0), CS1: the 32 Mbit flash the FPGA boots from (CS M9, CLK L10, DI
//     R10, DO P10: the MSPI pins, as regular IO). SCK and MOSI go to both; MISO
//     is taken from the one whose CS is active
//   Keyboard: none yet (no PS/2 on the Dock; a USB keyboard comes later): idle
//
// RAM: 64 KB of block RAM (32 of the 46 blocks), 18-bit mapping.

module updp11_primer20k (
    input  wire        clk27,
    input  wire        s1_n,
    input  wire        s2_n,
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [3:0]  led_n,

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // PT8211 DAC and the headphone amplifier
    output wire        dac_bck,
    output wire        dac_ws,
    output wire        dac_din,
    output wire        pa_en,

    // microSD and flash
    output wire        sd_cs_n,
    output wire        sd_sck,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        fl_cs_n,
    output wire        fl_sck,
    output wire        fl_mosi,
    input  wire        fl_miso
);

    localparam CLK_HZ = 50400000;
    localparam PIX_HZ = 25200000;

    // ---- Clocks
    wire clk_x2, clk_x5, pll_lock, clk, pclk;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2A-18C"),
        .IDIV_SEL(2), .FBDIV_SEL(27), .ODIV_SEL(4),     // 27 x 28 / 3 = 252 MHz, VCO 1008 MHz
        .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
        .DYN_SDIV_SEL(2), .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll (                                             // CLKOUTD: 252 / 2 = 126 MHz
        .CLKIN(clk27), .CLKOUT(clk_x2), .LOCK(pll_lock), .CLKOUTP(), .CLKOUTD(clk_x5), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0),
        .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) div5 (           // 50.4 MHz
        .HCLKIN(clk_x2), .RESETN(pll_lock), .CALIB(1'b0), .CLKOUT(clk)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) div5p (          // 25.2 MHz
        .HCLKIN(clk_x5), .RESETN(pll_lock), .CALIB(1'b0), .CLKOUT(pclk)
    );

    // ---- Reset: until the PLL locks, while S1 is pressed, and then for 1024 cycles
    reg [2:0]  s1_s = 3'b000;
    reg [10:0] rcnt = 11'd0;
    reg        rst  = 1'b1;
    always @(posedge clk) begin
        s1_s <= {s1_s[1:0], ~s1_n};
        if (!pll_lock || s1_s[2]) begin
            rcnt <= 11'd0;
            rst  <= 1'b1;
        end else if (!rcnt[10]) begin
            rcnt <= rcnt + 11'd1;
            rst  <= 1'b1;
        end else
            rst  <= 1'b0;
    end

    // The pixel clock's reset: rst, brought to pclk (the VGA timing and HDMI
    // start together from it)
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};
    wire prst = prst_s[1];

    reg [1:0] s2_s = 2'b00;
    always @(posedge clk) s2_s <= {s2_s[0], ~s2_n};
    wire btn2 = s2_s[1];

    wire halted, waiting, bus_init, dbg_active;
    wire [4:0] g_o, g_oe;
    wire [3:0] status, led;
    wire       tim_out, snd, snd_wave;
    wire [3:0] snd_vol;
    wire [1:0] vga_r, vga_g, vga_b;
    wire       vga_hs, vga_vs;

    // SPI: CS0 to the microSD, CS1 to the flash
    wire       spi_sck, spi_mosi;
    wire [1:0] spi_cs_n;
    wire       spi_miso = spi_cs_n[1] ? sd_miso : fl_miso;
    assign sd_sck  = spi_sck;  assign sd_mosi = spi_mosi; assign sd_cs_n = spi_cs_n[0];
    assign fl_sck  = spi_sck;  assign fl_mosi = spi_mosi; assign fl_cs_n = spi_cs_n[1];

    updp11_soc_primer20k #(
        .CLK_HZ(CLK_HZ), .BAUD(115200), .LINE_HZ(50),
        .ROM_LO("monitor_lo.hex"), .ROM_HI("monitor_hi.hex"),
        .HAS_SRAM(0)
    ) soc (
        .clk(clk), .rst(rst),
        .uart_rxd(uart_rx), .uart_txd(uart_tx),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(), .sram_sck(), .sram_sio_o(), .sram_sio_oe(), .sram_sio_i(4'b0000),
        .gpio0_i({btn2, led}), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(tim_out),
        .spi0_sck(spi_sck), .spi0_mosi(spi_mosi), .spi0_miso(spi_miso), .spi0_cs_n(spi_cs_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
        .vga_pclk(pclk), .vga_prst(prst),
        .kbd_clk(1'b1), .kbd_dat(1'b1),             // (no keyboard yet: the lines idle)
        .sound_out(snd), .sound_wave(snd_wave), .sound_vol(snd_vol)
    );

    // The sound, brought to pclk: + or - the volume x 2048 as the wave goes
    reg [4:0] snd_s1, snd_s2;
    always @(posedge pclk) begin
        snd_s1 <= {snd_wave, snd_vol};
        snd_s2 <= snd_s1;
    end
    wire [15:0] p_lvl = snd_s2[4] ? {1'b0, snd_s2[3:0], 11'd0} : -{1'b0, snd_s2[3:0], 11'd0};

    updp11_hdmi_out #(.CLK_HZ(PIX_HZ)) hdmi (
        .clk(pclk), .clk_x5(clk_x5), .rst(prst),
        .r({4{vga_r}}), .g({4{vga_g}}), .b({4{vga_b}}), .snd_l(p_lvl), .snd_r(p_lvl),
        .tmds_p(tmds_d_p), .tmds_n(tmds_d_n), .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n)
    );

    // The PT8211: left-justified (the MSB with the WS edge), WS low for the left
    updp11_i2s_out #(.BDIV(8), .LJ(1)) dac (           // on pclk: BCK 1.575 MHz, 49.2 kHz
        .clk(pclk), .rst(prst), .snd_l(p_lvl), .snd_r(p_lvl),
        .bclk(dac_bck), .lrclk(dac_ws), .din(dac_din)
    );
    assign pa_en = 1'b1;                    // the headphone amplifier: always on

    // ---- LEDs
    // Heartbeat: ~1.5 Hz
    reg [24:0] beat = 25'd0;
    always @(posedge clk) beat <= beat + 25'd1;

    // Serial activity: stretched ~42 ms each time a line goes low
    reg [20:0] act = 21'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 21'h1FFFFF;
        else if (act != 0)        act <= act - 21'd1;

    // Status: LED2 heartbeat (4 times faster in debug mode)
    assign status = {act != 0, waiting, halted, dbg_active ? beat[22] : beat[24]};
    // Each LED comes from the GPIO if software has made it an output
    assign led = (g_oe[3:0] & g_o[3:0]) | (~g_oe[3:0] & status);
    assign led_n = ~led;

endmodule
