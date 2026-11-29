// updp11_fetch.v - IF stage: instruction fetch and prefetch queue
//
// See docs/core.md, sections 3.1 and 4.
//
// - Read-only Wishbone B4 pipelined master (ibus), up to MAX_INFLIGHT
//   requests in flight, consecutive word addresses.
// - Queue of QDEPTH words. The ID stage sees the first 3 at once (opcode and
//   up to two extension words) and consumes 0 to 3 per cycle.
// - Redirect: flushes the queue and continues at redirect_pc. Each request in
//   flight carries a "live" bit; a redirect clears it in all of them, so their
//   responses are discarded (the bus cycle is not aborted). A request held by
//   stall at the time of the redirect is kept (Wishbone rule), but already
//   dead. Works with any number of back-to-back redirects.
// - After reset nothing is fetched until the first redirect (the core decides
//   where it starts: RESET_PC or the boot vector).
// - A bus error marks the word (q_err); ID raises the trap when it uses it.
// - Address bit 0 does not reach the bus: q_pc[0] = 1 (jump to an odd
//   address) is detected by ID.
// - Each word enters the queue with the length of the instruction that would
//   start at it (updp11_ilen.vh); ID receives it registered in q_len.

module updp11_fetch #(
    parameter QDEPTH       = 4,     // 3..4
    parameter MAX_INFLIGHT = 2      // 1..2
) (
    input  wire          clk,
    input  wire          rst,

    // Redirect (from ID or EX)
    input  wire          redirect,
    input  wire [15:0]   redirect_pc,
    input  wire          hold,          // issue no new requests (those in progress continue)

    // Queue view for ID
    output wire [2:0]    q_valid,   // q_valid[i]: word i present
    output wire [15:0]   q_w0,
    output wire [15:0]   q_w1,
    output wire [15:0]   q_w2,
    output wire [1:0]    q_len,     // length of the instruction starting at q_w0
    output wire [2:0]    q_err,
    output reg  [15:0]   q_pc,      // address of q_w0
    input  wire [1:0]    q_consume, // words ID removes this cycle (<= valid ones)

    // ibus (Wishbone B4 pipelined, read only)
    output wire          ibus_cyc_o,
    output wire          ibus_stb_o,
    output wire [15:1]   ibus_adr_o,     // 16-bit virtual address
    input  wire [15:0]   ibus_dat_i,
    input  wire          ibus_ack_i,
    input  wire          ibus_err_i,
    input  wire          ibus_stall_i
);

    `include "updp11_ilen.vh"

    // -----------------------------------------------------------------------
    // State
    // -----------------------------------------------------------------------
    reg         running;

    reg         req_valid;              // = stb
    reg  [15:1] req_addr;
    reg         req_live;
    reg  [15:0] fetch_pc;               // next address to request

    // Requests in flight (FIFO, [0] = oldest): "live" bit
    reg  [1:0]  fl_live;
    reg  [1:0]  fl_count;               // in flight, live or not
    reg  [2:0]  inflight_cur;           // in flight and live

    // Queue
    reg  [15:0] qd [0:3];
    reg  [1:0]  ql [0:3];               // length if the word is an opcode
    reg  [3:0]  qe;
    reg  [2:0]  q_count;

    // -----------------------------------------------------------------------
    // Bus
    // -----------------------------------------------------------------------
    assign ibus_stb_o = req_valid;
    assign ibus_cyc_o = req_valid | (fl_count != 0);
    assign ibus_adr_o = req_addr;

    wire acc      = req_valid & ~ibus_stall_i;
    wire resp     = (ibus_ack_i | ibus_err_i) & (fl_count != 0);
    wire resp_cur = resp & fl_live[0] & ~redirect;

    // -----------------------------------------------------------------------
    // Output to ID
    // -----------------------------------------------------------------------
    assign q_valid = {q_count >= 3'd3, q_count >= 3'd2, q_count >= 3'd1};
    assign q_w0    = qd[0];
    assign q_w1    = qd[1];
    assign q_w2    = qd[2];
    assign q_len   = ql[0];
    assign q_err   = qe[2:0];

    // -----------------------------------------------------------------------
    // Next state
    // -----------------------------------------------------------------------
    wire [2:0] pop_n = redirect ? 3'd0 : {1'b0, q_consume};

    wire [2:0] q_count_n      = redirect ? 3'd0
                              : q_count - pop_n + {2'b00, resp_cur};
    wire [2:0] inflight_cur_n = redirect ? 3'd0
                              : inflight_cur + {2'b00, acc & req_live}
                                             - {2'b00, resp_cur};
    wire [1:0] fl_count_n     = fl_count + {1'b0, acc} - {1'b0, resp};
    wire       running_n      = running | redirect;
    wire [15:0] fetch_pc_n    = redirect ? redirect_pc : fetch_pc;

    // Room for a new request next cycle. Queue occupancy is estimated without
    // subtracting what ID consumes this cycle (q_count_c >= q_count_n): that
    // way the decision does not wait for the decoder. With QDEPTH = 4 and
    // latency 1, 1 word per cycle is still reached.
    wire [2:0] q_count_c = redirect ? 3'd0 : q_count + {2'b00, resp_cur};
    wire slot_free = ~(req_valid & ibus_stall_i);
    wire issue     = slot_free & running_n & ~hold
                   & ({1'b0, q_count_c} + {1'b0, inflight_cur_n} < QDEPTH)
                   & (fl_count_n < MAX_INFLIGHT);

    // Next queue contents: shift out what was consumed and append the response
    wire [2:0] wpos = q_count - pop_n;     // position where the response goes
    reg  [15:0] qd_n [0:3];
    reg  [1:0]  ql_n [0:3];
    reg  [3:0]  qe_n;
    wire [1:0]  in_len = updp11_ilen(ibus_dat_i);
    integer j, src;
    always @* begin
        for (j = 0; j < 4; j = j + 1) begin
            src = j + {29'd0, pop_n};
            if (resp_cur && ({29'd0, wpos} == j)) begin
                qd_n[j] = ibus_dat_i;
                ql_n[j] = in_len;
                qe_n[j] = ibus_err_i;
            end else if (src < 4) begin
                qd_n[j] = qd[src];
                ql_n[j] = ql[src];
                qe_n[j] = qe[src];
            end else begin
                qd_n[j] = qd[j];
                ql_n[j] = ql[j];
                qe_n[j] = qe[j];
            end
        end
    end

    integer k;
    always @(posedge clk) begin
        if (rst) begin
            running      <= 1'b0;
            req_valid    <= 1'b0;
            req_addr     <= 15'h0000;
            req_live     <= 1'b0;
            fetch_pc     <= 16'h0000;
            fl_live      <= 2'b00;
            fl_count     <= 2'd0;
            inflight_cur <= 3'd0;
            q_count      <= 3'd0;
            q_pc         <= 16'h0000;
            qe           <= 4'b0000;
        end else begin
            running      <= running_n;
            inflight_cur <= inflight_cur_n;
            q_count      <= q_count_n;
            fl_count     <= fl_count_n;

            // FIFO of requests in flight: pop the oldest, push the accepted
            // one; a redirect kills everything in flight.
            begin : fifo
                reg [1:0] e;
                reg [1:0] c;
                e = fl_live;
                c = fl_count;
                if (resp) begin
                    e = {1'b0, e[1]};
                    c = c - 2'd1;
                end
                if (acc) e[c[0]] = req_live;
                if (redirect) e = 2'b00;
                fl_live <= e;
            end

            // Request
            if (slot_free) begin
                if (issue) begin
                    req_valid <= 1'b1;
                    req_addr  <= fetch_pc_n[15:1];
                    req_live  <= 1'b1;
                    fetch_pc  <= fetch_pc_n + 16'd2;
                end else begin
                    req_valid <= 1'b0;
                    fetch_pc  <= fetch_pc_n;
                end
            end else begin
                fetch_pc <= fetch_pc_n;     // request held by stall
                if (redirect) req_live <= 1'b0;
            end

            for (k = 0; k < 4; k = k + 1) begin
                qd[k] <= qd_n[k];
                ql[k] <= ql_n[k];
            end
            qe <= redirect ? 4'b0000 : qe_n;    // no stale errors after a redirect

            // Head address
            if (redirect) q_pc <= redirect_pc;
            else          q_pc <= q_pc + {12'd0, pop_n, 1'b0};
        end
    end

endmodule
