// updp11_wb_dec.v - Wishbone B4 pipelined address decoder, 1 -> N
//
// See docs/soc.md section 4. The map is not hard-wired: slave i covers the
// byte addresses a with (a & MASK_i) == BASE_i; BASES and MASKS are
// concatenated parameters (slave 0 in the low bits). If two windows overlap
// the lower index wins. An address with no slave ends with err.
//
// The request signals (adr, we, sel, dat) are fanned out to all slaves;
// each one gets its own stb.
//
// Two kinds of slave (VAR_LAT, one bit per slave):
//  - Fixed (bit at 0): always answers on the next cycle and never stalls
//    (block RAM, internal peripheral registers). Back-to-back requests can
//    be sent to it, one per cycle.
//  - Variable (bit at 1): any latency, may stall (external memory, bridges,
//    slow controllers). It gets one request at a time: while one is pending
//    nothing else is accepted, for any slave.
// This way responses arrive in order without comparing the address against
// what is pending: the stall towards the master comes from registers
// (except a variable slave's own stall). A request to a variable slave may
// follow one to a fixed slave: the fixed one answers on the next cycle,
// before or together with any possible answer from the variable one... and
// "together" cannot happen because the variable slave answers at the
// earliest on the cycle after accepting it. Since the decoder never sends a
// variable slave a second request while one is pending, the slave may never
// stall at all (store the request and answer when it can), which is the
// recommended approach: its stall goes through the address comparison.
// Addresses with no slave (err) are treated as a fixed slave.

module updp11_wb_dec #(
    parameter               N       = 4,       // number of slaves (1..8)
    parameter               PAW     = 16,      // physical byte address width
    parameter [N*PAW-1:0]   BASES   = 0,
    parameter [N*PAW-1:0]   MASKS   = 0,
    parameter [N-1:0]       VAR_LAT = {N{1'b1}} // slave i has variable latency (default: all)
) (
    input  wire             clk,
    input  wire             rst,

    // Master
    input  wire             m_cyc_i,
    input  wire             m_stb_i,
    input  wire             m_we_i,
    input  wire [PAW-1:1]   m_adr_i,
    input  wire [1:0]       m_sel_i,
    input  wire [15:0]      m_dat_i,
    output wire [15:0]      m_dat_o,
    output wire             m_ack_o,
    output wire             m_err_o,
    output wire             m_stall_o,

    // Slaves (shared request, per-slave stb and response)
    output wire             s_cyc_o,
    output wire [N-1:0]     s_stb_o,
    output wire             s_we_o,
    output wire [PAW-1:1]   s_adr_o,
    output wire [1:0]       s_sel_o,
    output wire [15:0]      s_dat_o,
    input  wire [N*16-1:0]  s_dat_i,
    input  wire [N-1:0]     s_ack_i,
    input  wire [N-1:0]     s_err_i,
    input  wire [N-1:0]     s_stall_i
);

    // -----------------------------------------------------------------------
    // Selection
    // -----------------------------------------------------------------------
    wire [PAW-1:0] addr = {m_adr_i, 1'b0};

    reg  [N-1:0] hit;           // selected slave (one-hot) or none
    integer i;
    always @* begin
        hit = {N{1'b0}};
        for (i = N - 1; i >= 0; i = i - 1)
            if ((addr & MASKS[i*PAW +: PAW]) == BASES[i*PAW +: PAW])
                hit = {{(N-1){1'b0}}, 1'b1} << i;
    end
    wire none = (hit == {N{1'b0}});

    // Target of the last accepted transaction: one-hot slave or "err".
    // One is enough: fixed slaves answer on the next cycle and nothing else
    // is accepted while a variable one is pending.
    reg  [N-1:0] cur;
    reg          cur_err;
    reg  [2:0]   count;
    reg          var_pend;      // transaction pending on a variable slave

    // Response of the error slave: one cycle later
    reg          err_pend;

    wire req     = m_cyc_i & m_stb_i;
    wire hit_var = |(hit & VAR_LAT);
    wire s_stall = |(hit & VAR_LAT & s_stall_i);        // fixed slaves do not stall
    wire full    = (count == 3'd4);
    wire go      = req & ~var_pend & ~full;

    assign s_cyc_o  = m_cyc_i;
    assign s_stb_o  = hit & {N{go}};
    assign s_we_o   = m_we_i;
    assign s_adr_o  = m_adr_i;
    assign s_sel_o  = m_sel_i;
    assign s_dat_o  = m_dat_i;

    wire accept    = go & (none | ~s_stall);
    assign m_stall_o = ~accept;

    // -----------------------------------------------------------------------
    // Responses
    // -----------------------------------------------------------------------
    reg [15:0] rdat;
    always @* begin
        rdat = 16'h0000;
        for (i = 0; i < N; i = i + 1)
            if (cur[i]) rdat = s_dat_i[i*16 +: 16];
    end

    wire s_resp  = |(cur & (s_ack_i | s_err_i));
    assign m_ack_o = !cur_err & |(cur & s_ack_i);
    assign m_err_o = (!cur_err & |(cur & s_err_i)) | (cur_err & err_pend);
    assign m_dat_o = rdat;
    wire   resp    = cur_err ? err_pend : s_resp;

    always @(posedge clk) begin
        if (rst) begin
            count    <= 3'd0;
            cur      <= {N{1'b0}};
            cur_err  <= 1'b0;
            err_pend <= 1'b0;
            var_pend <= 1'b0;
        end else begin
            count <= count + {2'b00, accept} - {2'b00, resp & (count != 3'd0)};
            if (accept) begin
                cur     <= hit;
                cur_err <= none;
            end
            if (accept & hit_var)   var_pend <= 1'b1;
            else if (resp)          var_pend <= 1'b0;
            // The error slave answers one cycle after each acceptance
            err_pend <= accept & none;
        end
    end

`ifdef SIMULATION
    // Fixed slaves promise latency 1 and no stall: check it
    reg acc_fix_q = 1'b0;
    always @(posedge clk) begin
        acc_fix_q <= !rst && accept && !hit_var;
        if (!rst) begin
            if (req && |(hit & ~VAR_LAT & s_stall_i))
                $display("FAIL: updp11_wb_dec: a fixed-latency slave stalls (t=%0t)", $time);
            if (acc_fix_q && !resp)
                $display("FAIL: updp11_wb_dec: a fixed-latency slave does not answer on the next cycle (t=%0t)", $time);
            if (|(~cur & (s_ack_i | s_err_i)))
                $display("FAIL: updp11_wb_dec: response from a slave with no pending transaction (t=%0t)", $time);
        end
    end
`endif

endmodule
