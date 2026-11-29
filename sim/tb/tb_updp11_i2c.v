// tb_updp11_i2c.v - Maestro I²C contra un esclavo tipo EEPROM (dirección 50,
// puntero de un byte) modelado aparte, en un bus de colector abierto.
// Escritura de varios bytes, lectura con reinicio (START repetido), NACK de una
// dirección que no existe, número de START y STOP, tiempo de SCL a 1, el
// esclavo alargando el reloj (STRETCH) e interrupción.
`timescale 1ns/1ps

module tb_updp11_i2c;
    parameter STRETCH = 0;              // ns que el esclavo retiene SCL tras cada bit
    parameter DIV     = 3;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    wire        scl_oe, sda_oe;
    reg         s_scl_low = 0, s_sda_low = 0;
    wire        scl = !(scl_oe || s_scl_low);       // pull-up
    wire        sda = !(sda_oe || s_sda_low);

    updp11_i2c dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack),
        .scl_i(scl), .scl_oe(scl_oe), .sda_i(sda), .sda_oe(sda_oe)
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

    localparam [7:0] START = 8'o1, STOP = 8'o2, WRITE = 8'o4, READ = 8'o10, NAK = 8'o20,
                     RXNAK = 8'o40, IE = 8'o100, DONE = 8'o200;

    reg [15:0] csr;
    task cmd(input [7:0] c);
        begin
            wr(0, 2'b01, {8'd0, c});
            rd(0, csr);
            while (!csr[7]) rd(0, csr);
        end
    endtask

    task send(input [7:0] b, input [7:0] c);
        begin
            wr(1, 2'b01, {8'd0, b});
            cmd(WRITE | c);
        end
    endtask

    // ---- Esclavo: EEPROM de 256 bytes en la dirección 50
    reg  [7:0] mem [0:255];
    reg  [7:0] sh, ptr;
    reg        rw, first, m_nak;
    integer    st = 0, bitc = 0, nstart = 0, nstop = 0;
    localparam [6:0] ADDR = 7'h50;

    always @(negedge sda) if (scl === 1'b1) begin       // START
        // el flanco de bajada de SCL que cierra el START no es un bit
        st = 1; bitc = -1; s_sda_low = 0; nstart = nstart + 1;
    end
    always @(posedge sda) if (scl === 1'b1) begin       // STOP
        st = 0; s_sda_low = 0; nstop = nstop + 1;
    end
    always @(posedge scl) begin
        if ((st == 1 || st == 2) && bitc < 8) sh = {sh[6:0], sda};
        else if (st == 3 && bitc == 8) m_nak = sda;
    end
    always @(negedge scl) if (st != 0) begin
        bitc = bitc + 1;
        if (bitc == 8) begin                            // fase del ACK
            if (st == 1) begin
                if (sh[7:1] == ADDR) begin s_sda_low = 1; rw = sh[0]; first = 1; end
                else st = 0;                            // no es para mí: NACK
            end else if (st == 2) begin
                if (first) ptr = sh; else begin mem[ptr] = sh; ptr = ptr + 1; end
                first = 0;
                s_sda_low = 1;
            end else
                s_sda_low = 0;                          // suelta: ACK del maestro
        end else if (bitc == 9) begin
            bitc = 0;
            if (st == 1) st = rw ? 3 : 2;
            else if (st == 3 && m_nak) st = 0;
            if (st == 3) begin
                sh = mem[ptr]; ptr = ptr + 1;
                s_sda_low = !sh[7];
            end else
                s_sda_low = 0;
        end else if (st == 3)
            s_sda_low = !sh[7 - bitc];
        if (STRETCH > 0) begin
            s_scl_low = 1; #(STRETCH) s_scl_low = 0;
        end
    end

    // SCL a 1: al menos dos cuartos de periodo
    integer cyc_n = 0, t_hi = 0, short_hi = 0;
    always @(posedge clk) cyc_n <= cyc_n + 1;
    always @(posedge scl) t_hi = cyc_n;
    always @(negedge scl) if (cyc_n - t_hi < 2 * (DIV + 1) && t_hi != 0) short_hi = short_hi + 1;

    integer i, ns0, np0;
    reg [15:0] d;
    reg [7:0]  b;

    initial begin
        for (i = 0; i < 256; i = i + 1) mem[i] = 8'hEE;
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == {8'd0, DONE}, "CSR tras el reset");
        rd(2, d); check(d == 16'h00FF, "DIV tras el reset");
        check(scl && sda, "bus libre tras el reset");
        wr(2, 2'b01, DIV);

        // Escribir 5 bytes desde la dirección 20
        send(8'hA0, START);  check(!(csr & RXNAK), "ACK a la dirección");
        send(8'h20, 0);      check(!(csr & RXNAK), "ACK al puntero");
        for (i = 0; i < 5; i = i + 1) begin
            send(8'h31 + i * 8'h11, (i == 4) ? STOP : 8'd0);
            check(!(csr & RXNAK), "ACK a un dato");
        end
        check(scl && sda, "bus libre tras STOP");
        for (i = 0; i < 5; i = i + 1)
            check(mem[8'h20 + i] == 8'h31 + i * 8'h11, "dato escrito en la EEPROM");
        check(mem[8'h25] == 8'hEE && mem[8'h1F] == 8'hEE, "solo esos bytes");

        // Leer 5 bytes desde 20 (puntero y START repetido)
        for (i = 0; i < 5; i = i + 1) mem[8'h20 + i] = 8'h80 ^ (i * 8'h35);
        ns0 = nstart; np0 = nstop;
        send(8'hA0, START);
        send(8'h20, 0);
        send(8'hA1, START);  check(!(csr & RXNAK), "ACK a la dirección de lectura");
        for (i = 0; i < 5; i = i + 1) begin
            cmd((i == 4) ? (READ | NAK | STOP) : READ);
            rd(1, d);
            b = 8'h80 ^ (i * 8'h35);
            if (d[7:0] !== b) begin
                errors = errors + 1;
                $display("ERROR: leído %h en %h, esperado %h", d[7:0], 8'h20 + i, b);
            end
        end
        check(nstart == ns0 + 2 && nstop == np0 + 1, "un START, un reinicio y un STOP");
        check(scl && sda, "bus libre tras la lectura");

        // Dirección que no existe: NACK
        send(8'hB0, START | STOP);
        check((csr & RXNAK) != 0, "NACK de una dirección que no existe");
        send(8'hA0, START | STOP);
        check(!(csr & RXNAK), "RXNAK se actualiza en cada WRITE");

        // DATA con DONE a 0 no se escribe; solo START, y STOP solo
        wr(1, 2'b01, 16'h00A0);
        wr(0, 2'b01, {8'd0, START | WRITE});
        wr(1, 2'b01, 16'h0055);
        rd(0, csr); while (!csr[7]) rd(0, csr);
        rd(1, d); check(d[7:0] == 8'hA0, "DATA durante una orden no se escribe");
        cmd(STOP);
        check(scl && sda, "STOP solo");

        check(short_hi == 0, "SCL a 1 al menos dos cuartos de periodo");

        // Interrupción
        wr(0, 2'b01, {8'd0, IE});
        @(posedge clk) #1; check(irq, "IE con DONE a 1 pide");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "el ack retira la petición");
        wr(1, 2'b01, 16'h00A0);
        wr(0, 2'b01, {8'd0, IE | START | WRITE | STOP});
        @(posedge clk) #1; check(!irq, "durante la orden no pide");
        wait (irq);
        check(dut.done, "pide al terminar");
        wr(0, 2'b01, 16'd0);
        @(posedge clk) #1; check(!irq, "quitar IE retira la petición");

        check(err == 0 && stall == 0, "err y stall a 0");
        if (errors == 0) $display("PASS: I2C DIV=%0d STRETCH=%0d", DIV, STRETCH);
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
