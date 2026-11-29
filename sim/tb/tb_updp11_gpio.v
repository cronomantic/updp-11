// tb_updp11_gpio.v - Puerto GPIO: registros, direcciones, escrituras de byte,
// detección de cambios e interrupción (con W = 8 y W = 16)
`timescale 1ns/1ps

module tb_updp11_gpio;
    parameter W = 8;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    reg  [W-1:0] pins = 0;
    wire [W-1:0] o, oe;

    updp11_gpio #(.W(W)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack),
        .gpio_i(pins), .gpio_o(o), .gpio_oe(oe)
    );

    integer errors = 0;
    localparam [15:0] M = (W == 16) ? 16'hFFFF : ((16'd1 << W) - 16'd1);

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

    task expect(input [2:1] a, input [15:0] v, input [255:0] what);
        reg [15:0] d;
        begin
            rd(a, d);
            if (d !== v) begin
                errors = errors + 1;
                $display("ERROR: %0s: +%0d = %o (%h), esperado %o (%h)", what, a * 2, d, d, v, v);
            end
        end
    endtask

    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task settle; repeat (5) @(posedge clk); endtask

    initial begin
        pins = {W{1'b1}};                   // botones con pull-up
        repeat (6) @(posedge clk);
        @(negedge clk) rst = 0;
        settle;

        // Tras el reset: todo entrada, salidas a 0, sin cambios
        expect(0, 16'o000000, "CSR tras el reset (sin CHG por el estado inicial)");
        expect(1, 16'h0000, "DIR tras el reset");
        expect(2, 16'h0000, "OUT tras el reset");
        expect(3, M, "IN = pines");
        check(oe == 0 && o == 0, "pines tras el reset");

        // DIR y OUT, con escrituras de byte
        wr(1, 2'b11, 16'hA5C3);
        expect(1, 16'hA5C3 & M, "DIR palabra");
        wr(1, 2'b01, 16'hFF0F);
        expect(1, 16'hA50F & M, "DIR byte bajo");
        wr(2, 2'b10, 16'h5AFF);
        expect(2, 16'h5A00 & M, "OUT byte alto");
        wr(2, 2'b11, 16'h1234);
        expect(2, 16'h1234 & M, "OUT palabra");
        check(o == (16'h1234 & M) && oe == (16'hA50F & M), "pines de salida");
        wr(3, 2'b11, 16'h0000);             // IN: solo lectura
        expect(3, M, "IN no se escribe");

        // Cambio en una salida: no cuenta
        wr(1, 2'b11, 16'h0001);             // bit 0 salida
        pins[0] = 0; settle;
        expect(0, 16'o000000, "cambio en un bit de salida");
        expect(3, M & ~16'h1, "IN ve el pin de salida");

        // Cambio en una entrada: CHG; sin IE no hay petición
        pins[1] = 0; settle;
        expect(0, 16'o000200, "CHG tras un cambio");
        check(!irq, "sin IE no pide");
        // Poner IE con CHG a 1: pide (regla de DEC)
        wr(0, 2'b01, 16'o000300);
        settle;
        check(irq, "IE con CHG a 1 pide");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        settle;
        check(!irq, "el ack retira la petición");
        // Borrar CHG (escribir 0 en el bit 7, IE sigue)
        wr(0, 2'b01, 16'o000100);
        expect(0, 16'o000100, "CHG borrado, IE sigue");
        // Nuevo cambio con IE: pide
        pins[W-1] = 0; settle;
        check(irq, "cambio con IE pide");
        expect(0, 16'o000300, "CHG con IE");
        // Borrar CHG retira la petición
        wr(0, 2'b01, 16'o000100);
        settle;
        check(!irq, "borrar CHG retira la petición");
        // Quitar IE retira la petición
        pins[W-1] = 1; settle;
        check(irq, "otro cambio pide");
        wr(0, 2'b01, 16'o000200);
        settle;
        check(!irq, "quitar IE retira la petición");
        expect(0, 16'o000200, "CHG sigue sin IE");

        // Cambio en el mismo ciclo que el ack: vuelve a pedir
        wr(0, 2'b01, 16'o000100);
        pins[1] = 1; settle;
        check(irq, "cambio pide (antes de la carrera)");
        // Con la petición pendiente, otro cambio que se detecta (3 flancos
        // después de cambiar el pin) en el mismo ciclo del ack
        @(posedge clk) #1 pins[1] = 0;
        repeat (2) @(posedge clk); #1 irq_ack = 1;
        @(posedge clk) #1 irq_ack = 0;
        settle;
        check(irq, "cambio en el ciclo del ack vuelve a pedir");

        check(err == 0 && stall == 0, "err y stall a 0");

        if (errors == 0) $display("PASS: GPIO W=%0d", W);
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
