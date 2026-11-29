// updp11_alu.v - Combinational ALU of the uPDP-11 core
//
// Operand convention: a = source, b = destination (see docs/core.md, section 5).
// Flag semantics identical to SIMH (pdp11_cpu.c).
//
// In byte mode the sign bit is bit 7 and the result keeps b[15:8], except
// MOV, which sign-extends the byte (MOVB to a register).
// SWAB, SXT and CCOP ignore 'byte_op'.
//
// cc_out is already merged: flags the operation does not modify come out
// equal to cc_in. cc_we tells which ones it modifies.
//
// For the EX critical path, the flags also come out split into two branches:
// cc_add (adder operations, is_add = 1) and cc_log (the rest).
// cc_out = is_add ? cc_add : cc_log. That way whoever registers them can pick
// the adder branch in its last multiplexer. Z of the sum is computed without
// waiting for the adder.

`include "updp11_defs.vh"

module updp11_alu (
    input  wire [4:0]  op,
    input  wire        byte_op,
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire [3:0]  cc_in,    // {N,Z,V,C}
    output reg  [15:0] y,
    output wire [3:0]  cc_out,
    output reg  [3:0]  cc_we,
    output wire        is_add,   // adder operation: flags in cc_add
    output wire [3:0]  cc_add,   // flags already merged if is_add
    output wire [3:0]  cc_log    // flags already merged if !is_add
);

    wire cin = cc_in[`CC_C];
    wire nin = cc_in[`CC_N];

    // Word-only operations have no byte form
    wire bm = byte_op & (op != `ALU_SWAB) & (op != `ALU_SXT) & (op != `ALU_CCOP);

    // -----------------------------------------------------------------------
    // Shared adder: s = x + z + c, with byte and word carry
    // -----------------------------------------------------------------------
    reg  [15:0] add_x, add_z;
    reg         add_c;

    always @* begin
        add_x = b;
        add_z = 16'h0000;
        add_c = 1'b0;
        case (op)
            `ALU_ADD: begin add_x = b;        add_z = a;        add_c = 1'b0; end
            `ALU_SUB: begin add_x = b;        add_z = ~a;       add_c = 1'b1; end
            `ALU_CMP: begin add_x = a;        add_z = ~b;       add_c = 1'b1; end
            `ALU_INC: begin add_x = b;        add_z = 16'h0000; add_c = 1'b1; end
            `ALU_DEC: begin add_x = b;        add_z = 16'hFFFF; add_c = 1'b0; end
            `ALU_NEG: begin add_x = 16'h0000; add_z = ~b;       add_c = 1'b1; end
            `ALU_ADC: begin add_x = b;        add_z = 16'h0000; add_c = cin;  end
            `ALU_SBC: begin add_x = b;        add_z = 16'hFFFF; add_c = ~cin; end
            default:  ;
        endcase
    end

    assign is_add = (op == `ALU_ADD) | (op == `ALU_SUB) | (op == `ALU_CMP) | (op == `ALU_INC) |
                    (op == `ALU_DEC) | (op == `ALU_NEG) | (op == `ALU_ADC) | (op == `ALU_SBC);

    // A single 17-bit adder (one continuous carry chain); the low-byte carry
    // is derived from bit 8: s[8] = x[8] ^ z[8] ^ c8
    wire [16:0] s17   = {1'b0, add_x} + {1'b0, add_z} + {16'd0, add_c};
    wire [15:0] sum   = s17[15:0];
    wire        c8    = sum[8] ^ add_x[8] ^ add_z[8];
    wire        carry = bm ? c8 : s17[16];

    // Sign bits of the adder operands (for overflow)
    wire sx = bm ? add_x[7] : add_x[15];
    wire sz = bm ? add_z[7] : add_z[15];

    // Z of the sum without carry propagation: x + z + c = 0 if each bit gets
    // exactly the carry that cancels it: (x0 ^ z0) = c, (xi ^ zi) = (xi-1 | zi-1)
    wire [15:0] zt;
    assign zt[0] = ~(add_x[0] ^ add_z[0] ^ add_c);
    genvar gi;
    generate
        for (gi = 1; gi < 16; gi = gi + 1) begin : g_zt
            assign zt[gi] = ~(add_x[gi] ^ add_z[gi] ^ (add_x[gi-1] | add_z[gi-1]));
        end
    endgenerate
    wire sz0 = bm ? (&zt[7:0]) : (&zt);
    wire sn  = bm ? sum[7] : sum[15];

    // -----------------------------------------------------------------------
    // Flags of the adder operations
    // -----------------------------------------------------------------------
    // V and C of INC, DEC, NEG, ADC and SBC are derived from operand b (in
    // parallel with the adder): b = 7FFF, 8000, FFFF or 0 (or the byte version)
    wire b_7f  = bm ? (b[7:0] == 8'h7F) : (b == 16'h7FFF);
    wire b_80  = bm ? (b[7:0] == 8'h80) : (b == 16'h8000);
    wire b_ff  = bm ? (b[7:0] == 8'hFF) : (b == 16'hFFFF);
    wire b_00  = bm ? (b[7:0] == 8'h00) : (b == 16'h0000);
    wire add_v = (sx == sz) & (sn != sx);

    reg  va, ca;
    always @* begin
        va = 1'b0;
        ca = cin;                                       // INC, DEC: C unchanged
        case (op)
            `ALU_ADD: begin va = add_v;      ca =  carry; end
            `ALU_SUB,
            `ALU_CMP: begin va = add_v;      ca = ~carry; end
            `ALU_INC: va = b_7f;                            // r = 8000
            `ALU_DEC: va = b_80;                            // r = 7FFF
            `ALU_NEG: begin va = b_80;       ca = ~b_00; end  // r = 8000 / r != 0
            `ALU_ADC: begin va = cin & b_7f; ca = cin & b_ff; end  // r = 8000 / r = 0
            `ALU_SBC: begin va = cin & b_80; ca = cin & b_00; end  // r = 7FFF / r = FFFF
            default:  ;
        endcase
    end
    assign cc_add = {sn, sz0, va, ca};

    // -----------------------------------------------------------------------
    // Other operations: result (r_log) and flags
    // -----------------------------------------------------------------------
    reg  [15:0] r_log;
    reg  [3:0]  we_log;

    always @* begin
        r_log  = b;
        we_log = 4'b0000;
        case (op)
            `ALU_BIT:  begin r_log = a & b;    we_log = 4'b1110; end
            `ALU_BIC:  begin r_log = b & ~a;   we_log = 4'b1110; end
            `ALU_BIS:  begin r_log = b | a;    we_log = 4'b1110; end
            `ALU_XOR:  begin r_log = b ^ a;    we_log = 4'b1110; end
            `ALU_MOV:  begin r_log = a;        we_log = 4'b1110; end
            `ALU_CLR:  begin r_log = 16'h0000; we_log = 4'b1111; end
            `ALU_COM:  begin r_log = ~b;       we_log = 4'b1111; end
            `ALU_TST:  begin r_log = b;        we_log = 4'b1111; end
            `ALU_ROR:  begin r_log = bm ? {8'h00, cin, b[7:1]}  : {cin, b[15:1]};  we_log = 4'b1111; end
            `ALU_ROL:  begin r_log = bm ? {8'h00, b[6:0], cin}  : {b[14:0], cin};  we_log = 4'b1111; end
            `ALU_ASR:  begin r_log = bm ? {8'h00, b[7], b[7:1]} : {b[15], b[15:1]}; we_log = 4'b1111; end
            `ALU_ASL:  begin r_log = bm ? {8'h00, b[6:0], 1'b0} : {b[14:0], 1'b0}; we_log = 4'b1111; end
            `ALU_SWAB: begin r_log = {b[7:0], b[15:8]}; we_log = 4'b1111; end
            `ALU_SXT:  begin r_log = nin ? 16'hFFFF : 16'h0000; we_log = 4'b0110; end
            `ALU_CCOP: begin r_log = b;        we_log = a[3:0]; end
            default:   ;
        endcase
    end

    wire bmsb = bm ? b[7] : b[15];
    wire blsb = b[0];
    wire ln   = bm ? r_log[7] : r_log[15];
    wire lz   = bm ? (r_log[7:0] == 8'h00) : (r_log == 16'h0000);

    reg  [3:0] cl;
    always @* begin
        case (op)
            `ALU_CLR:  cl = {ln, lz, 1'b0, 1'b0};
            `ALU_COM:  cl = {ln, lz, 1'b0, 1'b1};
            `ALU_TST:  cl = {ln, lz, 1'b0, 1'b0};
            `ALU_ROR,
            `ALU_ASR:  cl = {ln, lz, ln ^ blsb, blsb};
            `ALU_ROL,
            `ALU_ASL:  cl = {ln, lz, ln ^ bmsb, bmsb};
            `ALU_SWAB: cl = {r_log[7], (r_log[7:0] == 8'h00), 1'b0, 1'b0};
            `ALU_SXT:  cl = {nin, ~nin, 1'b0, cin};
            `ALU_CCOP: cl = {4{a[4]}};
            default:   cl = {ln, lz, 1'b0, cin};            // BIT, BIC, BIS, XOR, MOV
        endcase
    end
    assign cc_log = (cl & we_log) | (cc_in & ~we_log);

    // -----------------------------------------------------------------------
    // Final result
    // -----------------------------------------------------------------------
    assign cc_out = is_add ? cc_add : cc_log;

    always @* begin
        cc_we = is_add ? ((op == `ALU_INC || op == `ALU_DEC) ? 4'b1110 : 4'b1111) : we_log;
    end

    wire [15:0] r = is_add ? sum : r_log;
    always @* begin
        if (!bm)
            y = r;
        else if (op == `ALU_MOV)
            y = {{8{r[7]}}, r[7:0]};
        else
            y = {b[15:8], r[7:0]};
    end

endmodule
