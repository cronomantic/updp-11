// updp11_wb_arb2.v - Wishbone B4 pipelined arbiter, 2 masters to 1 slave
//
// See docs/core.md, section 3.2. Optional in the core (unified bus); the SoC
// reuses it to add more masters.
//
//  - Per-transaction arbitration with fixed priority m0 > m1. A request is
//    accepted on the clock edge with cyc && stb && !stall.
//  - While the slave stalls, the selection stays locked so that the slave
//    sees a stable request even if the priority master shows up.
//  - Up to MAX_OUT transactions in flight. A FIFO of identifiers routes each
//    ack/err (which arrive in order) to its master.
//  - Abort: if a master drops cyc, its pending responses are marked dead and
//    discarded, even if the master raises cyc again. Towards the slave the
//    cycle (s_cyc_o) is held until everything pending has drained. If the
//    aborted master had a request held by stall, that request is withdrawn.

module updp11_wb_arb2 #(
    parameter AW      = 16,     // byte address width (adr is [AW-1:1])
    parameter MAX_OUT = 2       // 1..4
) (
    input  wire          clk,
    input  wire          rst,

    // Master 0 (priority)
    input  wire          m0_cyc_i,
    input  wire          m0_stb_i,
    input  wire          m0_we_i,
    input  wire [AW-1:1] m0_adr_i,
    input  wire [1:0]    m0_sel_i,
    input  wire [15:0]   m0_dat_i,
    output wire [15:0]   m0_dat_o,
    output wire          m0_ack_o,
    output wire          m0_err_o,
    output wire          m0_stall_o,

    // Master 1
    input  wire          m1_cyc_i,
    input  wire          m1_stb_i,
    input  wire          m1_we_i,
    input  wire [AW-1:1] m1_adr_i,
    input  wire [1:0]    m1_sel_i,
    input  wire [15:0]   m1_dat_i,
    output wire [15:0]   m1_dat_o,
    output wire          m1_ack_o,
    output wire          m1_err_o,
    output wire          m1_stall_o,

    // Slave
    output wire          s_cyc_o,
    output wire          s_stb_o,
    output wire          s_we_o,
    output wire [AW-1:1] s_adr_o,
    output wire [1:0]    s_sel_o,
    output wire [15:0]   s_dat_o,
    input  wire [15:0]   s_dat_i,
    input  wire          s_ack_i,
    input  wire          s_err_i,
    input  wire          s_stall_i
);

    // -----------------------------------------------------------------------
    // FIFO of transactions in flight: master id and whether it is still live
    // -----------------------------------------------------------------------
    reg [MAX_OUT-1:0] ids;      // [0] = the oldest
    reg [MAX_OUT-1:0] live;
    reg [2:0]         count;

    wire full      = (count == MAX_OUT);
    wire head_id   = ids[0];
    wire head_live = live[0] & (count != 0);

    // -----------------------------------------------------------------------
    // Selection with locking
    // -----------------------------------------------------------------------
    wire req0 = m0_cyc_i & m0_stb_i;
    wire req1 = m1_cyc_i & m1_stb_i;

    reg  locked;                // a request was presented but not accepted
    reg  lock_sel;
    wire sel = locked ? lock_sel : ~req0;       // 0 = m0, 1 = m1
    wire any = sel ? req1 : req0;

    assign s_cyc_o = m0_cyc_i | m1_cyc_i | (count != 0);
    assign s_stb_o = any & ~full;
    assign s_we_o  = sel ? m1_we_i  : m0_we_i;
    assign s_adr_o = sel ? m1_adr_i : m0_adr_i;
    assign s_sel_o = sel ? m1_sel_i : m0_sel_i;
    assign s_dat_o = sel ? m1_dat_i : m0_dat_i;

    wire accept = s_stb_o & ~s_stall_i;
    assign m0_stall_o = ~(accept & ~sel);
    assign m1_stall_o = ~(accept &  sel);

    // -----------------------------------------------------------------------
    // Responses
    // -----------------------------------------------------------------------
    wire resp    = s_ack_i | s_err_i;
    wire to_m0   = resp & head_live & ~head_id & m0_cyc_i;
    wire to_m1   = resp & head_live &  head_id & m1_cyc_i;

    assign m0_ack_o = to_m0 & s_ack_i;
    assign m0_err_o = to_m0 & s_err_i;
    assign m1_ack_o = to_m1 & s_ack_i;
    assign m1_err_o = to_m1 & s_err_i;
    assign m0_dat_o = s_dat_i;
    assign m1_dat_o = s_dat_i;

    // -----------------------------------------------------------------------
    // State
    // -----------------------------------------------------------------------
    wire pop  = resp & (count != 0);
    wire push = accept;

    // Entries whose master has dropped cyc die
    reg [MAX_OUT-1:0] alive;
    integer k;
    always @* begin
        for (k = 0; k < MAX_OUT; k = k + 1)
            alive[k] = live[k] & (ids[k] ? m1_cyc_i : m0_cyc_i);
    end

    wire [MAX_OUT-1:0] ids_pop  = pop ? (ids   >> 1) : ids;
    wire [MAX_OUT-1:0] live_pop = pop ? (alive >> 1) : alive;
    wire [2:0]         cnt_pop  = pop ? count - 3'd1 : count;

    always @(posedge clk) begin
        if (rst) begin
            ids      <= {MAX_OUT{1'b0}};
            live     <= {MAX_OUT{1'b0}};
            count    <= 3'd0;
            locked   <= 1'b0;
            lock_sel <= 1'b0;
        end else begin
            for (k = 0; k < MAX_OUT; k = k + 1) begin
                if (push && ({29'd0, cnt_pop} == k)) begin
                    ids[k]  <= sel;
                    live[k] <= 1'b1;
                end else begin
                    ids[k]  <= ids_pop[k];
                    live[k] <= live_pop[k];
                end
            end
            count    <= cnt_pop + (push ? 3'd1 : 3'd0);
            locked   <= any & ~accept;
            lock_sel <= sel;
        end
    end

`ifdef SIMULATION
    always @(posedge clk) begin
        if (!rst && resp && count == 0)
            $display("ERROR updp11_wb_arb2: ack/err with no pending transactions (t=%0t)", $time);
        if (!rst && s_ack_i && s_err_i)
            $display("ERROR updp11_wb_arb2: ack and err at the same time (t=%0t)", $time);
    end
`endif

endmodule
