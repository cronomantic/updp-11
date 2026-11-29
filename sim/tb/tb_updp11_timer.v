// tb_updp11_timer.v - Temporizador: periodos con cada prescaler, repetición,
// parada, onda de salida, DONE/OVF, interrupción y escrituras de byte
`timescale 1ns/1ps

module tb_updp11_timer;
    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq, tout;
    reg         irq_ack = 0;

    updp11_timer dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack), .tout(tout)
    );

    localparam [15:0] RUN = 16'o1, REP = 16'o2, OUT = 16'o40, IE = 16'o100,
                      DONE = 16'o200, OVF = 16'o100000;

    integer errors = 0;
    integer cyc_n = 0;
    always @(posedge clk) cyc_n <= cyc_n + 1;

    // Fines de cuenta y su ciclo
    integer nev = 0, t_last = 0, t_prev = 0;
    always @(posedge clk)
        if (!rst && dut.ev) begin
            nev = nev + 1; t_prev = t_last; t_last = cyc_n;
        end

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

    task expect(input [2:1] a, input [15:0] m, input [15:0] v, input [255:0] what);
        reg [15:0] d;
        begin
            rd(a, d);
            if ((d & m) !== v) begin
                errors = errors + 1;
                $display("ERROR: %0s: +%0d = %o (%h), esperado %o (%h) con máscara %o",
                         what, a * 2, d, d, v, v, m);
            end
        end
    endtask

    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    // Periodo con repetición: CSB = n, prescaler p (0..3); mide entre fines de cuenta
    task period(input [15:0] n, input [1:0] p);
        integer f, e0, want;
        begin
            f = (p == 0) ? 1 : (p == 1) ? 8 : (p == 2) ? 64 : 1024;
            want = f * ((n == 0) ? 65536 : n);
            wr(0, 2'b11, 16'd0);
            wr(1, 2'b11, n);
            e0 = nev;
            wr(0, 2'b01, RUN | REP | (p << 2));
            wait (nev == e0 + 3);
            if (t_last - t_prev != want) begin
                errors = errors + 1;
                $display("ERROR: periodo CSB=%0d prescaler %0d: %0d ciclos, esperado %0d",
                         n, f, t_last - t_prev, want);
            end
            wr(0, 2'b11, 16'd0);
        end
    endtask

    reg [15:0] d, d2;
    integer t0, e1;

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        expect(0, 16'hFFFF, 16'd0, "CSR tras el reset");
        expect(1, 16'hFFFF, 16'd0, "CSB tras el reset");
        expect(2, 16'hFFFF, 16'd0, "CTR tras el reset");
        expect(3, 16'hFFFF, 16'd0, "+6 se lee 0");

        // CSB: lectura, bytes y carga de la cuenta
        wr(1, 2'b11, 16'o123456);
        expect(1, 16'hFFFF, 16'o123456, "CSB");
        expect(2, 16'hFFFF, 16'o123456, "escribir CSB carga CTR");
        wr(1, 2'b10, 16'hAB00);
        expect(1, 16'hFFFF, 16'hAB2E, "CSB byte alto");
        wr(2, 2'b11, 16'h0000);
        expect(2, 16'hFFFF, 16'hAB2E, "CTR no se escribe");

        // Periodos
        period(16'd1, 2'd0);
        period(16'd5, 2'd0);
        period(16'd3, 2'd1);
        period(16'd2, 2'd2);
        period(16'd2, 2'd3);
        period(16'd0, 2'd0);                // 65536

        // Sin repetición: un fin de cuenta, RUN a 0, cuenta a 0
        wr(0, 2'b11, 16'd0);
        wr(1, 2'b11, 16'd10);
        e1 = nev;
        wr(0, 2'b01, RUN);
        t0 = cyc_n;
        repeat (40) @(posedge clk);
        check(nev == e1 + 1, "sin REP: un solo fin de cuenta");
        expect(0, RUN | DONE, DONE, "sin REP: para con DONE");
        expect(2, 16'hFFFF, 16'd0, "sin REP: cuenta a 0");
        // Volver a arrancar recarga desde CSB (sin borrar DONE)
        wr(0, 2'b01, RUN | DONE);
        rd(2, d);
        check(d <= 16'd10 && d >= 16'd8, "rearranque recarga CTR");
        repeat (20) @(posedge clk);
        // Segundo fin con DONE todavía a 1: OVF
        expect(0, OVF | DONE, OVF | DONE, "OVF con DONE sin borrar");
        wr(0, 2'b01, 16'd0);                // borra DONE (byte bajo), OVF sigue
        expect(0, OVF | DONE, OVF, "DONE borrado, OVF sigue");
        wr(0, 2'b10, 16'd0);                // byte alto: borra OVF
        expect(0, OVF | DONE, 16'd0, "OVF borrado");

        // Onda: OUT cambia en cada fin de cuenta; se puede fijar
        wr(0, 2'b01, OUT);
        check(tout == 1, "OUT escrito a 1");
        wr(1, 2'b11, 16'd4);
        wr(0, 2'b01, OUT | RUN);
        repeat (8) @(posedge clk);
        check(tout == 0, "OUT cambia al terminar");
        expect(0, OUT, 16'd0, "OUT se lee");
        wr(0, 2'b11, 16'd0);

        // Interrupción
        wr(1, 2'b11, 16'd6);
        wr(0, 2'b01, RUN | REP | IE);
        wait (irq);
        expect(0, DONE | IE, DONE | IE, "DONE con IE");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1;
        check(!irq, "el ack retira la petición");
        wr(0, 2'b01, RUN | REP | IE);       // borra DONE
        wait (irq);
        check(1, "");
        wr(0, 2'b01, RUN | REP | IE);       // borrar DONE retira la petición
        @(posedge clk) #1;
        check(!irq || dut.done, "borrar DONE retira la petición");
        wr(0, 2'b11, 16'd0);
        @(posedge clk) #1;
        check(!irq, "parar sin IE retira la petición");
        // IE con DONE ya a 1: pide
        wr(1, 2'b11, 16'd3);
        wr(0, 2'b01, RUN);
        repeat (10) @(posedge clk);
        check(!irq, "sin IE no pide");
        wr(0, 2'b01, DONE | IE);
        @(posedge clk) #1;
        check(irq, "IE con DONE a 1 pide");
        wr(0, 2'b11, 16'd0);

        // Fin de cuenta en el mismo ciclo que el ack: vuelve a pedir
        wr(1, 2'b11, 16'd20);
        wr(0, 2'b01, RUN | REP | IE);
        wait (irq);
        wait (dut.step && dut.ctr == 16'd2);   // el próximo paso es fin de cuenta
        @(posedge clk) #1 irq_ack = 1;
        @(posedge clk) #1 irq_ack = 0;
        check(irq, "fin de cuenta en el ciclo del ack vuelve a pedir");
        wr(0, 2'b11, 16'd0);

        check(err == 0 && stall == 0, "err y stall a 0");
        if (errors == 0) $display("PASS: temporizador");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
