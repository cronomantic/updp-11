// updp11_ea.v - Análisis combinacional de un operando PDP-11 (modo + registro)
//
// Traduce un modo de direccionamiento a la forma que usan las micro-ops
// (ver docs/core.md §4.3):
//   - is_reg : el operando es el registro r (modo 0, r != PC)
//   - is_imm : el operando es una constante (#n como fuente, o PC en modo 0)
//   - resv   : modo reservado en esta implementación (-(PC), @-(PC))
//   - memoria en otro caso: dirección = base + off, opcionalmente precedida
//     de una carga de puntero  T2 <- [pre_base + pre_off]  (modos diferidos)
//     y seguida de  r <- r + post_val  (autoincremento/decremento)
//
// pcb es el valor del PC al evaluar este operando: la dirección siguiente a
// las palabras ya leídas de la instrucción. Si el operando lleva palabra de
// extensión, esta está en pcb y el PC sigue en pcb+2.

`include "updp11_defs.vh"

module updp11_ea (
    input  wire [2:0]  mode,
    input  wire [2:0]  r,
    input  wire        bytesz,      // acceso de byte (afecta al incremento)
    input  wire        is_src,      // operando fuente: (PC)+ es inmediato
    input  wire [15:0] x,           // palabra de extensión (si la hay)
    input  wire [15:0] pcb,

    output wire        has_ext,     // usa una palabra de extensión
    output reg         is_reg,
    output reg         is_imm,
    output reg  [15:0] imm_val,
    output reg         resv,
    output reg         pre,
    output reg  [3:0]  pre_base,
    output reg  [15:0] pre_off,
    output reg  [3:0]  base,
    output reg  [15:0] off,
    output reg         post,
    output reg  [15:0] post_val
);

    wire        is_pc = (r == 3'd7);
    wire [3:0]  rr    = {1'b0, r};
    // Incremento: 1 en bytes salvo SP y PC
    wire [15:0] inc   = (bytesz && r < 3'd6) ? 16'd1 : 16'd2;
    // Destino relativo al PC: pcb + 2 + x. Se escribe sumando solo los bits
    // altos (pcb es siempre par) porque Efinity 2026.1 sintetiza mal la forma
    // directa "pcb + 16'd2 + x" (y también separada en dos sumas): el bit 0 del
    // resultado sale invertido en ~3 % de los casos. Ver docs/core.md §4.9.
    wire [15:0] pcx   = {pcb[15:1] + x[15:1] + 15'd1, x[0]};

    assign has_ext = (mode == 3'd6) || (mode == 3'd7) ||
                     (is_pc && (mode == 3'd2 || mode == 3'd3));

    always @* begin
        is_reg   = 1'b0;
        is_imm   = 1'b0;
        imm_val  = 16'h0000;
        resv     = 1'b0;
        pre      = 1'b0;
        pre_base = `REG_ZERO;
        pre_off  = 16'h0000;
        base     = `REG_ZERO;
        off      = 16'h0000;
        post     = 1'b0;
        post_val = 16'h0000;
        case (mode)
            3'd0: begin                         // Rn
                if (is_pc) begin is_imm = 1'b1; imm_val = pcb; end
                else        is_reg = 1'b1;
            end
            3'd1: begin                         // (Rn)
                if (is_pc) begin base = `REG_ZERO; off = pcb; end
                else        base = rr;
            end
            3'd2: begin                         // (Rn)+ / #n
                if (is_pc) begin
                    if (is_src) begin is_imm = 1'b1; imm_val = x; end
                    else        begin base = `REG_ZERO; off = pcb; end
                end else begin
                    base = rr; post = 1'b1; post_val = inc;
                end
            end
            3'd3: begin                         // @(Rn)+ / @#a
                if (is_pc) begin base = `REG_ZERO; off = x; end
                else begin
                    pre = 1'b1; pre_base = rr;
                    base = `REG_T2;
                    post = 1'b1; post_val = 16'd2;
                end
            end
            3'd4: begin                         // -(Rn)
                if (is_pc) resv = 1'b1;
                else begin
                    base = rr; off = 16'h0000 - inc;
                    post = 1'b1; post_val = 16'h0000 - inc;
                end
            end
            3'd5: begin                         // @-(Rn)
                if (is_pc) resv = 1'b1;
                else begin
                    pre = 1'b1; pre_base = rr; pre_off = 16'hFFFE;
                    base = `REG_T2;
                    post = 1'b1; post_val = 16'hFFFE;
                end
            end
            3'd6: begin                         // X(Rn) / a
                if (is_pc) begin base = `REG_ZERO; off = pcx; end
                else        begin base = rr; off = x; end
            end
            default: begin                      // @X(Rn) / @a
                pre = 1'b1;
                if (is_pc) begin pre_base = `REG_ZERO; pre_off = pcx; end
                else        begin pre_base = rr;       pre_off = x;   end
                base = `REG_T2;
            end
        endcase
    end

endmodule
