// tb_soc_sd.v - SoC generado con un SPI (sim/socs/sd.toml) y una tarjeta SD
//
// El programa en C (sim/tests_soc/sd.c) se precarga en la RAM de bloques
// (+ram_lo=, +ram_hi=); la ROM salta a él. La tarjeta es sim/tb/sdcard_model.v
// (HC: SDHC o SDSC). La consola se guarda en soc_output.txt.
`timescale 1ns/1ps

module tb_soc_sd;
    parameter HC      = 1;
    parameter CLK_HZ  = 1600;           // solo para la UART: con BAUD=100, 16 ciclos por bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 3000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;               // 100 MHz, el reloj de la descripción

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe;
    wire       s_sck, s_mosi, s_miso, s_cs_n;

    updp11_soc_sd #(.CLK_HZ(CLK_HZ), .BAUD(BAUD),
                    .ROM_LO("arranque_lo.hex"), .ROM_HI("arranque_hi.hex")) soc (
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

    // Salida de la consola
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
        $display("SOC: %0d ciclos, halted=%0d, R0=%0d", cyc, halted, soc.cpu.core.rf.regs[0]);
        if (!halted) $display("FAIL: no llega al HALT");
        // Lo escrito está en la tarjeta (bloques 5 y 6)
        bad = 0;
        for (i = 0; i < 512; i = i + 1) begin
            if (sd.mem[5 * 512 + i] !== ((i * 7 + 1) & 8'hFF)) bad = bad + 1;
            if (sd.mem[6 * 512 + i] !== ((255 - i) & 8'hFF)) bad = bad + 1;
        end
        if (bad != 0) $display("FAIL: %0d bytes mal en la tarjeta", bad);
        if (sd.errors != 0) $display("FAIL: %0d errores en el modelo de la tarjeta", sd.errors);
        $finish;
    end
endmodule
