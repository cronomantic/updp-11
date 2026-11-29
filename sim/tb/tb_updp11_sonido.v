// tb_updp11_sonido.v - Sonido: desde el pin mide el periodo de la onda (de un
// tramo apagado largo al siguiente) y la proporción de ciclos encendidos, que
// debe ser 1/2 x VOL/16; con varios FRQ y VOL, y relee los registros.
`timescale 1ns/1ps

module tb_updp11_sonido;
    reg clk = 0, rst = 1;
    always #20 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, snd;

    updp11_sonido dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall), .snd(snd)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task wr(input [2:1] a, input [1:0] s, input [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 1; adr = a; sel = s; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            cyc = 0;
        end
    endtask

    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 0; adr = a; sel = 2'b11;
            @(posedge clk) #1; stb = 0;
            while (!ack) @(posedge clk) #1;
            d = q; cyc = 0;
        end
    endtask

    // Mide en el pin: NP periodos completos tras el primer tramo apagado largo
    integer per, alto;
    task medir(input integer frq, input integer vol, input integer np);
        integer run, k, t0, t, hi, starts;
        begin
            // Sincroniza con el fin de un tramo apagado largo (la mitad baja de la onda)
            run = 0;
            begin : sincro
                forever begin
                    @(posedge clk);
                    if (snd && run > 20) disable sincro;
                    run = snd ? 0 : run + 1;
                end
            end
            t0 = $time; hi = 0; starts = 0; run = 0;
            while (starts < np) begin
                @(posedge clk);
                if (snd) begin
                    if (run > 20) starts = starts + 1;
                    run = 0;
                    if (starts < np) hi = hi + 1;
                end else
                    run = run + 1;
            end
            t = $time;                      // el flanco que empieza el periodo np+1
            per  = (t - t0) / 40 / np;
            alto = hi;
        end
    endtask

    reg [15:0] d;
    integer want;

    initial begin                       // por si algo se cuelga
        #20000000;
        $display("FAIL: tiempo agotado");
        $finish;
    end

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == 0, "FRQ tras el reset");
        rd(1, d); check(d == 0, "VOL tras el reset");
        repeat (3000) @(posedge clk);
        check(!snd, "VOL 0: en silencio");

        wr(0, 2'b11, 16'd99);               // periodo 16 x 100 = 1.600 ciclos
        wr(1, 2'b01, 16'd15);
        rd(0, d); check(d == 16'd99, "FRQ se lee");
        rd(1, d); check(d == 16'd15, "VOL se lee");
        medir(99, 15, 4);
        check(per == 1600, "periodo con FRQ = 99");
        want = 4 * 1600 * 15 / 32;
        check(alto >= want - 8 && alto <= want + 8, "proporción encendida con VOL = 15");
        if (per != 1600) $display("  periodo %0d", per);

        wr(1, 2'b01, 16'd4);
        medir(99, 4, 4);
        want = 4 * 1600 * 4 / 32;
        check(alto >= want - 8 && alto <= want + 8, "proporción encendida con VOL = 4");
        if (!(alto >= want - 8 && alto <= want + 8)) $display("  alto %0d, esperado %0d", alto, want);

        wr(0, 2'b01, 16'd49);               // byte bajo: periodo 800
        medir(49, 4, 4);
        check(per == 800, "periodo con FRQ = 49");
        wr(0, 2'b10, 16'h0100);             // byte alto: FRQ = 256 + 49 = 305
        rd(0, d); check(d == 16'd305, "FRQ por bytes");
        medir(305, 4, 2);
        check(per == 16 * 306, "periodo con FRQ = 305");

        wr(1, 2'b01, 16'd0);
        repeat (6000) @(posedge clk);
        check(!snd, "VOL 0 vuelve al silencio");
        rd(2, d); check(d == 0, "+4 se lee 0");

        check(err == 0 && stall == 0, "err y stall a 0");
        if (errors == 0) $display("PASS: sonido");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
