// updp11_alu.v - ALU combinacional del core uPDP-11
//
// Convención de operandos: a = fuente, b = destino (ver docs/core.md §5).
// Semántica de flags idéntica a SIMH (pdp11_cpu.c).
//
// En modo byte el bit de signo es el 7 y el resultado conserva b[15:8],
// salvo MOV, que extiende el signo del byte (MOVB a registro).
// SWAB, SXT y CCOP ignoran 'byte_op'.
//
// cc_out ya viene mezclado: los flags que la operación no modifica
// salen iguales a cc_in. cc_we indica cuáles modifica.

`include "updp11_defs.vh"

module updp11_alu (
    input  wire [4:0]  op,
    input  wire        byte_op,
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire [3:0]  cc_in,    // {N,Z,V,C}
    output reg  [15:0] y,
    output wire [3:0]  cc_out,
    output reg  [3:0]  cc_we
);

    wire cin = cc_in[`CC_C];
    wire nin = cc_in[`CC_N];

    // Las operaciones de palabra fija no tienen forma byte
    wire bm = byte_op & (op != `ALU_SWAB) & (op != `ALU_SXT) & (op != `ALU_CCOP);

    // -----------------------------------------------------------------------
    // Sumador compartido: s = x + z + c, con acarreo de byte y de palabra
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

    // Un solo sumador de 17 bits (una cadena de acarreo continua); el acarreo
    // del byte bajo se deduce del bit 8: s[8] = x[8] ^ z[8] ^ c8
    wire [16:0] s17   = {1'b0, add_x} + {1'b0, add_z} + {16'd0, add_c};
    wire [15:0] sum   = s17[15:0];
    wire        c8    = sum[8] ^ add_x[8] ^ add_z[8];
    wire        carry = bm ? c8 : s17[16];

    // Bits de signo de los operandos del sumador (para el desbordamiento)
    wire sx = bm ? add_x[7] : add_x[15];
    wire sz = bm ? add_z[7] : add_z[15];

    // -----------------------------------------------------------------------
    // Resultado sin mezclar (r) y flags específicos
    // -----------------------------------------------------------------------
    reg  [15:0] r;
    reg         v_new, c_new;

    wire bmsb = bm ? b[7] : b[15];
    wire blsb = b[0];

    // Predicados sobre r (definidos tras calcular r)
    wire        rn    = bm ? r[7] : r[15];
    wire        rz    = bm ? (r[7:0] == 8'h00) : (r == 16'h0000);
    wire        r_min = bm ? (r[7:0] == 8'h80) : (r == 16'h8000);
    wire        r_max = bm ? (r[7:0] == 8'h7F) : (r == 16'h7FFF);
    wire        r_one = bm ? (r[7:0] == 8'hFF) : (r == 16'hFFFF);
    wire        add_v = (sx == sz) & (rn != sx);

    // Resultado y máscara de flags
    always @* begin
        r     = b;
        cc_we = 4'b0000;
        case (op)
            `ALU_ADD,
            `ALU_SUB,
            `ALU_CMP,
            `ALU_NEG,
            `ALU_ADC,
            `ALU_SBC:  begin r = sum;      cc_we = 4'b1111; end
            `ALU_INC,
            `ALU_DEC:  begin r = sum;      cc_we = 4'b1110; end
            `ALU_BIT:  begin r = a & b;    cc_we = 4'b1110; end
            `ALU_BIC:  begin r = b & ~a;   cc_we = 4'b1110; end
            `ALU_BIS:  begin r = b | a;    cc_we = 4'b1110; end
            `ALU_XOR:  begin r = b ^ a;    cc_we = 4'b1110; end
            `ALU_MOV:  begin r = a;        cc_we = 4'b1110; end
            `ALU_CLR:  begin r = 16'h0000; cc_we = 4'b1111; end
            `ALU_COM:  begin r = ~b;       cc_we = 4'b1111; end
            `ALU_TST:  begin r = b;        cc_we = 4'b1111; end
            `ALU_ROR:  begin r = bm ? {8'h00, cin, b[7:1]}  : {cin, b[15:1]};  cc_we = 4'b1111; end
            `ALU_ROL:  begin r = bm ? {8'h00, b[6:0], cin}  : {b[14:0], cin};  cc_we = 4'b1111; end
            `ALU_ASR:  begin r = bm ? {8'h00, b[7], b[7:1]} : {b[15], b[15:1]}; cc_we = 4'b1111; end
            `ALU_ASL:  begin r = bm ? {8'h00, b[6:0], 1'b0} : {b[14:0], 1'b0}; cc_we = 4'b1111; end
            `ALU_SWAB: begin r = {b[7:0], b[15:8]}; cc_we = 4'b1111; end
            `ALU_SXT:  begin r = nin ? 16'hFFFF : 16'h0000; cc_we = 4'b0110; end
            `ALU_CCOP: begin r = b;        cc_we = a[3:0]; end
            default:   ;
        endcase
    end

    // V y C nuevos (dependen de r ya calculado)
    always @* begin
        v_new = 1'b0;
        c_new = cin;
        case (op)
            `ALU_ADD: begin v_new = add_v; c_new =  carry; end
            `ALU_SUB,
            `ALU_CMP: begin v_new = add_v; c_new = ~carry; end
            `ALU_CLR: c_new = 1'b0;
            `ALU_COM: c_new = 1'b1;
            `ALU_INC: v_new = r_min;
            `ALU_DEC: v_new = r_max;
            `ALU_NEG: begin v_new = r_min;       c_new = ~rz;         end
            `ALU_ADC: begin v_new = cin & r_min; c_new = cin & rz;    end
            `ALU_SBC: begin v_new = cin & r_max; c_new = cin & r_one; end
            `ALU_TST: c_new = 1'b0;
            `ALU_ROR,
            `ALU_ASR: begin c_new = blsb; v_new = rn ^ blsb; end
            `ALU_ROL,
            `ALU_ASL: begin c_new = bmsb; v_new = rn ^ bmsb; end
            `ALU_SWAB: c_new = 1'b0;
            default:  ;
        endcase
    end

    // -----------------------------------------------------------------------
    // Flags y resultado final
    // -----------------------------------------------------------------------
    reg [3:0] cc_new;
    always @* begin
        case (op)
            `ALU_SWAB: cc_new = {r[7], (r[7:0] == 8'h00), 1'b0, 1'b0};
            `ALU_SXT:  cc_new = {nin, ~nin, 1'b0, cin};
            `ALU_CCOP: cc_new = {4{a[4]}};
            default:   cc_new = {rn, rz, v_new, c_new};
        endcase
    end

    assign cc_out = (cc_new & cc_we) | (cc_in & ~cc_we);

    always @* begin
        if (!bm)
            y = r;
        else if (op == `ALU_MOV)
            y = {{8{r[7]}}, r[7:0]};
        else
            y = {b[15:8], r[7:0]};
    end

endmodule
