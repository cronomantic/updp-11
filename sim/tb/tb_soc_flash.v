// tb_soc_flash.v - Xyloni boot from the configuration flash
//
// The board SoC (socs/xyloni.toml) with the sw/monitor/xyloni.s ROM, the
// serial SRAM and an SPI flash (sim/tb/spi_flash_model.v) on SPI CS1, with
// MISO selected as in boards/xyloni/updp11_xyloni.v. Six boots, each after a
// reset and separated on the console (soc_output.txt) by "#n":
//   1  valid firmware at 0x200000 (fw.hex): copied and run (R0 = 1 at HALT)
//   2  erased flash: the monitor reports there is no firmware
//   3  firmware with one word changed: the monitor reports a bad checksum
//   4  valid firmware with BTN2 pressed: the monitor
//   5  as firmware, sw/flash/writer.s reading the JEDEC ID (fw_id.hex)
//   6  the writer programming 600 bytes at 0x280000 (fw_gr.hex): erases,
//      programs page by page and verifies; the next sector is left untouched
// Checked by sim/flash_check.py (the console) and by this bench (the rest).
`timescale 1ns/1ps

module tb_soc_flash;
    parameter CLK_HZ  = 1600;           // UART only: with BAUD=100, 16 cycles per bit
    parameter BAUD    = 100;
    localparam DIV = CLK_HZ / BAUD;
    localparam FW  = 24'h200000;

    reg clk = 0, rst = 1;
    always #20 clk = ~clk;              // 25 MHz

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;
    wire       s_sck, s_mosi, fl_miso;
    wire [1:0] s_cs_n;
    reg        btn2 = 0;
    wire [4:0] g_o, g_oe;

    updp11_soc_xyloni #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SQI_INIT(50),
                        .ROM_LO("rom_lo.hex"), .ROM_HI("rom_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio),
        .gpio0_i({btn2, 4'b0000}), .gpio0_o(g_o), .gpio0_oe(g_oe),
        .tim0_out(),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_cs_n(s_cs_n),
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),          // no card on CS0
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .kbd_clk(1'b1), .kbd_dat(1'b1), .sound_out()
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

    // Console output
    integer fo, k;
    reg [7:0] rch;
    initial begin
        forever begin
            @(negedge txd);
            repeat (DIV + DIV / 2) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rch[k] = txd;
                repeat (DIV) @(posedge clk);
            end
            $fwrite(fo, "%c", rch);
        end
    end

    // The firmware image (bytes), to put into the flash on each boot
    reg [7:0] img [0:16383];
    integer   n_img;

    task load_img(input [8*16-1:0] fname);
        integer i;
        begin
            for (i = 0; i < 16384; i = i + 1) img[i] = 8'hxx;
            $readmemh(fname, img);
            n_img = 0;
            while (n_img < 16384 && img[n_img] !== 8'hxx) n_img = n_img + 1;
        end
    endtask

    task put_fw;
        integer i;
        begin
            for (i = 0; i < 65536; i = i + 1) fl.mem[FW + i] = 8'hFF;
            for (i = 0; i < n_img; i = i + 1) fl.mem[FW + i] = img[i];
        end
    endtask

    task boot(input integer n, input integer cycles);
        begin
            $fwrite(fo, "\n#%0d\n", n);
            @(negedge clk) rst = 1;
            repeat (20) @(posedge clk);
            @(negedge clk) rst = 0;             // away from the edge: everyone sees it at once
            repeat (cycles) begin
                @(posedge clk);
                if (halted) disable boot;
            end
        end
    endtask

    integer i, r0, bad;
    initial begin
        fo = $fopen("soc_output.txt", "w");
        load_img("fw.hex");

        // 1: valid firmware
        put_fw;
        boot(1, 400000);
        repeat (20 * DIV) @(posedge clk);
        r0 = soc.cpu.core.rf.regs[0];
        $display("boot 1: halted=%0d R0=%0d, flash CS=%b", halted, r0, s_cs_n[1]);
        if (!halted || r0 != 1) $display("FAIL: the firmware does not finish correctly");
        if (s_cs_n[1] !== 1'b1) $display("FAIL: the flash is left selected");

        // 2: erased flash
        for (i = 0; i < 65536; i = i + 1) fl.mem[FW + i] = 8'hFF;
        boot(2, 60000);
        if (halted) $display("FAIL: boot 2 halts");

        // 3: one firmware word changed (after the 10-byte header)
        put_fw;
        fl.mem[FW + 12] = fl.mem[FW + 12] ^ 8'h01;
        boot(3, 60000);
        if (halted) $display("FAIL: boot 3 halts");

        // 4: BTN2 pressed
        put_fw;
        btn2 = 1;
        boot(4, 60000);
        if (halted) $display("FAIL: boot 4 halts");
        btn2 = 0;

        // 5: the writer reads the JEDEC ID
        load_img("fw_id.hex");
        put_fw;
        boot(5, 400000);
        $display("boot 5: halted=%0d R0=%0d ID=%h %h", halted, soc.cpu.core.rf.regs[0],
                 soc.cpu.core.rf.regs[1], soc.cpu.core.rf.regs[2]);
        if (!halted || soc.cpu.core.rf.regs[0] != 0 || soc.cpu.core.rf.regs[1] != 16'h00EF ||
            soc.cpu.core.rf.regs[2] != 16'h7018) $display("FAIL: JEDEC ID");

        // 6: the writer programs 600 bytes at 0x280000 (garbage before; the next
        // sector holds a pattern that must survive)
        load_img("fw_gr.hex");
        put_fw;
        for (i = 0; i < 4096; i = i + 1) begin
            fl.mem[24'h280000 + i] = i & 8'h0F;
            fl.mem[24'h281000 + i] = 8'h5A;
        end
        boot(6, 3000000);
        $display("boot 6: halted=%0d R0=%0d R1=%o", halted, soc.cpu.core.rf.regs[0],
                 soc.cpu.core.rf.regs[1]);
        if (!halted || soc.cpu.core.rf.regs[0] != 0) $display("FAIL: the writer does not finish correctly");
        bad = 0;
        for (i = 0; i < 4096; i = i + 1) begin
            if (fl.mem[24'h280000 + i] !== (i < 600 ? ((i * 7 + 3) & 8'hFF) : 8'hFF)) bad = bad + 1;
            if (fl.mem[24'h281000 + i] !== 8'h5A) bad = bad + 1;
        end
        if (bad != 0) $display("FAIL: %0d wrong bytes in the flash", bad);

        if (fl.errors != 0) $display("FAIL: %0d errors in the flash model", fl.errors);
        $fclose(fo);
        $display("done");
        $finish;
    end
endmodule
