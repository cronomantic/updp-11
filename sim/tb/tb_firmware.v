// tb_firmware.v - The Xyloni firmware on the board SoC
//
// The ROM (sw/monitor/xyloni.s) boots the firmware from the flash model
// (fw.hex at 0x200000); once BASIC is up (an "R" at row 2, column 0) and
// ESPERA (wait) more cycles have passed, a modelled PS/2 keyboard sends the
// bytes of keys.hex (scan codes; the board's slow bit, but faster: 4 us
// per bit, PAUSA (pause) cycles between bytes). At the end it dumps the
// screen to screen.txt: one line per cell, "row column char colour" in hex.
// Checked by sim/firmware_check.py.
//
// With TANG9K defined, the Tang Nano 9K SoC instead (socs/tang9k.toml): the RAM
// in the PSRAM (updp11_psram_phy and the W955D8MBYA model, with its real
// start-up wait), the firmware at 0 in the flash, 25.2 MHz. With TANG20K, the
// Tang Nano 20K SoC (socs/tang20k.toml): the RAM in the model of the GW2AR-18's
// SDRAM (its real start-up wait too), the firmware at 0x200000 in an 8 MB flash,
// the system clock at 50.4 MHz and the picture on a pixel clock of its own (25.2
// MHz, out of phase), as on the board. With PRIMER20K, the Tang Primer 20K SoC
// (socs/primer20k.toml): the RAM in the DDR3, here a stand-in for its controller's
// user's side (ddr3_user_model: the controller is simulated on its own), the
// firmware at 0x200000 in a 4 MB flash, the clocks as the Tang Nano 20K's, and the
// keyboard a USB one: the reports of usb.hex (the same keys) given by a keyboard behind a
// ULPI PHY (ulpi_kbd_model, full speed) to the host of rtl/usb (ulpi_kbd_host, its
// millisecond shortened to 50 us and its PS/2 bit to 4 us), whose PS/2 lines go to the
// SoC's keyboard, as on the board; each report once the previous one's codes are out.
`timescale 1ns/1ps

module tb_firmware;
`ifdef TANG20K
    parameter CLK_HZ  = 50400000;
    localparam FW = 24'h200000;
    localparam FL_SIZE = 8 * 1024 * 1024;
`elsif PRIMER20K
    parameter CLK_HZ  = 50400000;
    localparam FW = 24'h200000;
    localparam FL_SIZE = 4 * 1024 * 1024;
`elsif TANG9K
    parameter CLK_HZ  = 25200000;
    localparam FW = 24'h000000;
    localparam FL_SIZE = 4 * 1024 * 1024;
`else
    localparam FL_SIZE = 4 * 1024 * 1024;
    parameter CLK_HZ  = 25000000;       // the real one: the keyboard uses it for its timeout
    localparam FW = 24'h200000;
`endif
    parameter BAUD    = 115200;
    parameter ESPERA  = 20000;          // cycles after the welcome text before typing
    parameter PAUSA   = 3000;           // cycles between keyboard bytes
    parameter FIN     = 200000;         // cycles after the last key

    reg clk = 0, rst = 1;
    always #(500000000.0 / CLK_HZ) clk = ~clk;

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;
    wire       s_sck, s_mosi, fl_miso;
    wire [1:0] s_cs_n;
    wire [4:0] g_o, g_oe;
    reg        kclk = 1, kdat = 1;

`ifdef TANG20K
    wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_oe;
    wire [3:0]  sd_dqm;
    wire [10:0] sd_a;
    wire [1:0]  sd_ba;
    wire [31:0] sd_o, sd_dq;
    assign sd_dq = sd_oe ? sd_o : 32'hzzzzzzzz;

    // The pixel clock (25.2 MHz) and its reset, as the board makes them
    reg       pclk = 1'b0;
    initial #2.3 forever #19.841 pclk = ~pclk;
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};

    updp11_soc_tang20k #(.CLK_HZ(CLK_HZ), .BAUD(BAUD),
                         .ROM_LO("rom_lo.hex"), .ROM_HI("rom_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sdram_cke(sd_cke), .sdram_cs_n(sd_cs_n), .sdram_ras_n(sd_ras_n), .sdram_cas_n(sd_cas_n),
        .sdram_we_n(sd_we_n), .sdram_dqm(sd_dqm), .sdram_addr(sd_a), .sdram_ba(sd_ba),
        .sdram_dq_o(sd_o), .sdram_dq_oe(sd_oe), .sdram_dq_i(sd_dq),
        .gpio0_i(5'b00000), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_cs_n(s_cs_n),
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .vga_pclk(pclk), .vga_prst(prst_s[1]),
        .kbd_clk(kclk), .kbd_dat(kdat), .sound_out(), .sound_wave(), .sound_vol()
    );

    // The SDRAM of the GW2AR-18 (8 MB), its clock clk inverted, as on the board
    wire #1 sclk = ~clk;
    sdram_gw2ar sdram (
        .clk(sclk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n), .cas_n(sd_cas_n),
        .we_n(sd_we_n), .dqm(sd_dqm), .addr(sd_a), .ba(sd_ba), .dq(sd_dq)
    );
`elsif PRIMER20K
    wire        d_ready, d_cmd_valid, d_cmd_ready, d_cmd_we, d_wr_valid, d_wr_ready, d_rd_valid;
    wire [27:0] d_cmd_addr;
    wire [7:0]  d_cmd_len;
    wire [31:0] d_wr_data, d_rd_data;
    wire [3:0]  d_wr_mask;
    // The pixel clock (25.2 MHz) and its reset, as the board makes them
    reg       pclk = 1'b0;
    initial #2.3 forever #19.841 pclk = ~pclk;
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};

    // the USB keyboard: the PHY and the keyboard, the host, hid2ps2
    wire        u_clk, u_dir, u_nxt, u_stp, u_oe, k_clk, k_dat;
    wire [7:0]  u_pd, u_ld;
    ulpi_kbd_model #(.LS(0), .MPS0(64), .NAK_PCT(10), .FRAME(3000)) um (
        .clk(u_clk), .dir(u_dir), .nxt(u_nxt), .dout(u_pd), .lin(u_ld), .loe(u_oe), .stp(u_stp),
        .attached(1'b1)
    );
    ulpi_kbd_host #(.CLK_HZ(3000000), .BIT_HZ(12500)) uh (       // (bits: 3e6 / 12500 / 4
        .clk(u_clk), .rst(rst), .dir(u_dir), .nxt(u_nxt), .data_i(u_pd), .ineg(1'b1), .data_o(u_ld),   // = 60
        .data_oe(u_oe), .stp(u_stp), .ps2_clk(k_clk), .ps2_dat(k_dat), .diag()   // cycles a quarter)
    );
    wire usb_quiet = um.rq_r == um.rq_w && uh.f_empty && uh.nb == 0 && uh.rest == 0;

    updp11_soc_primer20k #(.CLK_HZ(CLK_HZ), .BAUD(BAUD),
                           .ROM_LO("rom_lo.hex"), .ROM_HI("rom_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .ddr_ready(d_ready), .ddr_cmd_valid(d_cmd_valid), .ddr_cmd_ready(d_cmd_ready),
        .ddr_cmd_we(d_cmd_we), .ddr_cmd_addr(d_cmd_addr), .ddr_cmd_len(d_cmd_len),
        .ddr_wr_valid(d_wr_valid), .ddr_wr_ready(d_wr_ready), .ddr_wr_data(d_wr_data),
        .ddr_wr_mask(d_wr_mask), .ddr_rd_valid(d_rd_valid), .ddr_rd_data(d_rd_data),
        .gpio0_i(5'b00000), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_cs_n(s_cs_n),
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .vga_pclk(pclk), .vga_prst(prst_s[1]),
        .kbd_clk(k_clk), .kbd_dat(k_dat), .sound_out(), .sound_wave(), .sound_vol()
    );
    ddr3_user_model ddr (
        .clk(clk), .rst(rst), .ready(d_ready), .cmd_valid(d_cmd_valid), .cmd_ready(d_cmd_ready),
        .cmd_we(d_cmd_we), .cmd_addr(d_cmd_addr), .cmd_len(d_cmd_len), .wr_valid(d_wr_valid),
        .wr_ready(d_wr_ready), .wr_data(d_wr_data), .wr_mask(d_wr_mask),
        .rd_valid(d_rd_valid), .rd_data(d_rd_data)
    );
`elsif TANG9K
    reg        clkp = 1'b0, clkp90 = 1'b0;            // the PSRAM's: 63 MHz, and 90 degrees later
    initial #3.3 forever #7.937 clkp = ~clkp;
    always @(clkp) clkp90 <= #3.968 clkp;
    wire       p_reset_n, p_dly_up;
    wire [1:0] p_ck_en, p_cs_n, p_dq_oe, p_rwds_oe, p_rwds_r, p_rwds_f, p_dly_set, p_dly_tick;
    wire [7:0] p_dq_a, p_dq_b;
    wire [15:0] p_q_r, p_q_f;
    wire [63:0] p_cal;

    updp11_soc_tang9k #(.CLK_HZ(CLK_HZ), .BAUD(BAUD),
                        .ROM_LO("rom_lo.hex"), .ROM_HI("rom_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .psram_clk(clkp), .psram_reset_n(p_reset_n), .psram_ck_en(p_ck_en), .psram_cs_n(p_cs_n),
        .psram_dq_a(p_dq_a), .psram_dq_b(p_dq_b), .psram_dq_oe(p_dq_oe),
        .psram_rwds_oe(p_rwds_oe), .psram_q_r(p_q_r), .psram_q_f(p_q_f),
        .psram_rwds_r(p_rwds_r), .psram_rwds_f(p_rwds_f), .psram_dly_set(p_dly_set),
        .psram_dly_up(p_dly_up), .psram_dly_tick(p_dly_tick), .psram_cal(p_cal),
        .gpio0_i(5'b00000), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_cs_n(s_cs_n),
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .kbd_clk(kclk), .kbd_dat(kdat), .sound_out(), .sound_wave(), .sound_vol()
    );

    // One PHY and one W955D8MBYA model (4 MB) per die
    genvar g;
    generate for (g = 0; g < 2; g = g + 1) begin : die
        wire       ck, ck_n, pcs_n, rwds;
        wire [7:0] dq;
        updp11_psram_phy phy (
            .clk(clkp), .clk90(clkp90), .ck_en(p_ck_en[g]), .cs_n(p_cs_n[g]), .dq_a(p_dq_a),
            .dq_b(p_dq_b), .dq_oe(p_dq_oe[g]), .rwds_a(1'b0), .rwds_b(1'b0),
            .rwds_oe(p_rwds_oe[g]), .q_r(p_q_r[8*g +: 8]), .q_f(p_q_f[8*g +: 8]),
            .rwds_r(p_rwds_r[g]), .rwds_f(p_rwds_f[g]), .dly_set(p_dly_set[g]),
            .dly_up(p_dly_up), .dly_tick(p_dly_tick[g]),
            .psram_ck(ck), .psram_ck_n(ck_n), .psram_cs_n(pcs_n), .psram_dq(dq),
            .psram_rwds(rwds)
        );
        hyperram_w955 #(.AW(21)) psram (
            .ck(ck), .ck_n(ck_n), .cs_n(pcs_n), .reset_n(p_reset_n), .dq(dq), .rwds(rwds)
        );
    end endgenerate
`else
    updp11_soc_xyloni #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SQI_INIT(50),
                        .ROM_LO("rom_lo.hex"), .ROM_HI("rom_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio),
        .gpio0_i(5'b00000), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_cs_n(s_cs_n),
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .kbd_clk(kclk), .kbd_dat(kdat), .sound_out()
    );

    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));
`endif

    spi_flash_model #(.SIZE(FL_SIZE), .DPD(1)) fl (
        .cs_n(s_cs_n[1]), .sck(s_sck), .mosi(s_mosi), .miso(fl_miso));

    // Firmware image in the flash
    reg [7:0] img [0:65535];
    integer   i, n;
    initial begin
        for (i = 0; i < 65536; i = i + 1) img[i] = 8'hxx;
        $readmemh("fw.hex", img);
        for (i = 0; i < 65536 && img[i] !== 8'hxx; i = i + 1) fl.mem[FW + i] = img[i];
    end

    // Keyboard: one byte with odd parity
    task ps2(input [7:0] b);
        integer k;
        reg [10:0] f;
        begin
            f = {1'b1, ~^b, b, 1'b0};
            for (k = 0; k < 11; k = k + 1) begin
                kdat = f[k]; #1000 kclk = 0; #2000 kclk = 1; #1000;
            end
            kdat = 1;
        end
    endtask

    reg [7:0] keys [0:4095];
`ifdef PRIMER20K
    reg [63:0] urep [0:4095];
    integer    nu;
    initial begin
        for (nu = 0; nu < 4096; nu = nu + 1) urep[nu] = 64'hx;
        $readmemh("usb.hex", urep);
        nu = 0;
        while (nu < 4096 && urep[nu] !== 64'hx) nu = nu + 1;
    end
`endif
    integer   fo, f, c, boot_max;
    initial begin
        for (i = 0; i < 4096; i = i + 1) keys[i] = 8'hxx;
        $readmemh("keys.hex", keys);
        n = 0;
        while (n < 4096 && keys[n] !== 8'hxx) n = n + 1;
        if (!$value$plusargs("boot=%d", boot_max))
            boot_max = 6000000;             // (+boot=N: another limit for the welcome text)
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        i = 0;
        while (soc.vga.ram_ch[80] !== "R" && i < boot_max) begin
            @(posedge clk);
            i = i + 1;
        end
        $display("welcome text after %0d cycles", i);
        if (i >= boot_max) begin
            $display("FAIL: the firmware does not boot (PC=%o)", soc.cpu.core.w_pc);
            for (f = 0; f < 3; f = f + 1) begin
                $write("row %0d: ", f);
                for (c = 0; c < 40; c = c + 1)
                    $write("%s", (soc.vga.ram_ch[f * 40 + c] >= 8'h20 &&
                                  soc.vga.ram_ch[f * 40 + c] < 8'h7F) ? soc.vga.ram_ch[f * 40 + c] : ".");
                $write("\n");
            end
        end
        repeat (ESPERA) @(posedge clk);
`ifdef PRIMER20K
        f = 0;
        while (!um.boot && f < 4000000) begin @(posedge clk); f = f + 1; end
        if (!um.boot) $display("FAIL: the USB keyboard is not enumerated");
        $display("USB keyboard enumerated (%0d)", um.enumerations);
        for (i = 0; i < nu; i = i + 1) begin
            while (!usb_quiet) @(posedge clk);
            repeat (PAUSA) @(posedge clk);
            um.push_report(urep[i]);
            @(posedge clk);
        end
        while (!usb_quiet) @(posedge clk);
        if (um.errors != 0) $display("FAIL: %0d errors in the USB keyboard model", um.errors);
`else
        for (i = 0; i < n; i = i + 1) begin
            ps2(keys[i]);
            repeat (PAUSA) @(posedge clk);
        end
`endif
        repeat (FIN) @(posedge clk);
        fo = $fopen("screen.txt", "w");
        for (f = 0; f < 30; f = f + 1)
            for (c = 0; c < 40; c = c + 1)
                $fwrite(fo, "%0d %0d %h %h\n", f, c, soc.vga.ram_ch[f * 40 + c],
                        soc.vga.ram_co[f * 40 + c]);
        $fclose(fo);
        $display("keys: %0d bytes; halted=%0d PC=%o", n, halted, soc.cpu.core.w_pc);
        if (fl.errors != 0) $display("FAIL: %0d errors in the flash model", fl.errors);
`ifdef TANG20K
        if (sdram.errors != 0)
            $display("FAIL: %0d errors in the SDRAM model", sdram.errors);
`elsif TANG9K
        if (die[0].psram.errors + die[1].psram.errors != 0)
            $display("FAIL: %0d errors in the PSRAM models", die[0].psram.errors + die[1].psram.errors);
`endif
        $finish;
    end
endmodule
