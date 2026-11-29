// tb_ea_gate.v - Compares the Efinity netlist of updp11_ea with the RTL
`timescale 1ns/1ps
module tb_ea_gate;
    reg [2:0] mode, r;
    reg bytesz, is_src;
    reg [15:0] x, pcb;
    wire        h1, h2;
    wire        ir1, ii1, rv1, pr1, po1, ir2, ii2, rv2, pr2, po2;
    wire [15:0] iv1, pof1, of1, pv1, iv2, pof2, of2, pv2;
    wire [3:0]  pb1, b1, pb2, b2;

    updp11_ea rtl (.mode(mode), .r(r), .bytesz(bytesz), .is_src(is_src), .x(x), .pcb(pcb),
        .has_ext(h1), .is_reg(ir1), .is_imm(ii1), .imm_val(iv1), .resv(rv1), .pre(pr1),
        .pre_base(pb1), .pre_off(pof1), .base(b1), .off(of1), .post(po1), .post_val(pv1));
    updp11_ea_gate gate (.mode(mode), .r(r), .bytesz(bytesz), .is_src(is_src), .x(x), .pcb(pcb),
        .has_ext(h2), .is_reg(ir2), .is_imm(ii2), .imm_val(iv2), .resv(rv2), .pre(pr2),
        .pre_base(pb2), .pre_off(pof2), .base(b2), .off(of2), .post(po2), .post_val(pv2));

    integer i, bad = 0;
    initial begin
        for (i = 0; i < 100000; i = i + 1) begin
            mode = $random; r = $random; bytesz = $random; is_src = $random;
            x = $random; pcb = $random & 16'hFFFE;
            #1;
            if ({h1, ir1, ii1, iv1, rv1, pr1, pb1, pof1, b1, of1, po1, pv1} !==
                {h2, ir2, ii2, iv2, rv2, pr2, pb2, pof2, b2, of2, po2, pv2}) begin
                bad = bad + 1;
                if (bad <= 8)
                    $display("DIFF mode=%0d r=%0d x=%h pcb=%h: off rtl=%h net=%h  pre_off rtl=%h net=%h",
                             mode, r, x, pcb, of1, of2, pof1, pof2);
            end
        end
        $display("%0d differences in 100000", bad);
        $finish;
    end
endmodule
