// updp11_intc.v - Generic interrupt controller
//
// N sources, each with a priority (1..7, like BR4..BR7 on the Unibus) and a
// vector set by parameters. Presents the highest-priority request to the
// core (on a tie, the lowest index) and routes the ack back to that source.
// Sources hold their request until they get the ack.

module updp11_intc #(
    parameter           N    = 2,
    parameter [N*3-1:0] PRIS = 0,       // priority of each source (source 0 lowest bits)
    parameter [N*9-1:0] VECS = 0        // vector (byte address) of each source
) (
    input  wire [N-1:0] req,
    output wire [N-1:0] ack,

    // To the core
    output reg          irq_req,
    output reg  [2:0]   irq_pri,
    output reg  [8:2]   irq_vec,
    input  wire         irq_ack
);

    reg [N-1:0] sel;
    integer i;
    always @* begin
        irq_req = 1'b0;
        irq_pri = 3'd0;
        irq_vec = 7'd0;
        sel     = {N{1'b0}};
        for (i = N - 1; i >= 0; i = i - 1)
            if (req[i] && PRIS[i*3 +: 3] >= irq_pri) begin
                irq_req = 1'b1;
                irq_pri = PRIS[i*3 +: 3];
                irq_vec = VECS[i*9 + 2 +: 7];
                sel     = {{(N-1){1'b0}}, 1'b1} << i;
            end
    end

    assign ack = sel & {N{irq_ack}};

endmodule
