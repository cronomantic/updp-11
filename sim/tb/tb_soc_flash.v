// tb_soc_flash.v - Arranque de la Xyloni desde la flash de configuración
//
// El SoC de la placa (socs/xyloni.toml) con la ROM sw/monitor/xyloni.s, la SRAM
// serie y una flash SPI (sim/tb/spi_flash_model.v) en el CS1 del SPI, con el MISO
// elegido como en boards/xyloni/updp11_xyloni.v. Cuatro arranques, cada uno tras
// un reset y separado en la consola (soc_output.txt) por "#n":
//   1  firmware válido en 0x200000 (fw.hex): lo copia y lo ejecuta (R0 = 1 al HALT)
//   2  flash borrada: el monitor dice que no hay firmware
//   3  firmware con una palabra cambiada: el monitor dice que la suma no cuadra
//   4  firmware válido y BTN2 pulsado: el monitor
//   5  como firmware, sw/flash/escritor.s pidiendo el JEDEC ID (fw_id.hex)
//   6  el escritor grabando 600 bytes en 0x280000 (fw_gr.hex): borra, graba por
//      páginas y verifica; el sector siguiente no se toca
// Lo comprueba sim/flash_check.py (la consola) y este banco (lo demás).
`timescale 1ns/1ps

module tb_soc_flash;
    parameter CLK_HZ  = 1600;           // solo para la UART: con BAUD=100, 16 ciclos por bit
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
        .spi0_miso(s_cs_n[1] ? 1'b1 : fl_miso),          // sin tarjeta en el CS0
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(), .vga_vs(),
        .teclado_clk(1'b1), .teclado_dat(1'b1), .sonido_out()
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

    // La imagen del firmware (bytes), para ponerla en la flash en cada arranque
    reg [7:0] img [0:16383];
    integer   n_img;

    task leer_img(input [8*16-1:0] fich);
        integer i;
        begin
            for (i = 0; i < 16384; i = i + 1) img[i] = 8'hxx;
            $readmemh(fich, img);
            n_img = 0;
            while (n_img < 16384 && img[n_img] !== 8'hxx) n_img = n_img + 1;
        end
    endtask

    task poner_fw;
        integer i;
        begin
            for (i = 0; i < 65536; i = i + 1) fl.mem[FW + i] = 8'hFF;
            for (i = 0; i < n_img; i = i + 1) fl.mem[FW + i] = img[i];
        end
    endtask

    task arranque(input integer n, input integer ciclos);
        begin
            $fwrite(fo, "\n#%0d\n", n);
            @(negedge clk) rst = 1;
            repeat (20) @(posedge clk);
            @(negedge clk) rst = 0;             // lejos del flanco: lo ven todos a la vez
            repeat (ciclos) begin
                @(posedge clk);
                if (halted) disable arranque;
            end
        end
    endtask

    integer i, r0, bad;
    initial begin
        fo = $fopen("soc_output.txt", "w");
        leer_img("fw.hex");

        // 1: firmware válido
        poner_fw;
        arranque(1, 400000);
        repeat (20 * DIV) @(posedge clk);
        r0 = soc.cpu.core.rf.regs[0];
        $display("arranque 1: halted=%0d R0=%0d, CS de la flash=%b", halted, r0, s_cs_n[1]);
        if (!halted || r0 != 1) $display("FAIL: el firmware no termina bien");
        if (s_cs_n[1] !== 1'b1) $display("FAIL: la flash queda seleccionada");

        // 2: flash borrada
        for (i = 0; i < 65536; i = i + 1) fl.mem[FW + i] = 8'hFF;
        arranque(2, 60000);
        if (halted) $display("FAIL: arranque 2 para");

        // 3: una palabra del firmware cambiada (tras la cabecera de 10 bytes)
        poner_fw;
        fl.mem[FW + 12] = fl.mem[FW + 12] ^ 8'h01;
        arranque(3, 60000);
        if (halted) $display("FAIL: arranque 3 para");

        // 4: BTN2 pulsado
        poner_fw;
        btn2 = 1;
        arranque(4, 60000);
        if (halted) $display("FAIL: arranque 4 para");
        btn2 = 0;

        // 5: el escritor lee el JEDEC ID
        leer_img("fw_id.hex");
        poner_fw;
        arranque(5, 400000);
        $display("arranque 5: halted=%0d R0=%0d ID=%h %h", halted, soc.cpu.core.rf.regs[0],
                 soc.cpu.core.rf.regs[1], soc.cpu.core.rf.regs[2]);
        if (!halted || soc.cpu.core.rf.regs[0] != 0 || soc.cpu.core.rf.regs[1] != 16'h00EF ||
            soc.cpu.core.rf.regs[2] != 16'h7018) $display("FAIL: JEDEC ID");

        // 6: el escritor graba 600 bytes en 0x180000 (antes, basura; el sector
        // siguiente con un dibujo que debe quedar)
        leer_img("fw_gr.hex");
        poner_fw;
        for (i = 0; i < 4096; i = i + 1) begin
            fl.mem[24'h280000 + i] = i & 8'h0F;
            fl.mem[24'h281000 + i] = 8'h5A;
        end
        arranque(6, 3000000);
        $display("arranque 6: halted=%0d R0=%0d R1=%o", halted, soc.cpu.core.rf.regs[0],
                 soc.cpu.core.rf.regs[1]);
        if (!halted || soc.cpu.core.rf.regs[0] != 0) $display("FAIL: el escritor no termina bien");
        bad = 0;
        for (i = 0; i < 4096; i = i + 1) begin
            if (fl.mem[24'h280000 + i] !== (i < 600 ? ((i * 7 + 3) & 8'hFF) : 8'hFF)) bad = bad + 1;
            if (fl.mem[24'h281000 + i] !== 8'h5A) bad = bad + 1;
        end
        if (bad != 0) $display("FAIL: %0d bytes mal en la flash", bad);

        if (fl.errors != 0) $display("FAIL: %0d errores en el modelo de la flash", fl.errors);
        $fclose(fo);
        $display("fin");
        $finish;
    end
endmodule
