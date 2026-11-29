// updp11_timer.v - Programmable timer (simplified KW11-P), Wishbone slave
//
// 16-bit down counter with prescaler. Registers (8-byte window):
//   +0 CSR  bit 0    RUN: counting. Setting it (0 to 1) loads the count
//                    from CSB and restarts the prescaler
//           bit 1    REP: on terminal count, reload from CSB and keep going;
//                    without REP, stop (RUN to 0) with the count at 0
//           bits 3:2 prescaler: one step every 1, 8, 64 or 1024 clock cycles
//           bit 5    OUT: wave output; toggles on every terminal count (can
//                    be written to set the level)
//           bit 6    IE: with IE, terminal count requests an interrupt
//                    (also if DONE was already 1 when IE is set)
//           bit 7    DONE: terminal count; cleared by writing 0
//           bit 15   OVF: terminal count with DONE still 1 (a lost
//                    interrupt); cleared by writing 0
//   +2 CSB  reload value (reads back what was written); writing it also
//           loads the count
//   +4 CTR  current count (read only)
//   +6      reads 0
// Period: CSB steps (CSB = 0: 65536). Terminal count when going from 1 to 0
// (or from 1 to CSB with REP).

module updp11_timer (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [2:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         irq,
    input  wire        irq_ack,

    output wire        tout              // wave output (OUT bit)
);

    reg  [15:0] csb, ctr;
    reg  [9:0]  pre;
    reg         run, rep, out, ie, done, ovf;
    reg  [1:0]  ps;

    assign tout = out;

    wire        acc  = cyc_i & stb_i;
    wire        wr   = acc & we_i;
    wire        wlo  = wr & sel_i[0];
    wire        whi  = wr & sel_i[1];
    wire        wcsr = adr_i == 2'd0;
    wire        wcsb = adr_i == 2'd1;

    wire        step = run && ((ps == 2'd0) ||
                               (ps == 2'd1 && pre[2:0] == 3'h7) ||
                               (ps == 2'd2 && pre[5:0] == 6'h3F) ||
                               (ps == 2'd3 && pre == 10'h3FF));
    wire        ev   = step && (ctr == 16'd1);         // terminal count

    wire        ie_n   = (wlo && wcsr) ? dat_i[6] : ie;
    wire        done_n = ev | ((wlo && wcsr) ? (done & dat_i[7]) : done);
    wire [15:0] csb_n  = {(whi && wcsb) ? dat_i[15:8] : csb[15:8],
                          (wlo && wcsb) ? dat_i[7:0]  : csb[7:0]};

    always @(posedge clk) begin
        if (rst) begin
            csb <= 16'd0; ctr <= 16'd0; pre <= 10'd0;
            run <= 1'b0; rep <= 1'b0; ps <= 2'd0; out <= 1'b0;
            ie <= 1'b0; done <= 1'b0; ovf <= 1'b0; irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {ovf, 7'd0, done, ie, out, 1'b0, ps, rep, run};
            2'd1: dat_o <= csb;
            2'd2: dat_o <= ctr;
            default: dat_o <= 16'd0;
            endcase

            pre <= pre + 10'd1;
            if (step) begin
                if (ctr == 16'd1) begin
                    out <= ~out;
                    if (rep) ctr <= csb;
                    else begin ctr <= 16'd0; run <= 1'b0; end
                end else
                    ctr <= ctr - 16'd1;
            end
            if (ev && done) ovf <= 1'b1;

            // Writes (last: they win over counting)
            if (wcsb && (wlo || whi)) begin
                csb <= csb_n;
                ctr <= csb_n;
            end
            if (wcsr && wlo) begin
                run <= dat_i[0];
                rep <= dat_i[1];
                ps  <= dat_i[3:2];
                out <= dat_i[5];
                if (dat_i[0] && !run) begin            // start
                    ctr <= csb;
                    pre <= 10'd0;
                end
            end
            if (wcsr && whi && !dat_i[15]) ovf <= 1'b0;
            ie   <= ie_n;
            done <= done_n;

            // Request: on every terminal count with IE, or when IE is set with
            // DONE at 1; withdrawn by the ack, by clearing IE or by clearing DONE
            if ((ev && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)       irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
