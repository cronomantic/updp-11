// tb_updp11_spi.v - Maestro SPI contra un esclavo modelado aparte, en los
// cuatro modos (CPOL, CPHA), con el bit alto o el bajo primero y varios DIV.
// Comprueba los datos en los dos sentidos, el semiperiodo de SCK, el nivel en
// reposo, las líneas CS y la interrupción.
`timescale 1ns/1ps

module tb_updp11_spi;
    parameter NCS = 2;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    wire        sck, mosi;
    reg         miso = 1'bz;
    wire [NCS-1:0] cs_n;

    updp11_spi #(.NCS(NCS)) dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack),
        .sck(sck), .mosi(mosi), .miso(miso), .cs_n(cs_n)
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

    // ---- Esclavo SPI (modo de la prueba en m_cpol, m_cpha, m_lsb)
    reg        m_cpol = 0, m_cpha = 0, m_lsb = 0;
    reg [7:0]  s_tx, s_rx;              // byte a devolver, byte recibido
    integer    s_n = 0;                 // bits recibidos
    integer    s_bit = 0;               // bits puestos
    wire       sel0 = !cs_n[0];

    function lead(input prev, input now);   // flanco que sale del reposo
        lead = (prev == m_cpol) && (now != m_cpol);
    endfunction

    task s_put;                         // poner el bit siguiente en MISO
        begin
            if (s_bit < 8) miso = m_lsb ? s_tx[s_bit] : s_tx[7 - s_bit];
            s_bit = s_bit + 1;
        end
    endtask

    reg sck_p = 0;
    initial begin
        forever begin
            @(sck or cs_n[0]);
            if (!sel0) begin
                miso = 1'bz; sck_p = sck;
            end else if (sck !== sck_p) begin
                // flanco de SCK
                if (lead(sck_p, sck) ^ m_cpha) begin       // muestrear
                    if (m_lsb) s_rx = {mosi, s_rx[7:1]};
                    else       s_rx = {s_rx[6:0], mosi};
                    s_n = s_n + 1;
                end else                                    // poner el siguiente
                    s_put;
                sck_p = sck;
            end
        end
    end

    // Semiperiodo de SCK durante una transferencia
    integer t_edge = 0, cyc_n = 0, half_bad = 0, want_half = 0;
    always @(posedge clk) cyc_n <= cyc_n + 1;
    reg sck_q = 0;
    always @(posedge clk) begin
        sck_q <= sck;
        if (sck != sck_q) begin
            if (t_edge != 0 && cyc_n - t_edge != want_half && !dut.done && dut.ec != 4'd1)
                half_bad = half_bad + 1;
            t_edge = cyc_n;
        end
    end

    // Una transferencia: master envía mt, el esclavo devuelve st
    task xfer(input [7:0] mt, input [7:0] st);
        reg [15:0] d;
        begin
            // Esclavo: byte nuevo; con CPHA = 0 el primer bit va antes del
            // primer flanco (tras bajar CS o tras el último flanco del byte anterior)
            s_tx = st; s_n = 0; s_bit = 0; s_rx = 0;
            if (!m_cpha) s_put;
            wr(1, 2'b01, {8'd0, mt});
            rd(0, d);
            while (!d[7]) rd(0, d);
            rd(1, d);
            if (d[7:0] !== st || s_rx !== mt || s_n != 8) begin
                errors = errors + 1;
                $display("ERROR: modo %0d%0d lsb=%0d div=%0d: maestro envió %h y recibió %h; esclavo recibió %h (%0d bits) y envió %h",
                         m_cpol, m_cpha, m_lsb, dut.div, mt, d[7:0], s_rx, s_n, st);
            end
            check(sck == m_cpol, "SCK vuelve al reposo");
        end
    endtask

    integer mo, l, dv, i;
    reg [15:0] d;

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == 16'o000200, "CSR tras el reset: DONE");
        rd(2, d); check(d == 16'h00FF, "DIV tras el reset");
        check(cs_n == {NCS{1'b1}}, "CS inactivas tras el reset");

        // CS: bits 11:8, solo NCS
        wr(0, 2'b10, 16'h0F00);
        rd(0, d);
        check(d[11:8] == ((1 << NCS) - 1) && cs_n == 0, "CS activas");
        wr(0, 2'b10, 16'h0000);
        check(cs_n == {NCS{1'b1}}, "CS inactivas");

        for (mo = 0; mo < 4; mo = mo + 1)
            for (l = 0; l < 2; l = l + 1)
                for (dv = 0; dv < 3; dv = dv + 1) begin
                    m_cpol = mo[1]; m_cpha = mo[0]; m_lsb = l;
                    want_half = (dv == 0 ? 0 : dv == 1 ? 1 : 4) + 1;
                    wr(2, 2'b01, dv == 0 ? 16'd0 : dv == 1 ? 16'd1 : 16'd4);
                    wr(0, 2'b01, {13'd0, m_lsb, m_cpol, m_cpha});
                    check(sck == m_cpol, "SCK en reposo según CPOL");
                    wr(0, 2'b10, 16'h0100);           // CS0
                    for (i = 0; i < 6; i = i + 1)
                        xfer($random, $random);
                    xfer(8'h00, 8'hFF);
                    xfer(8'hFF, 8'h00);
                    wr(0, 2'b10, 16'h0000);
                end
        check(half_bad == 0, "semiperiodo de SCK = DIV + 1 ciclos");

        // DATA con DONE a 0 se ignora
        wr(2, 2'b01, 16'd20);
        wr(0, 2'b11, 16'h0100);
        m_cpol = 0; m_cpha = 0; m_lsb = 0;
        s_tx = 8'h5A; s_n = 0; s_bit = 0; s_rx = 0; s_put;
        wr(1, 2'b01, 16'h00C3);
        wr(1, 2'b01, 16'h0011);             // ignorada
        rd(0, d); while (!d[7]) rd(0, d);
        rd(1, d);
        check(d[7:0] == 8'h5A && s_rx == 8'hC3 && s_n == 8, "DATA durante una transferencia se ignora");

        // Interrupción
        wr(0, 2'b01, 16'o000100);           // IE con DONE a 1: pide
        @(posedge clk) #1;
        check(irq, "IE con DONE a 1 pide");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1;
        check(!irq, "el ack retira la petición");
        wr(1, 2'b01, 16'h0042);
        check(!irq, "durante la transferencia no pide");
        wait (irq);
        check(dut.done, "pide al terminar");
        wr(1, 2'b01, 16'h0042);
        @(posedge clk) #1;
        check(!irq, "empezar otra transferencia retira la petición");
        wait (dut.done);
        wr(0, 2'b01, 16'o000000);
        @(posedge clk) #1;
        check(!irq, "quitar IE retira la petición");
        wr(0, 2'b10, 16'h0000);

        check(err == 0 && stall == 0, "err y stall a 0");
        if (errors == 0) $display("PASS: SPI NCS=%0d", NCS);
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
