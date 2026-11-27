// tb_alu.v - Compara la ALU contra los vectores del modelo de referencia
`timescale 1ns/1ps
`include "updp11_defs.vh"

module tb_alu;
    reg  [4:0]  op;
    reg         byte_op;
    reg  [15:0] a, b;
    reg  [3:0]  cc_in;
    wire [15:0] y;
    wire [3:0]  cc_out, cc_we;

    updp11_alu dut (
        .op(op), .byte_op(byte_op), .a(a), .b(b), .cc_in(cc_in),
        .y(y), .cc_out(cc_out), .cc_we(cc_we)
    );

    reg [71:0] vec;
    reg [15:0] exp_y;
    reg [3:0]  exp_cc, exp_we;
    integer fd, r, n, errors;
    reg [1023:0] path;

    initial begin
        if (!$value$plusargs("vectors=%s", path))
            path = "alu_vectors.hex";
        fd = $fopen(path, "r");
        if (fd == 0) begin
            $display("FAIL: no se puede abrir %0s", path);
            $finish;
        end
        n = 0;
        errors = 0;
        r = $fscanf(fd, "%h\n", vec);
        while (r == 1) begin
            op      = vec[68:64];
            byte_op = vec[60];
            a       = vec[59:44];
            b       = vec[43:28];
            cc_in   = vec[27:24];
            exp_y   = vec[23:8];
            exp_cc  = vec[7:4];
            exp_we  = vec[3:0];
            #1;
            if (y !== exp_y || cc_out !== exp_cc || cc_we !== exp_we) begin
                errors = errors + 1;
                if (errors <= 20)
                    $display("ERROR op=%0d byte=%0d a=%06o b=%06o cc=%b : y=%06o cc=%b we=%b, esperado y=%06o cc=%b we=%b",
                             op, byte_op, a, b, cc_in, y, cc_out, cc_we, exp_y, exp_cc, exp_we);
            end
            n = n + 1;
            r = $fscanf(fd, "%h\n", vec);
        end
        $fclose(fd);
        if (n == 0)
            $display("FAIL: no se leyeron vectores");
        else if (errors == 0)
            $display("PASS: %0d vectores", n);
        else
            $display("FAIL: %0d errores en %0d vectores", errors, n);
        $finish;
    end
endmodule
