// updp11_kw11l.v - DEC KW11-L compatible line clock, Wishbone slave
//
// LKS register (the only one, in a 2-byte window):
//   bit 7 MONITOR: set to 1 on every tick; software clears it by writing 0
//   bit 6 IE: with IE, every tick requests an interrupt
// Ticks come from dividing the system clock: CLK_HZ / LINE_HZ.

module updp11_kw11l #(
    parameter CLK_HZ  = 33333333,
    parameter LINE_HZ = 50
) (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         irq,
    input  wire        irq_ack
);

    localparam N  = CLK_HZ / LINE_HZ;
    localparam CW = $clog2(N + 1);
    localparam [CW-1:0] NM = N - 1;

    reg [CW-1:0] cnt;
    reg          mon, ie;
    wire         tick = (cnt == 0);
    wire         wr   = cyc_i & stb_i & we_i & sel_i[0];

    always @(posedge clk) begin
        if (rst) begin
            cnt <= NM; mon <= 1'b0; ie <= 1'b0; irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i;
            dat_o <= {8'h00, mon, ie, 6'd0};
            cnt   <= tick ? NM : cnt - 1'b1;
            if (wr) begin
                ie <= dat_i[6];
                if (!dat_i[7]) mon <= 1'b0;
            end
            if (tick) mon <= 1'b1;
            // Request on every tick with IE; withdrawn by the ack or by clearing IE
            if (irq_ack || (wr && !dat_i[6]))  irq <= 1'b0;
            else if (tick && ie)               irq <= 1'b1;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
