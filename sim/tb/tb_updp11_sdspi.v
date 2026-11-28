// tb_updp11_sdspi.v - Controlador SPI de la SD contra el modelo de tarjeta
//
// Inicialización (SDHC o SDSC según HC) y bloques aleatorios de escritura y
// lectura contra un espejo, con esperas aleatorias del que entrega o recoge
// los bytes.
`timescale 1ns/1ps

module tb_updp11_sdspi;
    parameter HC = 1;
    parameter N  = 40;                  // operaciones

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         start = 0, we = 0;
    reg  [31:0] lba = 0;
    wire        ready, init_err, hc, busy, done, err;
    wire        rd_valid, wr_ready;
    wire [7:0]  rd_data;
    reg         rd_ready = 0, wr_valid = 0;
    reg  [7:0]  wr_data = 0;
    wire        sclk, cs_n, mosi, miso;

    updp11_sdspi #(.SLOW_HALF(40), .FAST_HALF(2), .PWR_CYC(100)) dut (
        .clk(clk), .rst(rst), .ready(ready), .init_err(init_err), .hc(hc),
        .start(start), .we(we), .lba(lba), .busy(busy), .done(done), .err(err),
        .rd_valid(rd_valid), .rd_data(rd_data), .rd_ready(rd_ready),
        .wr_ready(wr_ready), .wr_valid(wr_valid), .wr_data(wr_data),
        .sclk(sclk), .cs_n(cs_n), .mosi(mosi), .miso(miso)
    );

    wire #1 sclk_d = sclk;
    wire #1 cs_d = cs_n;
    wire #1 mosi_d = mosi;
    sdcard_model #(.HC(HC), .BLOCKS(64)) card (.cs_n(cs_d), .sck(sclk_d), .mosi(mosi_d), .miso(miso));

    reg  [7:0] mirror [0:64*512-1];
    reg        known  [0:63];
    integer    i, k, errors = 0, nb;
    reg        acc;

    initial for (i = 0; i < 64; i = i + 1) known[i] = 0;

    task op_write(input integer b);
        begin
            @(negedge clk) begin start = 1; we = 1; lba = b; end
            @(negedge clk) start = 0;
            nb = 0;
            acc = 0;
            while (nb < 512) begin
                @(negedge clk);
                if (acc) wr_valid = 0;                      // tomado en la subida anterior
                if (!wr_valid && ({$random} % 3 != 0)) begin wr_valid = 1; wr_data = $random; end
                @(posedge clk);
                acc = wr_valid && wr_ready;                 // valores de antes del flanco
                if (acc) begin mirror[b * 512 + nb] = wr_data; nb = nb + 1; end
            end
            @(negedge clk) wr_valid = 0;
            while (!done) @(posedge clk);
            if (err) begin errors = errors + 1; $display("ERROR: escritura del bloque %0d con err", b); end
            known[b] = 1;
        end
    endtask

    task op_read(input integer b);
        begin
            @(negedge clk) begin start = 1; we = 0; lba = b; end
            @(negedge clk) start = 0;
            nb = 0;
            while (!done) begin
                @(negedge clk) rd_ready = ({$random} % 4 != 0);
                @(posedge clk);
                if (rd_valid && rd_ready) begin
                    if (known[b] && rd_data !== mirror[b * 512 + nb]) begin
                        errors = errors + 1;
                        if (errors <= 10) $display("ERROR: bloque %0d byte %0d: %h, esperado %h",
                                                   b, nb, rd_data, mirror[b * 512 + nb]);
                    end
                    nb = nb + 1;
                end
            end
            rd_ready = 0;
            if (err) begin errors = errors + 1; $display("ERROR: lectura del bloque %0d con err", b); end
            if (nb != 512) begin errors = errors + 1; $display("ERROR: %0d bytes leídos", nb); end
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;
        wait (ready || init_err);
        if (init_err || hc != HC) begin
            errors = errors + 1; $display("ERROR: inicialización (init_err=%b hc=%b)", init_err, hc);
        end else begin
            for (i = 0; i < N; i = i + 1) begin
                k = {$random} % 64;
                if (!known[k] || ({$random} % 3 == 0)) op_write(k);
                op_read(k);
            end
        end
        $display("HC=%0d: %0d operaciones", HC, N);
        if (errors == 0 && card.errors == 0) $display("PASS");
        else $display("FAIL: %0d errores (modelo: %0d)", errors, card.errors);
        $finish;
    end

    initial begin #500_000_000; $display("FAIL: tiempo agotado"); $finish; end
endmodule
