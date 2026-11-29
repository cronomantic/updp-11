// tb_firmware.v - The Xyloni firmware on the board SoC
//
// The ROM (sw/monitor/xyloni.s) boots the firmware from the flash model
// (fw.hex at 0x200000); once BASIC is up (an "R" at row 2, column 0) and
// ESPERA (wait) more cycles have passed, a modelled PS/2 keyboard sends the
// bytes of keys.hex (scan codes; the board's slow bit, but faster: 4 us
// per bit, PAUSA (pause) cycles between bytes). At the end it dumps the
// screen to screen.txt: one line per cell, "row column char colour" in hex.
// Checked by sim/firmware_check.py.
`timescale 1ns/1ps

module tb_firmware;
    parameter CLK_HZ  = 25000000;       // the real one: the keyboard uses it for its timeout
    parameter BAUD    = 115200;
    parameter ESPERA  = 20000;          // cycles after the welcome text before typing
    parameter PAUSA   = 3000;           // cycles between keyboard bytes
    parameter FIN     = 200000;         // cycles after the last key
    localparam FW = 24'h200000;

    reg clk = 0, rst = 1;
    always #20 clk = ~clk;              // 25 MHz

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;
    wire       s_sck, s_mosi, fl_miso;
    wire [1:0] s_cs_n;
    wire [4:0] g_o, g_oe;
    reg        kclk = 1, kdat = 1;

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

    spi_flash_model #(.SIZE(4 * 1024 * 1024), .DPD(1)) fl (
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
    integer   fo, f, c;
    initial begin
        for (i = 0; i < 4096; i = i + 1) keys[i] = 8'hxx;
        $readmemh("keys.hex", keys);
        n = 0;
        while (n < 4096 && keys[n] !== 8'hxx) n = n + 1;
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        i = 0;
        while (soc.vga.ram_ch[80] !== "R" && i < 6000000) begin
            @(posedge clk);
            i = i + 1;
        end
        $display("welcome text after %0d cycles", i);
        if (i >= 6000000) $display("FAIL: the firmware does not boot");
        repeat (ESPERA) @(posedge clk);
        for (i = 0; i < n; i = i + 1) begin
            ps2(keys[i]);
            repeat (PAUSA) @(posedge clk);
        end
        repeat (FIN) @(posedge clk);
        fo = $fopen("screen.txt", "w");
        for (f = 0; f < 30; f = f + 1)
            for (c = 0; c < 40; c = c + 1)
                $fwrite(fo, "%0d %0d %h %h\n", f, c, soc.vga.ram_ch[f * 40 + c],
                        soc.vga.ram_co[f * 40 + c]);
        $fclose(fo);
        $display("keys: %0d bytes; halted=%0d PC=%o", n, halted, soc.cpu.core.w_pc);
        if (fl.errors != 0) $display("FAIL: %0d errors in the flash model", fl.errors);
        $finish;
    end
endmodule
