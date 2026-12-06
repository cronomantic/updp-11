// ddr3_updp11.v - The four clients of uPDP-11's SDRAM controller (rtl/periph/updp11_sdram.v:
// the cache, the video, the sound and the blitter) on the user's side of ddr3_gw2a (with
// UW = 32): an optional adapter of the generic DDR3 controller of rtl/ddr3
//
// The clients' ports and their timing are updp11_sdram's (see its header):
//   - the cache: lines of 8 x 16 bits at a line address; a write's words asked for with
//     wnext (each one comes two cycles later), a read's given in rdata with rvalid, one a
//     cycle, in order;
//   - the video, the sound (reads) and the blitter (reads and writes): runs of 1 to 1023
//     32-bit words at a word address; the blitter's words to write are taken in the cycle
//     b_wnext is high (combinational), with b_wmask (1: keep the byte).
// Who goes first: the video, then the cache, then the sound, then the blitter, one command
// at a time; a run is cut into commands of up to 8 words (32 bytes, aligned), so that the
// video and the cache never wait for more than one of another's. Reads come back in
// order, each word to its client. The run addresses reach the first 2^RAW words.

module ddr3_updp11 #(
    parameter AW     = 23,                  // byte address bits of the cache's side
    parameter RAW    = 21,                  // word address bits of the runs
    parameter ADDR_W = 28                   // ddr3_gw2a's byte address bits
) (
    input  wire              clk,
    input  wire              rst,

    // the cache
    output wire              busy,
    input  wire              start,
    input  wire              we,
    input  wire [AW-1:0]     addr,
    input  wire [15:0]       wdata,
    output reg               wnext,
    output reg  [15:0]       rdata,
    output reg               rvalid,

    // the video, the sound, the blitter
    input  wire              v_req,
    input  wire [RAW-1:0]    v_addr,
    input  wire [9:0]        v_len,
    output wire              v_busy,
    output reg  [31:0]       v_rdata,
    output reg               v_rvalid,
    input  wire              a_req,
    input  wire [RAW-1:0]    a_addr,
    input  wire [9:0]        a_len,
    output wire              a_busy,
    output reg  [31:0]       a_rdata,
    output reg               a_rvalid,
    input  wire              b_req,
    input  wire              b_we,
    input  wire [RAW-1:0]    b_addr,
    input  wire [9:0]        b_len,
    output wire              b_busy,
    input  wire [31:0]       b_wdata,
    input  wire [3:0]        b_wmask,
    output wire              b_wnext,
    output reg  [31:0]       b_rdata,
    output reg               b_rvalid,

    // ddr3_gw2a's user side (UW = 32)
    output reg               m_cmd_valid,
    input  wire              m_cmd_ready,
    output reg               m_cmd_we,
    output reg  [ADDR_W-1:0] m_cmd_addr,
    output reg  [7:0]        m_cmd_len,
    output wire              m_wr_valid,
    input  wire              m_wr_ready,
    output wire [31:0]       m_wr_data,
    output wire [3:0]        m_wr_mask,
    input  wire              m_rd_valid,
    input  wire [31:0]       m_rd_data
);
    localparam [1:0] K_C = 2'd0, K_V = 2'd1, K_A = 2'd2, K_B = 2'd3;

    // ---------------------------------------------------------------- the cache
    reg              pend, c_fill, c_rd;    // a request waiting; its words coming; a read out
    reg  [AW-1:0]    p_a;
    reg              p_we;
    reg  [15:0]      wbuf [0:7];
    reg  [3:0]       fc;
    reg  [3:0]       ro;                    // 16-bit words still to give out
    reg  [127:0]     ro_d;
    reg  [1:0]       ri;                    // a read line's 32-bit words in
    reg              s_on;                  // a write command's words going out
    reg  [1:0]       s_k;                   //   whose
    assign busy = pend | c_fill | c_rd | (ro != 4'd0) | rvalid | (s_on && s_k == K_C);

    // ---------------------------------------------------------------- the runs
    reg              v_on, a_on, b_on, b_wr;
    reg  [RAW-1:0]   v_wa, a_wa, b_wa;
    reg  [9:0]       v_left, a_left, b_left;
    reg  [10:0]      v_out, a_out, b_out;   // words asked for and not given out yet
    assign v_busy = v_on | (v_out != 0);
    assign a_busy = a_on | (a_out != 0);
    assign b_busy = b_on | (b_out != 0) | (s_on && s_k == K_B);
    function [3:0] chunk(input [RAW-1:0] wa, input [9:0] left);   // words up to the 8-word line
        reg [3:0] room;
        begin
            room  = 4'd8 - {1'b0, wa[2:0]};
            chunk = (left < {6'd0, room}) ? left[3:0] : room;
        end
    endfunction
    wire [3:0] v_n = chunk(v_wa, v_left), a_n = chunk(a_wa, a_left), b_n = chunk(b_wa, b_left);

    // ---------------------------------------------------------------- the write data
    reg  [3:0]       s_left;
    reg  [1:0]       s_i;
    assign m_wr_valid = s_on;
    assign m_wr_data  = (s_k == K_C) ? {wbuf[2 * s_i + 1], wbuf[2 * s_i]} : b_wdata;
    assign m_wr_mask  = (s_k == K_C) ? 4'hF : ~b_wmask;
    assign b_wnext    = s_on && s_k == K_B && m_wr_ready;

    // ---------------------------------------------------------------- reads in flight
    reg  [5:0]       tg [0:31];             // {client, words}
    reg  [5:0]       tw, tr;
    reg  [3:0]       t_n;                   // words of the head read given so far
    wire             t_room = (tw - tr) < 6'd28;

    // who goes next
    reg  [1:0] pick;
    reg        pick_ok;
    always @* begin
        pick_ok = 1'b0;
        pick = K_C;
        if (!m_cmd_valid && !s_on && t_room) begin
            if (v_on)                            begin pick = K_V; pick_ok = 1'b1; end
            else if (pend && !c_fill && !c_rd)   begin pick = K_C; pick_ok = 1'b1; end
            else if (a_on)                       begin pick = K_A; pick_ok = 1'b1; end
            else if (b_on)                       begin pick = K_B; pick_ok = 1'b1; end
        end
    end

    reg [3:0] dv, da, db;                   // (blocking) words given out this cycle
    always @(posedge clk) begin
        wnext    <= 1'b0;
        rvalid   <= 1'b0;
        v_rvalid <= 1'b0;
        a_rvalid <= 1'b0;
        b_rvalid <= 1'b0;
        dv = 0; da = 0; db = 0;
        if (m_cmd_valid && m_cmd_ready) m_cmd_valid <= 1'b0;

        // the cache's request, and its words to write
        if (start) begin
            pend <= 1'b1;
            p_a  <= addr;
            p_we <= we;
            if (we) wbuf[0] <= wdata;
            fc   <= 4'd0;
            if (we) c_fill <= 1'b1;
        end
        if (c_fill) begin
            fc <= fc + 4'd1;
            if (fc < 4'd7) wnext <= 1'b1;
            if (fc >= 4'd3 && fc <= 4'd9) wbuf[fc - 4'd2] <= wdata;
            if (fc == 4'd9) c_fill <= 1'b0;
        end

        // the runs' requests
        if (v_req && !v_busy) begin v_on <= 1'b1; v_wa <= v_addr; v_left <= v_len; end
        if (a_req && !a_busy) begin a_on <= 1'b1; a_wa <= a_addr; a_left <= a_len; end
        if (b_req && !b_busy) begin b_on <= 1'b1; b_wa <= b_addr; b_left <= b_len; b_wr <= b_we; end

        // the next command
        if (pick_ok) begin
            m_cmd_valid <= 1'b1;
            case (pick)
            K_C: begin
                m_cmd_we   <= p_we;
                m_cmd_addr <= {{(ADDR_W - AW){1'b0}}, p_a[AW-1:4], 4'd0};
                m_cmd_len  <= 8'd4;
                pend <= 1'b0;
                if (p_we) begin s_on <= 1'b1; s_k <= K_C; s_left <= 4'd4; s_i <= 2'd0; end
                else begin
                    tg[tw[4:0]] <= {K_C, 4'd4};
                    tw <= tw + 1'b1;
                    c_rd <= 1'b1;
                    ri <= 2'd0;
                end
            end
            K_V: begin
                m_cmd_we   <= 1'b0;
                m_cmd_addr <= {{(ADDR_W - RAW - 2){1'b0}}, v_wa, 2'b00};
                m_cmd_len  <= {4'd0, v_n};
                tg[tw[4:0]] <= {K_V, v_n};
                tw <= tw + 1'b1;
                v_wa <= v_wa + v_n;
                v_left <= v_left - v_n;
                if (v_left == {6'd0, v_n}) v_on <= 1'b0;
            end
            K_A: begin
                m_cmd_we   <= 1'b0;
                m_cmd_addr <= {{(ADDR_W - RAW - 2){1'b0}}, a_wa, 2'b00};
                m_cmd_len  <= {4'd0, a_n};
                tg[tw[4:0]] <= {K_A, a_n};
                tw <= tw + 1'b1;
                a_wa <= a_wa + a_n;
                a_left <= a_left - a_n;
                if (a_left == {6'd0, a_n}) a_on <= 1'b0;
            end
            default: begin
                m_cmd_we   <= b_wr;
                m_cmd_addr <= {{(ADDR_W - RAW - 2){1'b0}}, b_wa, 2'b00};
                m_cmd_len  <= {4'd0, b_n};
                if (b_wr) begin s_on <= 1'b1; s_k <= K_B; s_left <= b_n; end
                else begin
                    tg[tw[4:0]] <= {K_B, b_n};
                    tw <= tw + 1'b1;
                end
                b_wa <= b_wa + b_n;
                b_left <= b_left - b_n;
                if (b_left == {6'd0, b_n}) b_on <= 1'b0;
            end
            endcase
        end

        // a write command's words
        if (s_on && m_wr_ready) begin
            s_i <= s_i + 2'd1;
            s_left <= s_left - 4'd1;
            if (s_left == 4'd1) s_on <= 1'b0;
        end

        // the words read, to their clients
        if (m_rd_valid) begin
            case (tg[tr[4:0]][5:4])
            K_C: begin
                ro_d[32 * ri +: 32] <= m_rd_data;
                ri <= ri + 2'd1;
                if (ri == 2'd3) begin ro <= 4'd8; c_rd <= 1'b0; end
            end
            K_V: begin v_rdata <= m_rd_data; v_rvalid <= 1'b1; dv = 1; end
            K_A: begin a_rdata <= m_rd_data; a_rvalid <= 1'b1; da = 1; end
            default: begin b_rdata <= m_rd_data; b_rvalid <= 1'b1; db = 1; end
            endcase
            if (t_n + 4'd1 == tg[tr[4:0]][3:0]) begin
                t_n <= 4'd0;
                tr  <= tr + 1'b1;
            end else
                t_n <= t_n + 4'd1;
        end
        if (ro != 4'd0) begin               // the cache's line: a 16-bit word a cycle
            rdata  <= ro_d[16 * (4'd8 - ro) +: 16];
            rvalid <= 1'b1;
            ro     <= ro - 4'd1;
        end
        // the runs' words asked for and not given out yet
        v_out <= v_out + ((pick_ok && pick == K_V) ? v_n : 4'd0) - dv;
        a_out <= a_out + ((pick_ok && pick == K_A) ? a_n : 4'd0) - da;
        b_out <= b_out + ((pick_ok && pick == K_B && !b_wr) ? b_n : 4'd0) - db;

        if (rst) begin
            pend <= 1'b0; c_fill <= 1'b0; c_rd <= 1'b0; ro <= 4'd0;
            v_on <= 1'b0; a_on <= 1'b0; b_on <= 1'b0;
            v_out <= 0; a_out <= 0; b_out <= 0;
            s_on <= 1'b0; m_cmd_valid <= 1'b0;
            tw <= 0; tr <= 0; t_n <= 0;
        end
    end
endmodule
