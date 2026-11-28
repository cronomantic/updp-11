// tb_updp11_sqi.v - Controlador SQI contra el modelo de la 23AA02M
//
// Inicialización (RSTIO + EQIO), ráfagas de escritura y de lectura de 8
// palabras en direcciones aleatorias, con un espejo para comprobar; además
// comprueba en la memoria del modelo el orden de bytes (little-endian).
`timescale 1ns/1ps

module tb_updp11_sqi;
    parameter HALF = 1;
    parameter N    = 300;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;              // 31,25 MHz

    reg         start = 0, we = 0;
    reg  [17:0] addr = 0;
    reg  [15:0] wdata = 0;
    wire        ready, busy, wnext, rvalid, cs_n, sck;
    wire [15:0] rdata;
    wire [3:0]  sio_o, sio_oe;
    wire [3:0]  sio;

    updp11_sqi #(.HALF(HALF), .INIT_CYC(100), .WORDS(8)) dut (
        .clk(clk), .rst(rst), .ready(ready), .busy(busy),
        .start(start), .we(we), .addr(addr), .wdata(wdata), .wnext(wnext),
        .rdata(rdata), .rvalid(rvalid),
        .cs_n(cs_n), .sck(sck), .sio_o(sio_o), .sio_oe(sio_oe), .sio_i(sio)
    );

    // Pines bidireccionales, con un poco de retardo de cable
    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;

    sram_23aa02m mem (.cs_n(cs_d), .sck(sck_d), .sio(sio));

    reg  [15:0] mirror [0:131071];
    reg  [15:0] line [0:7];
    integer     i, k, errors = 0, wi, ri, t0, tw, tr;
    reg  [17:0] a;

    task burst_write(input [17:0] ad);
        begin
            for (k = 0; k < 8; k = k + 1) line[k] = $random;
            wi = 0;
            @(negedge clk) begin start = 1; we = 1; addr = ad; wdata = line[0]; end
            @(negedge clk) start = 0;
            t0 = $time;
            while (busy) begin
                @(posedge clk);
                if (wnext) begin wi = wi + 1; #1 wdata = (wi < 8) ? line[wi] : 16'hxxxx; end
            end
            tw = ($time - t0) / 32;
            for (k = 0; k < 8; k = k + 1) mirror[(ad >> 1) + k] = line[k];
        end
    endtask

    task burst_read(input [17:0] ad);
        begin
            ri = 0;
            @(negedge clk) begin start = 1; we = 0; addr = ad; end
            @(negedge clk) start = 0;
            t0 = $time;
            while (busy) begin
                @(posedge clk); #1;
                if (rvalid) begin
                    if (rdata !== mirror[(ad >> 1) + ri]) begin
                        errors = errors + 1;
                        if (errors <= 10) $display("ERROR lectura %o palabra %0d: %h, esperado %h",
                                                   ad, ri, rdata, mirror[(ad >> 1) + ri]);
                    end
                    ri = ri + 1;
                end
            end
            tr = ($time - t0) / 32;
            if (ri != 8) begin errors = errors + 1; $display("ERROR: %0d palabras leídas", ri); end
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;           // lejos del flanco activo (netlist)
        wait (ready);
        if (mem.wsr !== 16'h4002) begin
            errors = errors + 1; $display("ERROR: registro de estado de la SRAM %h, esperado 4002", mem.wsr);
        end
        // Orden de bytes: palabra 1234h en 0x100 -> byte 0x100 = 34h, 0x101 = 12h
        line[0] = 0;
        burst_write(18'h00100);
        mirror[18'h00100 >> 1] = mirror[18'h00100 >> 1];
        if (mem.mem[18'h100] !== mirror[18'h80][7:0] || mem.mem[18'h101] !== mirror[18'h80][15:8]) begin
            errors = errors + 1; $display("ERROR: orden de bytes en la SRAM");
        end
        for (i = 0; i < N; i = i + 1) begin
            a = {$random} & 18'h3FFF0;              // línea de 16 bytes
            if (i % 3 == 0) burst_write(a);
            else begin
                if (mirror[a >> 1] === 16'hxxxx) burst_write(a);
                burst_read(a);
            end
        end
        $display("HALF=%0d: %0d ráfagas; escritura %0d ciclos, lectura %0d ciclos", HALF, N, tw, tr);
        if (errors == 0 && mem.errors == 0) $display("PASS");
        else $display("FAIL: %0d errores (modelo: %0d)", errors, mem.errors);
        $finish;
    end
endmodule
