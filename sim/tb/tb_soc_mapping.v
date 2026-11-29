// tb_soc_mapping.v - SoC generado con la SRAM serie y los registros de mapeo
// (sim/socs/mapping.toml). El programa de prueba (sim/tests_soc/mapping.s) va en la
// ROM; la RAM es el modelo de la 23AA02M (256 KB). La consola se guarda en
// soc_output.txt (la comprueba run.py).
`timescale 1ns/1ps

module tb_soc_mapping;
    parameter CLK_HZ  = 1600;           // solo para la UART: con BAUD=100, 16 ciclos por bit
    parameter BAUD    = 100;
    parameter MAX_CYC = 2000000;
    localparam DIV = CLK_HZ / BAUD;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;              // 31,25 MHz: SCK de la SRAM a 15,6 MHz

    wire       txd, halted, waiting, bus_init, dbg_active;
    wire       cs_n, sck;
    wire [3:0] sio_o, sio_oe, sio;

    updp11_soc_mapeo #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .SQI_INIT(50),
                       .ROM_LO("mapping_lo.hex"), .ROM_HI("mapping_hi.hex")) soc (
        .clk(clk), .rst(rst), .uart_rxd(1'b1), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));

    integer cyc = 0, n_hi = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        // Líneas traídas o escritas por encima de los 56 KB
        if (soc.g_sram.q_start && soc.g_sram.q_addr >= 18'o160000) n_hi = n_hi + 1;
    end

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

    integer f;
    reg [15:0] w;
    initial begin
        fo = $fopen("soc_output.txt", "w");
        repeat (5) @(posedge clk);
        @(negedge clk) rst = 0;
        wait (halted || cyc >= MAX_CYC);
        repeat (20 * DIV) @(posedge clk);
        $fclose(fo);
        $display("SOC: %0d ciclos, halted=%0d, R0=%0d, %0d accesos a la SRAM por encima de 56 KB",
                 cyc, halted, soc.cpu.core.rf.regs[0], n_hi);
        if (!halted)    $display("FAIL: no llega al HALT");
        if (n_hi < 20)  $display("FAIL: casi no se usa la SRAM por encima de 56 KB");
        if (sram.errors != 0) $display("FAIL: %0d errores en el modelo de la SRAM", sram.errors);
        $finish;
    end
endmodule
