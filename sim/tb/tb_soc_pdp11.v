// tb_soc_pdp11.v - Simulación del SoC perfil PDP-11 con un terminal serie
//
// El "terminal" decodifica la salida serie del SoC y la guarda en
// soc_output.txt. Lee las órdenes de soc_input.txt; para cada línea espera el
// prompt del monitor ("@ "), teclea la línea carácter a carácter esperando el
// eco de cada uno, y la termina con CR. Al acabar espera el último prompt.
// La comprobación la hace soc_check.py.
`timescale 1ns/1ps

module tb_soc_pdp11;
    parameter CLK_HZ  = 1600;           // con BAUD=100: 16 ciclos por bit
    parameter BAUD    = 100;
    parameter LINE_HZ = 1;              // un tic cada 1600 ciclos
    parameter MAX_CYC = 3000000;
    parameter HAS_SRAM = 0;             // 1: RAM en el modelo de la 23AA02M, con caché
    parameter CACHE_KB = 8;             // tamaño de la caché (con HAS_SRAM)
    localparam DIV = CLK_HZ / BAUD;
    localparam HP  = HAS_SRAM ? 16 : 5; // medio periodo (con SRAM, 31,25 MHz: SCK a 15,6 MHz)

    reg clk = 0, rst = 1;
    always #(HP) clk = ~clk;

    reg  rxd = 1;                       // hacia el SoC
    wire       cs_n, sck;               // SRAM serie
    wire [3:0] sio_o, sio_oe, sio;
    wire txd, halted, waiting, bus_init;

    updp11_soc_pdp11 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .LINE_HZ(LINE_HZ),
                   .HAS_SRAM(HAS_SRAM), .CACHE_KB(CACHE_KB), .SQI_INIT(50)) soc (
        .clk(clk), .rst(rst), .uart_rxd(rxd), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    // Programa precargado en la RAM de bloques (+ram_lo=, +ram_hi=; sin SRAM)
    generate if (!HAS_SRAM) begin : g_preload
        reg [1023:0] f;
        initial begin
            #1;
            if ($value$plusargs("ram_lo=%s", f)) $readmemh(f, soc.g_ram.ram.lo);
            if ($value$plusargs("ram_hi=%s", f)) $readmemh(f, soc.g_ram.ram.hi);
        end
    end endgenerate

    // SRAM serie (con HAS_SRAM)
    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    wire [31:0] sram_err;
    generate if (HAS_SRAM) begin : g_sram
        sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));
        assign sram_err = sram.errors;
    end else begin : g_nosram
        assign sram_err = 0;
    end endgenerate

    // Uso de la SRAM y errores del modelo
    integer n_rd = 0, n_wr = 0;
    task sram_report;
        begin
            $display("SRAM: %0d lecturas y %0d escrituras de línea", n_rd, n_wr);
            if (sram_err != 0) $display("FAIL: %0d errores en el modelo de la SRAM", sram_err);
            if (n_rd == 0) $display("FAIL: no se ha leído la SRAM");
        end
    endtask
    generate if (HAS_SRAM) begin : g_cnt
        always @(posedge clk)
            if (soc.g_sram.q_start) begin
                if (soc.g_sram.q_we) n_wr = n_wr + 1; else n_rd = n_rd + 1;
            end
    end endgenerate

    integer fo, fi, cyc = 0, r;
    always @(posedge clk) cyc = cyc + 1;

    // ---------------- Salida del SoC (decodificador serie)
    reg [7:0] rch, last1, last2;
    integer   nrx;                      // caracteres recibidos
    integer   k;
    initial begin
        nrx = 0; last1 = 0; last2 = 0;
        forever begin
            @(negedge txd);
            repeat (DIV + DIV / 2) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rch[k] = txd;
                repeat (DIV) @(posedge clk);
            end
            $fwrite(fo, "%c", rch);
            last2 = last1; last1 = rch;
            nrx = nrx + 1;
        end
    end

    // ---------------- Entrada al SoC (teclado)
    task send(input [7:0] c);
        integer b;
        begin
            rxd = 0;
            repeat (DIV) @(posedge clk);
            for (b = 0; b < 8; b = b + 1) begin
                rxd = c[b];
                repeat (DIV) @(posedge clk);
            end
            rxd = 1;
            repeat (DIV) @(posedge clk);
        end
    endtask

    task wait_prompt;
        integer t;
        begin
            t = 0;
            while (!(last2 == "@" && last1 == " ") && t < 200000 && !halted) begin
                @(posedge clk); t = t + 1;
            end
            if (halted) repeat (20 * DIV) @(posedge clk);       // lo que quede por salir
            else if (t >= 200000) $display("AVISO: no llega el prompt");
            last1 = 0;
        end
    endtask

    // Espera a que llegue un carácter nuevo (el eco); avisa si no es c
    task wait_echo(input [7:0] c, input integer n0);
        integer t;
        begin
            t = 0;
            while (nrx == n0 && t < 40 * DIV * 10) begin
                @(posedge clk); t = t + 1;
            end
            if (nrx == n0) $display("AVISO: sin eco de %c", c);
            else if (rch != c) $display("AVISO: eco %c en lugar de %c", rch, c);
        end
    endtask

    reg [7:0] line [0:255];
    integer   n, i, ch;

    initial begin
        fo = $fopen("soc_output.txt", "w");
        fi = $fopen("soc_input.txt", "r");
        repeat (5) @(posedge clk);
        rst = 0;
        ch = $fgetc(fi);
        while (ch != -1) begin
            n = 0;
            while (ch != -1 && ch != 10) begin
                if (ch != 13) begin line[n] = ch; n = n + 1; end
                ch = $fgetc(fi);
            end
            if (ch == 10) ch = $fgetc(fi);
            wait_prompt;
            for (i = 0; i < n; i = i + 1) begin
                r = nrx;
                send(line[i]);
                wait_echo(line[i], r);
            end
            send(8'd13);
        end
        wait_prompt;
        repeat (20 * DIV) @(posedge clk);
        $fclose(fo);
        $display("SOC: %0d ciclos, halted=%0d", cyc, halted);
        if (HAS_SRAM) sram_report;
        $finish;
    end

    initial begin
        #(MAX_CYC * 2 * HP);
        $display("FAIL: tiempo agotado");
        $fclose(fo);
        $finish;
    end
endmodule
