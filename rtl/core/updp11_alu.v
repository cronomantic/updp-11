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
//
// Para el camino crítico de EX, los flags también salen separados en dos
// ramas: cc_add (operaciones del sumador, is_add = 1) y cc_log (el resto).
// cc_out = is_add ? cc_add : cc_log. Así quien los registra puede elegir la
// rama del sumador en su último multiplexor. Z de la suma se calcula sin
// esperar al sumador.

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
    output wire        is_add,   // operación del sumador: flags en cc_add
    output wire [3:0]  cc_add,   // flags ya mezclados si is_add
    output wire [3:0]  cc_log    // flags ya mezclados si !is_add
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

    assign is_add = (op == `ALU_ADD) | (op == `ALU_SUB) | (op == `ALU_CMP) | (op == `ALU_INC) |
                    (op == `ALU_DEC) | (op == `ALU_NEG) | (op == `ALU_ADC) | (op == `ALU_SBC);

    // Un solo sumador de 17 bits (una cadena de acarreo continua); el acarreo
    // del byte bajo se deduce del bit 8: s[8] = x[8] ^ z[8] ^ c8
    wire [16:0] s17   = {1'b0, add_x} + {1'b0, add_z} + {16'd0, add_c};
    wire [15:0] sum   = s17[15:0];
    wire        c8    = sum[8] ^ add_x[8] ^ add_z[8];
    wire        carry = bm ? c8 : s17[16];

    // Bits de signo de los operandos del sumador (para el desbordamiento)
    wire sx = bm ? add_x[7] : add_x[15];
    wire sz = bm ? add_z[7] : add_z[15];

    // Z de la suma sin propagar acarreos: x + z + c = 0 si cada bit recibe
    // justo el acarreo que lo anula: (x0 ^ z0) = c, (xi ^ zi) = (xi-1 | zi-1)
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
    // Flags de las operaciones del sumador
    // -----------------------------------------------------------------------
    // V y C de INC, DEC, NEG, ADC y SBC se deducen del operando b (en paralelo
    // con el sumador): b = 7FFF, 8000, FFFF o 0 (o su versión de byte)
    wire b_7f  = bm ? (b[7:0] == 8'h7F) : (b == 16'h7FFF);
    wire b_80  = bm ? (b[7:0] == 8'h80) : (b == 16'h8000);
    wire b_ff  = bm ? (b[7:0] == 8'hFF) : (b == 16'hFFFF);
    wire b_00  = bm ? (b[7:0] == 8'h00) : (b == 16'h0000);
    wire add_v = (sx == sz) & (sn != sx);

    reg  va, ca;
    always @* begin
        va = 1'b0;
        ca = cin;                                       // INC, DEC: C intacto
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
    // Resto de operaciones: resultado (r_log) y flags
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
    // Resultado final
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
