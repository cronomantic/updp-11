// tb_soc_sd.v - Generated SoC with an SPI (sim/socs/sd.toml) and an SD card
//
// The C program (sim/tests_soc/sd.c) is preloaded into block RAM (+ram_lo=,
// +ram_hi=); the ROM jumps to it. The card is sim/tb/sdcard_model.v (HC: SDHC
// or SDSC). The console is saved to soc_output.txt.
`timescale 1ns/1ps

module tb_soc_sd;
    parameter HC      = 1;
    parameter CLK_HZ  = 1600;           // UART only: with BAUD=100, 16 cycles per bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 3000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;               // 100 MHz, the clock in the SoC description

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe;
    wire       s_sck, s_mosi, s_miso, s_cs_n;

    updp11_soc_sd #(.CLK_HZ(CLK_HZ), .BAUD(BAUD),
                    .ROM_LO("boot_lo.hex"), .ROM_HI("boot_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(4'b0000),
        .spi0_sck(s_sck), .spi0_mosi(s_mosi), .spi0_miso(s_miso), .spi0_cs_n(s_cs_n)
    );

    sdcard_model #(.HC(HC), .BLOCKS(64)) sd (.cs_n(s_cs_n), .sck(s_sck), .mosi(s_mosi),
                                            .miso(s_miso));

    reg [1023:0] f;
    initial begin
        #1;
        if ($value$plusargs("ram_lo=%s", f)) $readmemh(f, soc.g_ram.ram.lo);
        if ($value$plusargs("ram_hi=%s", f)) $readmemh(f, soc.g_ram.ram.hi);
    end

    integer cyc = 0;
    always @(posedge clk) cyc = cyc + 1;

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

    integer i, bad;
    initial begin
        fo = $fopen("soc_output.txt", "w");
        repeat (5) @(posedge clk);
        rst = 0;
        wait (halted || cyc >= MAX_CYC);
        repeat (40 * DIV) @(posedge clk);
        $fclose(fo);
        $display("SOC: %0d cycles, halted=%0d, R0=%0d", cyc, halted, soc.cpu.core.rf.regs[0]);
        if (!halted) $display("FAIL: does not reach HALT");
        // What was written is on the card (blocks 5 and 6)
        bad = 0;
        for (i = 0; i < 512; i = i + 1) begin
            if (sd.mem[5 * 512 + i] !== ((i * 7 + 1) & 8'hFF)) bad = bad + 1;
            if (sd.mem[6 * 512 + i] !== ((255 - i) & 8'hFF)) bad = bad + 1;
        end
        if (bad != 0) $display("FAIL: %0d wrong bytes on the card", bad);
        if (sd.errors != 0) $display("FAIL: %0d errors in the card model", sd.errors);
        $finish;
    end
endmodule
