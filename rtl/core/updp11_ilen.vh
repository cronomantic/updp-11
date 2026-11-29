// updp11_ilen.vh - Length of a PDP-11 instruction (1..3 words) from its first
// word. Included inside a module.
//
// Used by the fetch unit to store the length with each word entering the
// queue: that way ID has it registered when the instruction starts (critical
// path: consuming from the queue). In simulation, the decoder checks that it
// matches its own operand analysis (updp11_decode.v); both must be kept in
// sync when adding instructions (EIS...).

function [1:0] updp11_ilen;
    input [15:0] w;
    reg       b15, g0, is_dop, is_mtps, is_mfps, is_xor, is_eis, is_swab, is_sgl, is_jmp, is_jsr;
    reg       a_en, d_en, a_x, d_x;
    reg [2:0] op3, sm, sr, dm, dr, am, ar;
    reg [5:0] op6;
    begin
        b15     = w[15];
        op3     = w[14:12];
        op6     = w[11:6];
        sm      = w[11:9];  sr = w[8:6];
        dm      = w[5:3];   dr = w[2:0];
        g0      = (op3 == 3'd0);
        is_dop  = (op3 != 3'd0) && (op3 != 3'd7);
        is_mtps =  b15 && g0 && (op6 == 6'o64);
        is_mfps =  b15 && g0 && (op6 == 6'o67);
        is_xor  = !b15 && (op3 == 3'd7) && (sm == 3'd4);
        is_eis  = !b15 && (op3 == 3'd7) && (sm < 3'd4);    // EIS format (with or without HAS_EIS)
        is_swab = (w[15:6] == 10'o0003);
        is_sgl  = g0 && ((op6 >= 6'o50 && op6 <= 6'o63) || (!b15 && op6 == 6'o67)) || is_swab;
        is_jmp  = (w[15:6] == 10'o0001);
        is_jsr  = !b15 && (w[14:9] == 6'o04);
        a_en    = is_dop | is_mtps | is_xor | is_eis;
        d_en    = is_dop | is_sgl | is_xor | is_mfps | is_jmp | is_jsr;
        am      = (is_mtps | is_eis) ? dm : is_xor ? 3'd0 : sm;
        ar      = (is_mtps | is_eis) ? dr : sr;
        // Extension word: X(Rn), @X(Rn), and #n / @#a (modes 2 and 3 with PC)
        a_x     = a_en && ((am == 3'd6) || (am == 3'd7) ||
                           ((ar == 3'd7) && (am == 3'd2 || am == 3'd3)));
        d_x     = d_en && ((dm == 3'd6) || (dm == 3'd7) ||
                           ((dr == 3'd7) && (dm == 3'd2 || dm == 3'd3)));
        updp11_ilen = 2'd1 + {1'b0, a_x} + {1'b0, d_x};
    end
endfunction
