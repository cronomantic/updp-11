// tb_updp11_vga.v - Pantalla de texto VGA: escribe la pantalla por el bus (palabras
// y bytes), la relee, prueba CSR, FRM e interrupción, y vuelca la salida VGA de
// dos cuadros (vga_muestras.txt) con el contenido esperado (vga_pantalla.txt)
// para sim/vga_check.py, que reconstruye la imagen desde las sincronías y la
// compara píxel a píxel.
`timescale 1ns/1ps

module tb_updp11_vga;
    reg clk = 0, rst = 1;
    always #20 clk = ~clk;              // 25 MHz: sistema y píxel

    reg         cyc = 0, sstb = 0, rstb = 0, we = 0;
    reg  [11:1] adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] sq, rq;
    wire        sack, rack, irq;
    reg         irq_ack = 0;
    wire [1:0]  r, g, b;
    wire        hs, vs;

    updp11_vga #(.FONT("fuente.hex")) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .scr_stb(sstb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .scr_dat_o(sq), .scr_ack(sack), .reg_stb(rstb), .reg_dat_o(rq), .reg_ack(rack),
        .irq(irq), .irq_ack(irq_ack),
        .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task bus(input scr, input w, input [11:1] a, input [1:0] s, input [15:0] d, output [15:0] q);
        begin
            @(posedge clk) #1; cyc = 1; sstb = scr; rstb = !scr; we = w; adr = a; sel = s; dat = d;
            @(posedge clk) #1; sstb = 0; rstb = 0; we = 0;
            while (!(scr ? sack : rack)) @(posedge clk) #1;
            q = scr ? sq : rq; cyc = 0;
        end
    endtask

    reg [15:0] mem [0:2047];
    reg [7:0]  pc, pk;                  // color y carácter del patrón
    reg [7:0]  um [0:511];              // caracteres de usuario
    reg [15:0] q;
    integer i, f, n, fr0;

    // Volcado de la salida: {hs, vs, r, g, b} por píxel
    reg dump = 0;
    integer fd;
    integer ndump = 0;
    always @(posedge clk)
        if (dump) begin
            $fwrite(fd, "%02x\n", {hs, vs, r, g, b});
            ndump = ndump + 1;
        end

    initial begin
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 0;

        // Pantalla: palabras con un patrón y después bytes sueltos
        for (i = 0; i < 2048; i = i + 1) begin
            pc = i * 13 + 7;
            pk = i * 7 + 3;
            mem[i] = {pc, pk};
            bus(1, 1, i, 2'b11, mem[i], q);
        end
        bus(1, 1, 11'd5, 2'b01, 16'h00C1, q); mem[5][7:0] = 8'hC1;     // solo el carácter
        bus(1, 1, 11'd6, 2'b10, 16'h1E00, q); mem[6][15:8] = 8'h1E;    // solo el color
        bus(1, 1, 11'd1199, 2'b11, 16'hF441, q); mem[1199] = 16'hF441;
        for (i = 0; i < 2048; i = i + 97) begin
            bus(1, 0, i, 2'b11, 0, q);
            check(q == mem[i], "relectura de la pantalla");
        end
        bus(1, 0, 11'd5, 2'b11, 0, q); check(q == mem[5], "byte bajo");
        bus(1, 0, 11'd6, 2'b11, 0, q); check(q == mem[6], "byte alto");
        f = $fopen("vga_pantalla.txt", "w");
        for (i = 0; i < 1200; i = i + 1) $fwrite(f, "%04x\n", mem[i]);
        $fclose(f);

        // Registros: VBL tras un cuadro; FRM cuenta
        bus(0, 0, 11'd1, 2'b11, 0, q); fr0 = q;
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q == 16'o000000 || q == 16'o000200, "CSR tras el reset");
        bus(0, 1, 11'd0, 2'b01, 16'd0, q);                     // borra VBL
        wait (dut.vbl);
        repeat (4) @(posedge clk);
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q == 16'o000200, "VBL tras el retrazo");
        bus(0, 0, 11'd1, 2'b11, 0, q); check(q != fr0, "FRM cuenta");
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 0, "+4 se lee 0");
        check(!irq, "sin IE no pide");
        bus(0, 1, 11'd0, 2'b01, 16'o000300, q);                // IE con VBL a 1: pide
        @(posedge clk) #1; check(irq, "IE con VBL a 1 pide");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "el ack retira la petición");
        bus(0, 1, 11'd0, 2'b01, 16'o000100, q);                // borra VBL
        wait (irq);
        check(dut.flag, "VBL pide con IE");
        bus(0, 1, 11'd0, 2'b01, 16'o000000, q);
        @(posedge clk) #1; check(!irq, "quitar IE retira la petición");

        // Caracteres de usuario: los 64 por UDAT (UADR avanza solo), relectura
        bus(0, 1, 11'd2, 2'b11, 16'd0, q);
        for (i = 0; i < 512; i = i + 1) begin
            um[i] = i * 37 + 5;
            bus(0, 1, 11'd3, 2'b01, {8'd0, um[i]}, q);
        end
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 16'd0, "UADR da la vuelta (9 bits)");
        for (i = 0; i < 512; i = i + 1) begin
            bus(0, 0, 11'd3, 2'b11, 0, q);
            if (q !== {8'd0, um[i]}) begin
                errors = errors + 1;
                if (errors < 5) $display("ERROR: UDAT %0d = %h, esperado %h", i, q, um[i]);
            end
        end
        bus(0, 1, 11'd2, 2'b11, 16'd26, q);             // carácter 3 (C3), fila 2
        bus(0, 0, 11'd3, 2'b11, 0, q); check(q == {8'd0, um[26]}, "UDAT en UADR = 26");
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 16'd27, "UADR avanza al leer UDAT");
        bus(0, 1, 11'd0, 2'b01, 16'o000001, q);         // UCH: C0-FF de la RAM
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q[0], "UCH se lee");
        f = $fopen("vga_usuario.txt", "w");
        for (i = 0; i < 512; i = i + 1) $fwrite(f, "%02x\n", um[i]);
        $fclose(f);

        // Dos cuadros de la salida VGA, desde el principio de uno
        fd = $fopen("vga_muestras.txt", "w");
        // Mientras, la CPU lee la pantalla sin parar (comparte la puerta de lectura)
        wait (dut.hc == 0 && dut.vc == 0);
        @(negedge clk) dump = 1;
        while (ndump < 2 * 800 * 525 + 800) begin      // y una línea más (la tubería)
            i = {$random} % 1200;
            bus(1, 0, i, 2'b11, 0, q);
            if (q !== mem[i]) begin
                errors = errors + 1;
                if (errors < 5) $display("ERROR: lectura de la pantalla con la VGA en marcha");
            end
        end
        @(negedge clk) dump = 0;
        $fclose(fd);

        if (errors == 0) $display("PASS: bus y registros de la VGA");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
