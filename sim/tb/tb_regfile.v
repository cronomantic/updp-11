// tb_regfile.v - Prueba aleatoria del banco de registros contra un modelo
`timescale 1ns/1ps

module tb_regfile;
    reg         clk = 0, rst = 1;
    reg  [3:0]  ra1, ra2, wa;
    reg         we;
    reg  [15:0] wd;
    wire [15:0] rd1, rd2, rd3;

    updp11_regfile dut (
        .clk(clk),
        .ra1(ra1), .rd1(rd1), .ra2(ra2), .rd2(rd2), .ra3(ra1 ^ ra2), .rd3(rd3),
        .we(we), .wa(wa), .wd(wd)
    );

    always #5 clk = ~clk;

    reg [15:0] model [0:15];
    integer i, errors;

    function [15:0] expect_rd(input [3:0] idx);
        expect_rd = (idx < 12) ? model[idx] : 16'h0000;
    endfunction

    initial begin
        errors = 0;
        for (i = 0; i < 16; i = i + 1) model[i] = 0;
        we = 0; wa = 0; wd = 0; ra1 = 0; ra2 = 0;
        @(posedge clk); #1 rst = 0;
        // Los registros no tienen reset: se inicializan escribiéndolos
        for (i = 0; i < 12; i = i + 1) begin
            we = 1; wa = i; wd = 0;
            @(posedge clk); #1;
        end

        for (i = 0; i < 5000; i = i + 1) begin
            ra1 = $random; ra2 = $random;
            we  = $random; wa = $random; wd = $random;
            #1;
            if (rd1 !== expect_rd(ra1) || rd2 !== expect_rd(ra2) || rd3 !== expect_rd(ra1 ^ ra2)) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("ERROR ra1=%0d rd1=%h exp=%h  ra2=%0d rd2=%h exp=%h",
                             ra1, rd1, expect_rd(ra1), ra2, rd2, expect_rd(ra2));
            end
            @(posedge clk);
            if (we && wa < 12) model[wa] = wd;
            #1;
        end

        if (errors == 0) $display("PASS: 5000 ciclos");
        else             $display("FAIL: %0d errores", errors);
        $finish;
    end
endmodule
