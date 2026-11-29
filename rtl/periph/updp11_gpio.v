// updp11_gpio.v - General-purpose I/O port, Wishbone slave
//
// W bits (1 to 16), each one an input or an output. Registers (8-byte window):
//   +0 CSR  bit 7 CHG: some input has changed; cleared by writing 0
//           bit 6 IE: with IE, CHG requests an interrupt (also if it was
//           already 1 when IE is set, as in DEC peripherals)
//   +2 DIR  1 = output
//   +4 OUT  output values (reads back what was written)
//   +6 IN   pin state, synchronised (read only); output bits read as they
//           are on the pin
// Bits above W read as 0. Only input bits count for CHG.

module updp11_gpio #(
    parameter W = 8
) (
    input  wire         clk,
    input  wire         rst,

    input  wire         cyc_i,
    input  wire         stb_i,
    input  wire         we_i,
    input  wire [2:1]   adr_i,
    input  wire [1:0]   sel_i,
    input  wire [15:0]  dat_i,
    output reg  [15:0]  dat_o,
    output reg          ack_o,
    output wire         err_o,
    output wire         stall_o,

    output reg          irq,
    input  wire         irq_ack,

    input  wire [W-1:0] gpio_i,
    output wire [W-1:0] gpio_o,
    output wire [W-1:0] gpio_oe
);

    reg  [W-1:0] dir, out, s1, s2, s3;
    reg          chg, ie;

    assign gpio_o  = out;
    assign gpio_oe = dir;

    wire        acc = cyc_i & stb_i;
    wire        wr  = acc & we_i;
    // Byte write of a W-bit register
    wire [15:0] bm  = {{8{sel_i[1]}}, {8{sel_i[0]}}};
    function [W-1:0] merge(input [W-1:0] old);
        reg [15:0] o;
        begin
            o = old;                    // zero-extended
            o = (o & ~bm) | (dat_i & bm);
            merge = o[W-1:0];
        end
    endfunction

    wire        ev    = |((s2 ^ s3) & ~dir);           // change on an input
    wire        wcsr  = wr && adr_i == 2'd0 && sel_i[0];
    wire        ie_n  = wcsr ? dat_i[6] : ie;
    wire        chg_n = ev | (wcsr ? (chg & dat_i[7]) : chg);

    // Pin synchroniser; no reset, so that the state when leaving reset does
    // not count as a change (reset lasts more than 3 cycles)
    always @(posedge clk) begin
        s1 <= gpio_i; s2 <= s1; s3 <= s2;
    end

    always @(posedge clk) begin
        if (rst) begin
            dir <= {W{1'b0}}; out <= {W{1'b0}};
            chg <= 1'b0; ie <= 1'b0; irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {8'h00, chg, ie, 6'd0};
            2'd1: dat_o <= dir;         // zero-extended
            2'd2: dat_o <= out;
            default: dat_o <= s2;
            endcase
            if (wr && adr_i == 2'd1) dir <= merge(dir);
            if (wr && adr_i == 2'd2) out <= merge(out);
            ie  <= ie_n;
            chg <= chg_n;
            // Request: on every change with IE, or when IE is set with CHG at
            // 1; withdrawn by the ack, by clearing IE or by clearing CHG. A
            // change in the same cycle as the ack or the clear requests again
            // (it is not lost)
            if ((ev && ie_n) || (ie_n && !ie && chg))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !chg_n)       irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
