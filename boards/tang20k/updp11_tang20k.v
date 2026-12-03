// updp11_tang20k.v - Top level for the Sipeed Tang Nano 20K (Gowin GW2AR-LV18QN88C8/I7)
//
// Board SoC (socs/tang20k.toml, generated into rtl/soc/updp11_soc_tang20k.v): the
// micro of the Tang Nano 9K (the same peripherals at the same addresses as the
// Xyloni) with the RAM in the SDRAM of the GW2AR-18, the picture and the sound
// over HDMI and the sound also to the board's amplifier, the CPU at 50.4 MHz.
// Pins in updp11_tang20k.cst.
//
// Clocks: the 27 MHz oscillator (pin 4) -> rPLL, 252 MHz (27 x 28 / 3; VCO
// 1008 MHz), and that / 2 = 126 MHz (CLKOUTD):
//   clk    252 / 5 (CLKDIV) = 50.4 MHz: the system clock (CPU, bus, SDRAM)
//   pclk   126 / 5 (CLKDIV) = 25.2 MHz: the pixel clock (the VGA timing and
//          picture, HDMI, I2S), a domain of its own (updp11_vga crosses to it)
//   clk_x5 126 MHz: the HDMI serializers' (OSER10, 10 bits in 5 cycles)
// The SDRAM runs on the system clock: its CLK is clk inverted (an ODDR), so it
// takes what leaves on a rising edge half a cycle later (updp11_sdram). The
// sound (audio's stereo mix, with the square wave of sound) crosses to pclk
// with its toggle: a new pair every 1050 cycles, taken when steady.
//
//   S1 (pin 88, high when pressed)   reset
//   S2 (pin 87, high when pressed)   gpio0[4]: 1 = pressed (held at reset: the monitor)
//   UART of the BL616 (FPGA TX 69, RX 70): 115200 8N1
//   LEDs 0-5 (pins 15-20, active low):
//     0-3  each one shows status, unless software makes it a GPIO output
//          (gpio0 DIR, bits 3-0); gpio0 IN reads what they show:
//          LED0 heartbeat (the clock runs; faster in debug mode), LED1 CPU
//          stopped (HALT, debugger, breakpoint), LED2 CPU in WAIT, LED3 serial
//          console activity
//     4    timer wave output (tim0_out)
//     5    sound (its PWM: brighter with the volume)
//   HDMI (clock 33/34, data 0 35/36, 1 37/38, 2 39/40): the screen and the sound
//   MAX98357A amplifier (I2S: BCLK 56, LRCLK 55, DIN 54; enable 51): the sound
//   SPI (spi0), CS0: microSD socket (SCLK 83, MOSI/CMD 82, CS/D3 81, MISO/D0 84)
//   SPI (spi0), CS1: the 64 Mbit flash the FPGA boots from (CLK 59, CS 60, DI
//     61, DO 62: the MSPI pins, as regular IO). SCK and MOSI go to both; MISO
//     is taken from the one whose CS is active
//   PS/2 keyboard: clock pin 25, data pin 26 (3.3 V: a 5 V keyboard needs the
//     same dividers as on the Xyloni, docs/tang20k.md)
//
// RAM: the SDRAM of the GW2AR-18 (64 Mbit x 32: 8 MB, 23-bit mapping), with a
// 32 KB cache.

module updp11_tang20k (
    input  wire        clk27,
    input  wire        s1,
    input  wire        s2,
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire [5:0]  led_n,

    // SDRAM of the GW2AR-18 (its own pins: no constraints)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq,

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // Amplifier (I2S)
    output wire        i2s_bclk,
    output wire        i2s_lrck,
    output wire        i2s_din,
    output wire        pa_en,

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

    localparam CLK_HZ = 50400000;
    localparam PIX_HZ = 25200000;

    // ---- Clocks
    wire clk_x2, clk_x5, pll_lock, clk, pclk;
    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2AR-18C"),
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
    reg [2:0]  s1_s = 3'b111;
    reg [10:0] rcnt = 11'd0;
    reg        rst  = 1'b1;
    always @(posedge clk) begin
        s1_s <= {s1_s[1:0], s1};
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
    always @(posedge clk) s2_s <= {s2_s[0], s2};
    wire btn2 = s2_s[1];

    wire halted, waiting, bus_init, dbg_active;
    wire [4:0] g_o, g_oe;
    wire [3:0] status, led;
    wire       tim_out, snd, snd_wave;
    wire [3:0] snd_vol;
    wire [15:0] au_l, au_r;                 // the mix of audio (with the square wave)
    wire        au_t;
    wire [1:0] vga_r, vga_g, vga_b;         // (the text alone: unused, the GPU mixes it)
    wire       vga_hs, vga_vs;
    wire [7:0] gpu_r, gpu_g, gpu_b;         // the picture: the GPU's bitmap and the text
    wire       gpu_hs, gpu_vs;

    // SPI: CS0 to the microSD, CS1 to the flash
    wire       spi_sck, spi_mosi;
    wire [1:0] spi_cs_n;
    wire       spi_miso = spi_cs_n[1] ? sd_miso : fl_miso;
    assign sd_sck  = spi_sck;  assign sd_mosi = spi_mosi; assign sd_cs_n = spi_cs_n[0];
    assign fl_sck  = spi_sck;  assign fl_mosi = spi_mosi; assign fl_cs_n = spi_cs_n[1];

    // SDRAM
    wire [31:0] sd_dq_o;
    wire        sd_dq_oe;
    assign IO_sdram_dq = sd_dq_oe ? sd_dq_o : 32'hzzzzzzzz;

    updp11_soc_tang20k #(
        .CLK_HZ(CLK_HZ), .BAUD(115200), .LINE_HZ(50),
        .ROM_LO("monitor_lo.hex"), .ROM_HI("monitor_hi.hex"),
        .HAS_SRAM(1), .CACHE_KB(32)
    ) soc (
        .clk(clk), .rst(rst),
        .uart_rxd(uart_rx), .uart_txd(uart_tx),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_we_n(O_sdram_wen_n), .sdram_dqm(O_sdram_dqm),
        .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba), .sdram_dq_o(sd_dq_o),
        .sdram_dq_oe(sd_dq_oe), .sdram_dq_i(IO_sdram_dq),
        .gpio0_i({btn2, led}), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(tim_out),
        .spi0_sck(spi_sck), .spi0_mosi(spi_mosi), .spi0_miso(spi_miso), .spi0_cs_n(spi_cs_n),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b), .vga_hs(vga_hs), .vga_vs(vga_vs),
        .vga_pclk(pclk), .vga_prst(prst),
        .gpu_r(gpu_r), .gpu_g(gpu_g), .gpu_b(gpu_b), .gpu_hs(gpu_hs), .gpu_vs(gpu_vs),
        .kbd_clk(kbd_clk), .kbd_dat(kbd_dat),
        .sound_out(snd), .sound_wave(snd_wave), .sound_vol(snd_vol),
        .audio_l(au_l), .audio_r(au_r), .audio_t(au_t)
    );

    // The SDRAM's clock: clk inverted (low while clk is high)
`ifdef GOWIN
    wire sclk_q1;
    ODDR #(.INIT(1'b1)) o_sclk (.Q0(O_sdram_clk), .Q1(sclk_q1), .D0(1'b0), .D1(1'b1), .TX(1'b0),
                                .CLK(clk));
`else
    assign O_sdram_clk = ~clk;
`endif

    // The sound (audio's mix: a new pair every 1050 cycles of clk, with au_t
    // toggling), brought to pclk: taken once the toggle has crossed, when the
    // pair has been steady for a while
    reg [2:0]  au_s = 3'd0;
    reg [15:0] p_l = 16'd0, p_r = 16'd0;
    always @(posedge pclk) begin
        au_s <= {au_s[1:0], au_t};
        if (au_s[2] != au_s[1]) begin
            p_l <= au_l;
            p_r <= au_r;
        end
    end

    updp11_hdmi_out #(.CLK_HZ(PIX_HZ)) hdmi (
        .clk(pclk), .clk_x5(clk_x5), .rst(prst),
        .r(gpu_r), .g(gpu_g), .b(gpu_b), .snd_l(p_l), .snd_r(p_r),
        .tmds_p(tmds_d_p), .tmds_n(tmds_d_n), .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n)
    );

    // The amplifier: always on (its SD_MODE high: it plays the left word; MONO puts
    // (L + R) / 2 in both)
    updp11_i2s_out #(.BDIV(8), .MONO(1)) i2s (        // on pclk: BCLK 1.575 MHz, 49.2 kHz
        .clk(pclk), .rst(prst), .snd_l(p_l), .snd_r(p_r),
        .bclk(i2s_bclk), .lrclk(i2s_lrck), .din(i2s_din)
    );
    assign pa_en = 1'b1;

    // ---- LEDs
    // Heartbeat: ~1.5 Hz
    reg [24:0] beat = 25'd0;
    always @(posedge clk) beat <= beat + 25'd1;

    // Serial activity: stretched ~42 ms each time a line goes low
    reg [20:0] act = 21'd0;
    always @(posedge clk)
        if (!uart_rx || !uart_tx) act <= 21'h1FFFFF;
        else if (act != 0)        act <= act - 21'd1;

    // Status: LED0 heartbeat (4 times faster in debug mode)
    assign status = {act != 0, waiting, halted, dbg_active ? beat[22] : beat[24]};
    // Each LED comes from the GPIO if software has made it an output
    assign led = (g_oe[3:0] & g_o[3:0]) | (~g_oe[3:0] & status);
    assign led_n = ~{snd, tim_out, led};

endmodule
