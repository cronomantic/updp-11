// tb_updp11_eis.v - Test of the EIS unit with vectors from the model
//
// For each vector: LDP with the pair, start with the operand (and b = R), wait
// for done and compare res_hi, res_lo (except for ASH) and cc. Sometimes it
// aborts an operation halfway and repeats it. Measures the cycles of each
// operation.
`timescale 1ns/1ps

module tb_updp11_eis;
    parameter MUL_HW       = 1;
    parameter DIV_BITS     = 1;
    parameter SHIFT_BARREL = 0;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg         abort = 0, ldp = 0, start = 0;
    reg  [1:0]  op = 0;
    reg  [15:0] a = 0, b = 0, ldp_hi = 0, ldp_lo = 0;
    wire        done;
    wire [15:0] res_hi, res_lo;
    wire [3:0]  cc;

    updp11_eis #(.MUL_HW(MUL_HW), .DIV_BITS(DIV_BITS), .SHIFT_BARREL(SHIFT_BARREL)) dut (
        .clk(clk), .rst(rst), .abort(abort),
        .ldp(ldp), .ldp_hi(ldp_hi), .ldp_lo(ldp_lo),
        .start(start), .op(op), .a(a), .b(b),
        .done(done), .res_hi(res_hi), .res_lo(res_lo), .cc(cc)
    );

    integer fi, r, n = 0, errors = 0, cyc, maxc [0:3], i;
    reg [3:0]  v_op, v_cc;
    reg [15:0] v_hi, v_lo, v_s2, v_rh, v_rl;
    reg [1023:0] path;

    task run_op(input do_abort);
        begin
            ldp = 1; ldp_hi = v_hi; ldp_lo = v_lo;
            @(posedge clk); #1;
            ldp = 0;
            start = 1; op = v_op[1:0]; a = v_s2; b = v_hi;
            @(posedge clk); #1;
            start = 0; a = 16'hxxxx; b = 16'hxxxx;
            cyc = 1;
            if (do_abort) begin
                repeat ($random & 3) @(posedge clk);
                #1 abort = 1;
                @(posedge clk); #1 abort = 0;
            end else begin
                while (!done && cyc < 100) begin
                    @(posedge clk); #1;
                    cyc = cyc + 1;
                end
            end
        end
    endtask

    initial begin
        for (i = 0; i < 4; i = i + 1) maxc[i] = 0;
        if (!$value$plusargs("vectors=%s", path)) path = "eis_vectors.txt";
        fi = $fopen(path, "r");
        if (fi == 0) begin $display("FAIL: cannot open %0s", path); $finish; end
        repeat (2) @(posedge clk);
        #1 rst = 0;
        r = $fscanf(fi, "%h %h %h %h %h %h %h\n", v_op, v_hi, v_lo, v_s2, v_rh, v_rl, v_cc);
        while (r == 7) begin
            if (($random & 15) == 0) run_op(1);         // aborted: repeated
            run_op(0);
            if (!done) begin
                errors = errors + 1;
                if (errors <= 10) $display("ERROR: op %0d does not finish", v_op);
            end else if (res_hi !== v_rh || (v_op != 2 && res_lo !== v_rl) || cc !== v_cc) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("ERROR op %0d R:R|1=%h:%h src=%h -> %h %h cc=%b (expected %h %h %b)",
                             v_op, v_hi, v_lo, v_s2, res_hi, res_lo, cc, v_rh, v_rl, v_cc);
            end
            if (cyc > maxc[v_op]) maxc[v_op] = cyc;
            n = n + 1;
            r = $fscanf(fi, "%h %h %h %h %h %h %h\n", v_op, v_hi, v_lo, v_s2, v_rh, v_rl, v_cc);
        end
        $display("MUL_HW=%0d DIV_BITS=%0d SHIFT_BARREL=%0d: %0d vectors; max cycles MUL %0d, DIV %0d, ASH %0d, ASHC %0d",
                 MUL_HW, DIV_BITS, SHIFT_BARREL, n, maxc[0], maxc[1], maxc[2], maxc[3]);
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
