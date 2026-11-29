// updp11_ea.v - Combinational analysis of a PDP-11 operand (mode + register)
//
// Translates an addressing mode into the form used by the micro-ops
// (see docs/core.md, section 4.3):
//   - is_reg : the operand is register r (mode 0, r != PC)
//   - is_imm : the operand is a constant (#n as source, or PC in mode 0)
//   - resv   : mode reserved in this implementation (-(PC), @-(PC))
//   - memory otherwise: address = base + off, optionally preceded by a
//     pointer load  T2 <- [pre_base + pre_off]  (deferred modes)
//     and followed by  r <- r + post_val  (autoincrement/autodecrement)
//
// pcb is the PC value when this operand is evaluated: the address following
// the instruction words already read. If the operand has an extension word,
// it is at pcb and the PC continues at pcb+2.

`include "updp11_defs.vh"

module updp11_ea (
    input  wire [2:0]  mode,
    input  wire [2:0]  r,
    input  wire        bytesz,      // byte access (affects the increment)
    input  wire        is_src,      // source operand: (PC)+ is immediate
    input  wire [15:0] x,           // extension word (if any)
    input  wire [15:0] pcb,

    output wire        has_ext,     // uses an extension word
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
    // Increment: 1 for bytes except SP and PC
    wire [15:0] inc   = (bytesz && r < 3'd6) ? 16'd1 : 16'd2;
    // PC-relative target: pcb + 2 + x. Written by adding only the high bits
    // (pcb is always even) because Efinity 2026.1 mis-synthesizes the direct
    // form "pcb + 16'd2 + x" (also when split into two additions): bit 0 of
    // the result comes out inverted in ~3 % of cases. See docs/core.md, section 4.9.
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
