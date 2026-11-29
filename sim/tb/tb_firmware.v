// tb_firmware.v - El firmware de la Xyloni en el SoC de la placa
//
// La ROM (sw/monitor/xyloni.s) arranca el firmware desde el modelo de flash
// (fw.hex en 0x200000); cuando la bienvenida está en la pantalla (la "C" de la
// fila 1) y ESPERA ciclos más, un teclado PS/2 modelado manda los
// bytes de teclas.hex (códigos de exploración; el bit lento de la placa, más
// rápido: 4 us por bit, PAUSA entre bytes). Al final vuelca la pantalla a
// pantalla.txt: una línea por celda, "fila columna carácter color" en hex.
// Lo comprueba sim/firmware_check.py.
`timescale 1ns/1ps

module tb_firmware;
    parameter CLK_HZ  = 25000000;       // el real: el teclado lo usa para su plazo
    parameter BAUD    = 115200;
    parameter ESPERA  = 20000;          // ciclos tras la bienvenida antes de teclear
    parameter PAUSA   = 6000;           // ciclos entre bytes del teclado
    parameter FIN     = 200000;         // ciclos tras la última tecla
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
        .teclado_clk(kclk), .teclado_dat(kdat), .sonido_out()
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

    // Imagen del firmware en la flash
    reg [7:0] img [0:65535];
    integer   i, n;
    initial begin
        for (i = 0; i < 65536; i = i + 1) img[i] = 8'hxx;
        $readmemh("fw.hex", img);
        for (i = 0; i < 65536 && img[i] !== 8'hxx; i = i + 1) fl.mem[FW + i] = img[i];
    end

    // Teclado: un byte con su paridad impar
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

    reg [7:0] teclas [0:4095];
    integer   fo, f, c;
    initial begin
        for (i = 0; i < 4096; i = i + 1) teclas[i] = 8'hxx;
        $readmemh("teclas.hex", teclas);
        n = 0;
        while (n < 4096 && teclas[n] !== 8'hxx) n = n + 1;
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        i = 0;
        while (soc.vga.ram_ch[40] !== "C" && i < 3000000) begin
            @(posedge clk);
            i = i + 1;
        end
        $display("bienvenida a los %0d ciclos", i);
        if (i >= 3000000) $display("FAIL: el firmware no arranca");
        repeat (ESPERA) @(posedge clk);
        for (i = 0; i < n; i = i + 1) begin
            ps2(teclas[i]);
            repeat (PAUSA) @(posedge clk);
        end
        repeat (FIN) @(posedge clk);
        fo = $fopen("pantalla.txt", "w");
        for (f = 0; f < 30; f = f + 1)
            for (c = 0; c < 40; c = c + 1)
                $fwrite(fo, "%0d %0d %h %h\n", f, c, soc.vga.ram_ch[f * 40 + c],
                        soc.vga.ram_co[f * 40 + c]);
        $fclose(fo);
        $display("teclas: %0d bytes; halted=%0d PC=%o", n, halted, soc.cpu.core.w_pc);
        if (fl.errors != 0) $display("FAIL: %0d errores en el modelo de la flash", fl.errors);
        $finish;
    end
endmodule
