// updp11_tang9k.v - Top level for the Sipeed Tang Nano 9K (Gowin GW1NR-LV9QN88PC6/I5)
//
// Board SoC (socs/tang9k.toml, generated into rtl/soc/updp11_soc_tang9k.v): the
// micro (the classic profile with mapping registers and the boards' peripherals)
// with the RAM in the PSRAM of the GW1NR-9 and the picture and the sound over HDMI, at 25.2
// MHz. Pins in updp11_tang9k.cst.
//
// Clocks: the 27 MHz oscillator (pin 52) -> rPLL, 126 MHz (27 x 14 / 3; VCO
// 504 MHz) -> CLKDIV / 5 = 25.2 MHz, the system and pixel clock; the 126 MHz
// is the HDMI serializers' (OSER10, 10 bits in 5 cycles). The second rPLL:
// 63 MHz (27 x 7 / 3; VCO 504 MHz) for the PSRAM, and the same 90 degrees later
// (CLKOUTP) for its CK.
//
//   S1 (pin 3, active low)           reset
//   S2 (pin 4, active low)           gpio0[4]: 1 = pressed; only with S2_BUTTON
//                                    defined (the pin is JTAGSEL_N: as a regular IO,
//                                    JTAG needs S2 held at power-up; see docs/tang9k.md)
//   UART of the BL702 (TX 17, RX 18): 115200 8N1
//   LEDs 1-6 (pins 10, 11, 13, 14, 15, 16, active low):
//     1-4  each one shows status, unless software makes it a GPIO output
//          (gpio0 DIR, bits 3-0); gpio0 IN reads what they show:
//          LED1 heartbeat (the clock runs; faster in debug mode), LED2 CPU
//          stopped (HALT, debugger, breakpoint), LED3 CPU in WAIT, LED4 serial
//          console activity
//     5    timer wave output (tim0_out)
//     6    sound (its PWM: brighter with the volume); steadily on if the PSRAM
//          calibration of either die failed (or has not finished)
//   HDMI (clock 69/68, data 0 71/70, 1 73/72, 2 75/74): the screen and the sound
//   SPI (spi0), CS0: microSD socket (SCLK 36, MOSI 37, CS 38, MISO 39)
//   SPI (spi0), CS1: the P25Q32U flash (MCLK 59, CS 60, MOSI 61, MISO 62; the
//     MSPI pins, as regular IO: the GW1NR-9 boots from its own flash). SCK and
//     MOSI go to both; MISO is taken from the one whose CS is active
//   PS/2 keyboard: clock pin 25, data pin 26 (3.3 V: a 5 V keyboard needs
//     level shifting, docs/tang9k.md)
//
// RAM: the two PSRAM dies of the GW1NR-9 (W955D8MBYA, 4 MB each: 8 MB, 23-bit
// mapping), each through its own updp11_psram_phy at 63 MHz, with a 32 KB cache.

module updp11_tang9k (
    input  wire        clk27,
    input  wire        s1_n,
`ifdef S2_BUTTON
    input  wire        s2_n,
`endif
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [5:0]  led_n,

    // PSRAM of the GW1NR-9 (its own pins: no constraints)
    output wire [1:0]  O_psram_ck,
    output wire [1:0]  O_psram_ck_n,
    inout  wire [1:0]  IO_psram_rwds,
    inout  wire [15:0] IO_psram_dq,
    output wire [1:0]  O_psram_reset_n,
    output wire [1:0]  O_psram_cs_n,

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // microSD and flash
    output wire        sd_cs_n,
    output wire        sd_sck,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        fl_cs_n,
    output wire        fl_sck,
    output wire        fl_mosi,
    input  wire        fl_miso,

    // PS/2 keyboard
    input  wire        kbd_clk,
    input  wire        kbd_dat
);

    localparam CLK_HZ = 25200000;

    // ---- Clocks
    wire clk_x5, pll_lock, clk;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW1NR-9C"),
        .IDIV_SEL(2), .FBDIV_SEL(13), .ODIV_SEL(4),     // 27 x 14 / 3 = 126 MHz, VCO 504 MHz
        .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
        .DYN_SDIV_SEL(2), .PSDA_SEL("0000"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll (
        .CLKIN(clk27), .CLKOUT(clk_x5), .LOCK(pll_lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0),
        .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) div5 (
        .HCLKIN(clk_x5), .RESETN(pll_lock), .CALIB(1'b0), .CLKOUT(clk)
    );

    // The PSRAM's: 63 MHz and the same 90 degrees later (PSDA_SEL: 4 x 22.5)
    wire clkp, clkp90, pllp_lock;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW1NR-9C"),
        .IDIV_SEL(2), .FBDIV_SEL(6), .ODIV_SEL(8),      // 27 x 7 / 3 = 63 MHz, VCO 504 MHz
        .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
        .DYN_SDIV_SEL(2), .PSDA_SEL("0100"), .DUTYDA_SEL("1000"), .DYN_DA_EN("false"),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pllp (
        .CLKIN(clk27), .CLKOUT(clkp), .LOCK(pllp_lock), .CLKOUTP(clkp90), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0),
        .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );

    // ---- Reset: until both PLLs lock, while S1 is pressed, and then for 1024
    // cycles
    reg [2:0]  s1_s = 3'b000;
    reg [10:0] rcnt = 11'd0;
    reg        rst  = 1'b1;
    always @(posedge clk) begin
        s1_s <= {s1_s[1:0], s1_n};
        if (!pll_lock || !pllp_lock || !s1_s[2]) begin
            rcnt <= 11'd0;
            rst  <= 1'b1;
        end else if (!rcnt[10]) begin
            rcnt <= rcnt + 11'd1;
            rst  <= 1'b1;
        end else
            rst  <= 1'b0;
    end

`ifdef S2_BUTTON
    reg [1:0] s2_s = 2'b11;
    always @(posedge clk) s2_s <= {s2_s[0], s2_n};
    wire btn2 = ~s2_s[1];
`else
    wire btn2 = 1'b0;
`endif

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

    // PSRAM: one bit (or byte) per die
    wire        p_reset_n, p_dly_up;
    wire [1:0]  p_ck_en, p_cs_n, p_dq_oe, p_rwds_oe, p_rwds_r, p_rwds_f, p_dly_set, p_dly_tick;
    wire [7:0]  p_dq_a, p_dq_b;
    wire [15:0] p_q_r, p_q_f;
    wire [63:0] p_cal;

    updp11_soc_tang9k #(
        .CLK_HZ(CLK_HZ), .BAUD(115200), .LINE_HZ(50),
        .ROM_LO("monitor_lo.hex"), .ROM_HI("monitor_hi.hex"),
        .HAS_SRAM(1), .CACHE_KB(32)
    ) soc (
        .clk(clk), .rst(rst),
        .uart_rxd(uart_rx), .uart_txd(uart_tx),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .psram_clk(clkp), .psram_reset_n(p_reset_n), .psram_ck_en(p_ck_en), .psram_cs_n(p_cs_n),
        .psram_dq_a(p_dq_a), .psram_dq_b(p_dq_b), .psram_dq_oe(p_dq_oe),
        .psram_rwds_oe(p_rwds_oe), .psram_q_r(p_q_r), .psram_q_f(p_q_f),
        .psram_rwds_r(p_rwds_r), .psram_rwds_f(p_rwds_f), .psram_dly_set(p_dly_set),
        .psram_dly_up(p_dly_up), .psram_dly_tick(p_dly_tick), .psram_cal(p_cal),
        .gpio0_i({btn2, led}), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(tim_out),
        .spi0_sck(spi_sck), .spi0_mosi(spi_mosi), .spi0_miso(spi_miso), .spi0_cs_n(spi_cs_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
        .kbd_clk(kbd_clk), .kbd_dat(kbd_dat),
        .sound_out(snd), .sound_wave(snd_wave), .sound_vol(snd_vol)
    );

    updp11_psram_phy phy0 (
        .clk(clkp), .clk90(clkp90), .ck_en(p_ck_en[0]), .cs_n(p_cs_n[0]), .dq_a(p_dq_a),
        .dq_b(p_dq_b), .dq_oe(p_dq_oe[0]), .rwds_a(1'b0), .rwds_b(1'b0),
        .rwds_oe(p_rwds_oe[0]), .q_r(p_q_r[7:0]), .q_f(p_q_f[7:0]), .rwds_r(p_rwds_r[0]),
        .rwds_f(p_rwds_f[0]), .dly_set(p_dly_set[0]), .dly_up(p_dly_up),
        .dly_tick(p_dly_tick[0]),
        .psram_ck(O_psram_ck[0]), .psram_ck_n(O_psram_ck_n[0]), .psram_cs_n(O_psram_cs_n[0]),
        .psram_dq(IO_psram_dq[7:0]), .psram_rwds(IO_psram_rwds[0])
    );
    updp11_psram_phy phy1 (
        .clk(clkp), .clk90(clkp90), .ck_en(p_ck_en[1]), .cs_n(p_cs_n[1]), .dq_a(p_dq_a),
        .dq_b(p_dq_b), .dq_oe(p_dq_oe[1]), .rwds_a(1'b0), .rwds_b(1'b0),
        .rwds_oe(p_rwds_oe[1]), .q_r(p_q_r[15:8]), .q_f(p_q_f[15:8]), .rwds_r(p_rwds_r[1]),
        .rwds_f(p_rwds_f[1]), .dly_set(p_dly_set[1]), .dly_up(p_dly_up),
        .dly_tick(p_dly_tick[1]),
        .psram_ck(O_psram_ck[1]), .psram_ck_n(O_psram_ck_n[1]), .psram_cs_n(O_psram_cs_n[1]),
        .psram_dq(IO_psram_dq[15:8]), .psram_rwds(IO_psram_rwds[1])
    );
    assign O_psram_reset_n = {2{p_reset_n}};

    // The sound's level: + or - the volume x 2048 as the square wave goes
    wire [15:0] snd_lvl = snd_wave ? {1'b0, snd_vol, 11'd0} : -{1'b0, snd_vol, 11'd0};

    updp11_hdmi_out #(.CLK_HZ(CLK_HZ)) hdmi (
        .clk(clk), .clk_x5(clk_x5), .rst(rst),
        .r({4{vga_r}}), .g({4{vga_g}}), .b({4{vga_b}}), .snd_l(snd_lvl), .snd_r(snd_lvl),
        .tmds_p(tmds_d_p), .tmds_n(tmds_d_n), .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n)
    );

    // ---- LEDs
    // Heartbeat: ~1.5 Hz
    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;

    // Serial activity: stretched ~42 ms each time a line goes low
    reg [19:0] act = 20'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 20'hFFFFF;
        else if (act != 0)        act <= act - 20'd1;

    // Status: LED1 heartbeat (4 times faster in debug mode)
    assign status = {act != 0, waiting, halted, dbg_active ? beat[21] : beat[23]};
    // Each LED comes from the GPIO if software has made it an output
    assign led = (g_oe[3:0] & g_o[3:0]) | (~g_oe[3:0] & status);
    assign led_n = ~{snd | ~(p_cal[15] & p_cal[47]), tim_out, led};

endmodule
