// tb_updp11_ps2.v - Receptor PS/2 contra un teclado modelado: bytes buenos, error
// de paridad, de parada, dato perdido (OVERRUN), trama cortada a medias (plazo),
// rebotes en el reloj e interrupción.
`timescale 1ns/1ps

module tb_updp11_ps2;
    localparam CLK_HZ = 31250000;
    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    reg         kclk = 1, kdat = 1;

    updp11_ps2 #(.CLK_HZ(CLK_HZ)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack), .ps2_clk(kclk), .ps2_dat(kdat)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 0; adr = a; sel = 2'b11;
            @(posedge clk) #1; stb = 0;
            while (!ack) @(posedge clk) #1;
            d = q; cyc = 0;
        end
    endtask

    task wr(input [2:1] a, input [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 1; adr = a; sel = 2'b01; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            cyc = 0;
        end
    endtask

    // Teclado: un bit cada 60 us (reloj de ~16,7 kHz), el dato cambia con el reloj a 1
    localparam HALF = 30000;
    task bit_out(input b, input glitch);
        begin
            kdat = b;
            #(HALF / 2);
            kclk = 0;
            if (glitch) begin           // rebote corto (100 ns) con el reloj a 0
                #(HALF / 3) kclk = 1; #100 kclk = 0;
            end
            #(HALF);
            kclk = 1;
            #(HALF / 2);
        end
    endtask

    // Trama: inicio, 8 bits, paridad (impar si par_ok), parada; nbits < 11 la corta
    task frame(input [7:0] b, input par_ok, input stop, input integer nbits, input glitch);
        integer k;
        reg [10:0] f;
        begin
            f = {stop, (~^b) ^ !par_ok, b, 1'b0};
            for (k = 0; k < nbits; k = k + 1)
                bit_out(f[k], glitch && k == 4);
            kdat = 1;
            #(HALF * 2);
        end
    endtask

    reg [15:0] d;

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == 0, "CSR tras el reset");
        frame(8'h1C, 1, 1, 11, 0);
        rd(0, d); check(d == 16'o000200, "DONE tras un byte");
        rd(1, d); check(d == 16'h001C, "el byte 1C");
        rd(0, d); check(d == 0, "leer BUF borra DONE");

        frame(8'hF0, 1, 1, 11, 1);                      // con un rebote en el reloj
        rd(1, d); check(d == 16'h00F0, "F0 con un rebote en el reloj");

        frame(8'h5A, 0, 1, 11, 0);                      // paridad mal
        rd(1, d); check(d == 16'hA05A, "FRAMING por la paridad");
        frame(8'h33, 1, 0, 11, 0);                      // parada a 0
        rd(1, d); check(d[15] && d[13] && d[7:0] == 8'h33, "FRAMING por la parada");

        frame(8'h11, 1, 1, 11, 0);                      // dos sin leer: OVERRUN
        frame(8'h22, 1, 1, 11, 0);
        rd(1, d); check(d == 16'hC022, "OVERRUN y el último byte");

        frame(8'h77, 1, 1, 5, 0);                       // trama cortada a medias
        #300000;                                        // más que el plazo de 200 us
        frame(8'h45, 1, 1, 11, 0);
        rd(1, d); check(d == 16'h0045, "trama a medias descartada por el plazo");

        // Interrupción
        wr(0, 16'o000100);
        check(!irq, "IE sin DONE no pide");
        frame(8'h29, 1, 1, 11, 0);
        @(posedge clk) #1; check(irq, "un byte con IE pide");
        rd(1, d); @(posedge clk) #1;
        check(!irq, "leer BUF retira la petición");
        wr(0, 16'o000000);
        frame(8'h2A, 1, 1, 11, 0);
        check(!irq, "sin IE no pide");
        wr(0, 16'o000100);
        @(posedge clk) #1; check(irq, "IE con DONE a 1 pide");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "el ack retira la petición");
        rd(1, d); check(d == 16'h002A, "el byte 2A");

        check(err == 0 && stall == 0, "err y stall a 0");
        if (errors == 0) $display("PASS: PS/2");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
