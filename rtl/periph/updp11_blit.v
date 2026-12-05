// updp11_blit.v - The 2D GPU's blitter: a command FIFO and the engine that
// draws into the VRAM (inside updp11_gpu)
//
// See docs/gpu.md section 5 (and sim/gpu_ref.py, the reference: the same
// commands, word for word). The VRAM is 2048 x 1024 bytes from word address
// VBASE of the SDRAM, reached through the controller's blitter port (runs of
// 32-bit words, write byte masks).
//
// The FIFO: 1024 words (push: from the CMD register; free: what is left). The
// engine takes a header word, its parameters, and runs the command:
//   - FILL, BLIT, WRITE, and TILEMAP through BLITs of its tiles, by rows: for
//     each row, the source (a VRAM run read, or FIFO words for WRITE) goes into
//     a row buffer of 4 byte lanes; then a generator makes the destination's
//     words (the clipped span, word-aligned in the VRAM), each byte from the
//     buffer (shifted, flipped) or the fill colour, its mask set where the
//     byte is outside the span or transparent (colour 0 with T), into a small
//     queue the controller takes from (b_wnext) one a cycle.
//   - LINE (Bresenham) and PSET: one-word writes with one byte unmasked.
//   - DMAIN and DMAOUT: by rows too, between the VRAM and the CPU's RAM (w x h
//     bytes one after the other from a physical address), through a Wishbone
//     master of 16-bit words (dma_*), one word at a time with a free cycle
//     between two, so that the CPU gets the bus too. DMAIN: the row's words
//     from the RAM into the row buffer, then as WRITE. DMAOUT: the VRAM row
//     into the row buffer, then word by word to the RAM (byte selects at the
//     ends); not clipped.
//   - CLIP, SHOW, WAITVBL, FENCE: registers and events.
// Destination x and y are signed 16-bit numbers, clipped to CLIP (or, in a
// TILEMAP, to CLIP and the destination rectangle).

module updp11_blit #(
    parameter [20:0] VBASE = 21'h180000
) (
    input  wire        clk,
    input  wire        rst,

    // The FIFO's input
    input  wire        push,
    input  wire [15:0] push_d,
    output wire [10:0] free,                // words free (0-1024)
    output wire        empty,
    output wire        busy,                // a command runs, or there are words waiting

    // Events
    input  wire        frame_go,            // (WAITVBL) the frame starts
    output reg         show,                // SHOW: x, y
    output reg  [10:0] show_x,
    output reg  [9:0]  show_y,
    output reg         fence,               // FENCE: its label
    output reg  [15:0] fence_l,

    // The SDRAM controller's blitter port
    output reg         b_req,
    output reg         b_we,
    output reg  [20:0] b_addr,
    output reg  [9:0]  b_len,
    input  wire        b_busy,
    output wire [31:0] b_wdata,
    output wire [3:0]  b_wmask,
    input  wire        b_wnext,
    input  wire [31:0] b_rdata,
    input  wire        b_rvalid,

    // The DMA: a Wishbone B4 pipelined master, physical addresses of the CPU's RAM
    output reg         dma_cyc,
    output reg         dma_stb,
    output reg         dma_we,
    output reg  [22:1] dma_adr,
    output reg  [1:0]  dma_sel,
    output reg  [15:0] dma_dat_o,
    input  wire [15:0] dma_dat_i,
    input  wire        dma_ack,
    input  wire        dma_err,
    input  wire        dma_stall
);

    // ------------------------------------------------------------------ FIFO
    reg  [15:0] fm [0:1023];
    reg  [10:0] wp, rp;                     // (one bit more: full and empty)
    reg  [15:0] fq;
    wire [10:0] used = wp - rp;
    assign free  = 11'd1024 - used;
    assign empty = (used == 11'd0);
    always @(posedge clk)
        if (push && used != 11'd1024)
            fm[wp[9:0]] <= push_d;
    always @(posedge clk)
        fq <= fm[rp[9:0]];
    // Taking a word: take is asked in a cycle with a word there; the word is in
    // fq the next cycle (got)
    reg         take, got;

    // ------------------------------------------------------------- Commands
    localparam C_NOP = 8'h00, C_CLIP = 8'h01, C_FILL = 8'h02, C_BLIT = 8'h03, C_LINE = 8'h04,
               C_PSET = 8'h05, C_TMAP = 8'h06, C_WRITE = 8'h07, C_SHOW = 8'h0A,
               C_WVBL = 8'h0B, C_FENCE = 8'h0C, C_DMAIN = 8'h08, C_DMAOUT = 8'h09;
    function [3:0] npar(input [7:0] op);
        case (op)
        8'h01: npar = 4;  8'h02: npar = 5;  8'h03: npar = 6;  8'h04: npar = 5;
        8'h05: npar = 3;  8'h06: npar = 10; 8'h07: npar = 4;  8'h08: npar = 6;
        8'h09: npar = 6;  8'h0A: npar = 2;  8'h0C: npar = 1;
        default: npar = 0;
        endcase
    endfunction

    localparam S_IDLE = 5'd0, S_HDR = 5'd1, S_PAR = 5'd2, S_EXEC = 5'd3, S_WVBL = 5'd4,
               S_ROW = 5'd5, S_RD = 5'd6, S_RDW = 5'd7, S_FIF = 5'd8, S_GEN = 5'd9,
               S_WR = 5'd10, S_WRW = 5'd11, S_NEXT = 5'd12, S_PIX = 5'd13, S_PIXW = 5'd14,
               S_LINE = 5'd15, S_TM = 5'd16, S_TMR = 5'd17, S_TMW = 5'd18, S_TMN = 5'd19,
               S_DRD = 5'd20, S_DRDW = 5'd21, S_DGAP = 5'd22, S_DO1 = 5'd23, S_DO2 = 5'd24,
               S_DO3 = 5'd25, S_DOG = 5'd26;
    reg  [4:0]  st;
    reg  [7:0]  op, opt;
    reg  [3:0]  k, n;
    reg  [15:0] p [0:9];

    reg  [10:0] cx0, cx1;                   // CLIP
    reg  [9:0]  cy0, cy1;
    reg  signed [17:0] ex0, ex1, ey0, ey1;  // the engine's clip (CLIP, or with the TILEMAP rectangle)

    assign busy = (st != S_IDLE) || !empty;

    // ---- The row engine's job
    localparam M_FILL = 2'd0, M_VRAM = 2'd1, M_FIFO = 2'd2, M_DMA = 2'd3;
    reg  [1:0]  mode;
    reg         dout;                       // DMAOUT: the rows go to the RAM
    reg  [22:0] da;                         // DMA: the row's first byte in the RAM
    reg  [21:0] dwa;                        // DMA: the word
    reg  [11:0] dk;                         // DMAOUT: the word's first byte in the row buffer
    reg  signed [13:0] db;                  // DMAOUT: the word's first byte in the row
    reg  [7:0]  colour;
    reg         tr, fh, fv;
    reg  [10:0] sx;                         // source (VRAM)
    reg  [9:0]  sy;
    reg  signed [17:0] dx, dy;              // destination
    reg  [11:0] w;                          // (up to 2048)
    reg  [10:0] h;                          // (up to 1024)
    reg  [10:0] i;                          // the row
    reg         in_tm;                      // the rows are a TILEMAP tile's

    // this row
    wire signed [17:0] ry  = dy + $signed({7'd0, i});
    wire signed [17:0] xe  = dx + $signed({6'd0, w}) - 18'sd1;
    wire signed [17:0] ra  = (dx > ex0) ? dx : ex0;
    wire signed [17:0] rb  = (xe < ex1) ? xe : ex1;
    wire        rvalid_row = (w != 12'd0) && (ry >= ey0) && (ry <= ey1) && (ra <= rb);
    wire [10:0] srow = fv ? (h - 11'd1 - i) : i;
    wire [20:0] slin = {((sy + srow[9:0]) & 10'h3FF), 11'd0} + {10'd0, sx};
    reg  [1:0]  base;                       // the source's first byte in the buffer
    reg  [10:0] a, b;                       // the row's span (clipped, 0-2047)
    reg  [9:0]  q, q1;                      // the words to write: q to q1 (in the line)
    reg  [10:0] nw, cnt;                    // words read / taken (up to 1025: a DMA row)
    reg  [10:0] wq;                         // the row buffer's word being filled
    wire [11:0] srcw = ({10'd0, sx[1:0]} + w + 12'd3) >> 2;    // words of a source row (1-513)
    wire [11:0] dwords = ({11'd0, da[0]} + w + 12'd1) >> 1;    // DMA: RAM words of a row (1-1025)
    wire [11:0] fwords = (w + 12'd1) >> 1;                      // WRITE: FIFO words of a row (1-1024)

    // ---- The row buffer: four byte lanes
    reg  [7:0]  ln0 [0:1023], ln1 [0:1023], ln2 [0:1023], ln3 [0:1023];
    reg  [3:0]  lwe;
    reg  [9:0]  lwa;
    reg  [31:0] lwd;
    always @(posedge clk) begin
        if (lwe[0]) ln0[lwa] <= lwd[7:0];
        if (lwe[1]) ln1[lwa] <= lwd[15:8];
        if (lwe[2]) ln2[lwa] <= lwd[23:16];
        if (lwe[3]) ln3[lwa] <= lwd[31:24];
    end

    // ---- The generator: the destination's words into a queue of 4
    reg  [35:0] gq [0:3];                   // {mask, data}
    reg  [1:0]  gh, gt;
    reg  [2:0]  gn;                         // in the queue
    reg         g1;                         // a word in stage 1
    reg         gon;                        // generating
    reg  [9:0]  gq_q;                       // the next word (in the line)
    assign {b_wmask, b_wdata} = gq[gh];

    // stage 0: the four bytes of word gq_q: where in the buffer, whether inside
    wire [12:0] gx  = {1'b0, gq_q, 2'b00};
    wire signed [17:0] rel0 = $signed({5'd0, gx}) - dx;
    wire signed [17:0] s0   = fh ? ($signed({6'd0, w}) - 18'sd1 - rel0) : rel0;
    wire [11:0] bi0 = s0[11:0] + {10'd0, base};
    reg  [3:0]  ins;
    integer     j;
    always @*
        for (j = 0; j < 4; j = j + 1)
            ins[j] = ({2'b00, gx} + j >= {7'd0, a}) && ({2'b00, gx} + j <= {7'd0, b});
    // each lane: which byte j it gives, and its address
    function [11:0] lidx(input [11:0] b0, input fl, input [1:0] lane);
        reg [1:0] jj;
        begin
            jj   = fl ? (b0[1:0] - lane) : (lane - b0[1:0]);
            lidx = fl ? (b0 - {10'd0, jj}) : (b0 + {10'd0, jj});
        end
    endfunction
    wire        do_rd = (st == S_DO1);      // DMAOUT reads a word's two bytes
    wire [11:0] bix = do_rd ? dk : bi0;
    wire        flx = do_rd ? 1'b0 : fh;
    wire [11:0] la0 = lidx(bix, flx, 2'd0), la1 = lidx(bix, flx, 2'd1),
                la2 = lidx(bix, flx, 2'd2), la3 = lidx(bix, flx, 2'd3);
    reg  [7:0]  lq0, lq1, lq2, lq3;
    reg  [1:0]  g_b0;                       // stage 1: bi0's lane, and what goes with it
    reg  [3:0]  g_ins;
    wire        g_go = gon && (gq_q <= q1) && ({1'b0, gn} + {2'b00, g1} < 3'd4);
    always @(posedge clk)
        if (g_go || do_rd) begin
            lq0 <= ln0[la0[11:2]]; lq1 <= ln1[la1[11:2]];
            lq2 <= ln2[la2[11:2]]; lq3 <= ln3[la3[11:2]];
        end
    // stage 1: the bytes in order, the mask
    function [7:0] lane_byte(input [1:0] l, input [7:0] b0_, input [7:0] b1_, input [7:0] b2_,
                             input [7:0] b3_);
        case (l)
        2'd0: lane_byte = b0_; 2'd1: lane_byte = b1_; 2'd2: lane_byte = b2_; default: lane_byte = b3_;
        endcase
    endfunction
    reg  [31:0] g_d;
    reg  [3:0]  g_m;
    integer     jj2;
    reg  [7:0]  bt;
    always @* begin
        for (jj2 = 0; jj2 < 4; jj2 = jj2 + 1) begin
            bt = (mode == M_FILL) ? colour :
                 lane_byte(fh ? (g_b0 - jj2[1:0]) : (g_b0 + jj2[1:0]), lq0, lq1, lq2, lq3);
            g_d[8 * jj2 +: 8] = bt;
            g_m[jj2] = !g_ins[jj2] || (tr && mode != M_FILL && bt == 8'd0);
        end
    end

    always @(posedge clk) begin
        if (rst || !gon) begin
            g1 <= 1'b0;
        end else begin
            g1 <= g_go;
            if (g_go) begin
                g_b0  <= bi0[1:0];
                g_ins <= ins;
            end
        end
        // the next word: from the span's first (S_GEN), on by one
        if (st == S_GEN)
            gq_q <= q;
        else if (g_go && !rst && gon)
            gq_q <= gq_q + 10'd1;
    end

    // ---- Bresenham (LINE)
    reg  signed [17:0] lx, ly, lx1, ly1, ldx, ldy, lerr;
    reg  signed [1:0]  lsx, lsy;
    wire signed [18:0] le2 = {lerr, 1'b0};
    // LINE's start, from its parameters
    wire signed [17:0] l_x0 = $signed({{2{p[0][15]}}, p[0]}), l_y0 = $signed({{2{p[1][15]}}, p[1]});
    wire signed [17:0] l_x1 = $signed({{2{p[2][15]}}, p[2]}), l_y1 = $signed({{2{p[3][15]}}, p[3]});
    wire signed [17:0] l_dx = (l_x1 > l_x0) ? l_x1 - l_x0 : l_x0 - l_x1;
    wire signed [17:0] l_dy = (l_y1 > l_y0) ? l_y1 - l_y0 : l_y0 - l_y1;
    reg  signed [17:0] px, py;              // the pixel (PSET, LINE)
    wire        pin = (px >= $signed({7'd0, cx0})) && (px <= $signed({7'd0, cx1})) &&
                      (py >= $signed({8'd0, cy0})) && (py <= $signed({8'd0, cy1}));
    reg         pline;                      // the pixel is a LINE's

    // ---- TILEMAP
    reg  [4:0]  ts;                         // 8 or 16
    reg  [10:0] tmx, tshx;
    reg  [9:0]  tmy, tshy;
    reg  signed [17:0] tdx, tdy;
    reg  [15:0] tox, toy;
    reg  [12:0] tr0, tc, tc0, tr1, tc1;     // map rows and columns
    reg  [63:0] te;                         // the entry's two words
    reg  [1:0]  tw;
    wire [20:0] tlin = {((tmy + tr0[9:0]) & 10'h3FF), 11'd0} + {10'd0, tmx} + {7'd0, tc, 1'b0};
    wire [15:0] tent = te[{tlin[1:0], 3'b000} +: 16];
    wire [9:0]  tn = tent[9:0];

    // ---------------------------------------------------------------- The engine
    always @(posedge clk) begin
        take  <= 1'b0;
        got   <= take;
        b_req <= 1'b0;
        show  <= 1'b0;
        fence <= 1'b0;
        lwe   <= 4'b0000;
        if (take)
            rp <= rp + 11'd1;
        if (push && used != 11'd1024)
            wp <= wp + 11'd1;
        // the generator's queue
        if (g1) begin
            gq[gt] <= {g_m, g_d};
            gt <= gt + 2'd1;
        end
        gn <= gn + {2'b00, g1} - {2'b00, b_wnext};
        if (b_wnext)
            gh <= gh + 2'd1;

        if (rst) begin
            st <= S_IDLE;
            wp <= 11'd0; rp <= 11'd0;
            take <= 1'b0; got <= 1'b0;
            cx0 <= 11'd0; cy0 <= 10'd0; cx1 <= 11'd2047; cy1 <= 10'd1023;
            gon <= 1'b0; gh <= 2'd0; gt <= 2'd0; gn <= 3'd0;
            in_tm <= 1'b0; dout <= 1'b0;
            dma_cyc <= 1'b0; dma_stb <= 1'b0;
        end else case (st)
        S_IDLE: if (!empty && !take) begin
            take <= 1'b1;
            st   <= S_HDR;
        end
        S_HDR: if (got) begin
            op  <= fq[7:0];
            opt <= fq[15:8];
            n   <= npar(fq[7:0]);
            k   <= 4'd0;
            st  <= (npar(fq[7:0]) == 4'd0) ? S_EXEC : S_PAR;
        end
        S_PAR: begin
            if (!take && !got && !empty)
                take <= 1'b1;
            if (got) begin
                p[k] <= fq;
                k    <= k + 4'd1;
                if (k + 4'd1 == n)
                    st <= S_EXEC;
            end
        end

        S_EXEC: begin
            st <= S_IDLE;
            ex0 <= {7'd0, cx0}; ex1 <= {7'd0, cx1}; ey0 <= {8'd0, cy0}; ey1 <= {8'd0, cy1};
            case (op)
            C_CLIP: begin
                cx0 <= p[0][10:0]; cy0 <= p[1][9:0]; cx1 <= p[2][10:0]; cy1 <= p[3][9:0];
            end
            C_SHOW: begin
                show <= 1'b1; show_x <= p[0][10:0]; show_y <= p[1][9:0];
            end
            C_FENCE: begin
                fence <= 1'b1; fence_l <= p[0];
            end
            C_WVBL: st <= S_WVBL;
            C_PSET: begin
                px <= $signed({{2{p[0][15]}}, p[0]}); py <= $signed({{2{p[1][15]}}, p[1]});
                colour <= p[2][7:0]; pline <= 1'b0;
                st <= S_PIX;
            end
            C_LINE: begin
                px <= l_x0; py <= l_y0; lx1 <= l_x1; ly1 <= l_y1;
                ldx <= l_dx; ldy <= -l_dy;
                lsx <= (l_x0 < l_x1) ? 2'sd1 : -2'sd1;
                lsy <= (l_y0 < l_y1) ? 2'sd1 : -2'sd1;
                lerr <= l_dx - l_dy;
                colour <= p[4][7:0]; pline <= 1'b1;
                st <= S_PIX;
            end
            C_FILL: begin
                mode <= M_FILL; tr <= 1'b0; fh <= 1'b0; fv <= 1'b0; dout <= 1'b0;
                dx <= $signed({{2{p[0][15]}}, p[0]}); dy <= $signed({{2{p[1][15]}}, p[1]});
                w  <= (p[2] > 16'd2048) ? 12'd2048 : p[2][11:0];
                h  <= (p[3] > 16'd1024) ? 11'd1024 : p[3][10:0];
                colour <= p[4][7:0];
                i <= 11'd0; in_tm <= 1'b0;
                st <= S_ROW;
            end
            C_BLIT: begin
                mode <= M_VRAM; tr <= opt[0]; fh <= opt[1]; fv <= opt[2]; dout <= 1'b0;
                sx <= p[0][10:0]; sy <= p[1][9:0];
                dx <= $signed({{2{p[2][15]}}, p[2]}); dy <= $signed({{2{p[3][15]}}, p[3]});
                w  <= (p[4] > 16'd2048) ? 12'd2048 : p[4][11:0];
                h  <= (p[5] > 16'd1024) ? 11'd1024 : p[5][10:0];
                i <= 11'd0; in_tm <= 1'b0;
                st <= S_ROW;
            end
            C_WRITE: begin
                mode <= M_FIFO; tr <= 1'b0; fh <= 1'b0; fv <= 1'b0; dout <= 1'b0;
                dx <= $signed({{2{p[0][15]}}, p[0]}); dy <= $signed({{2{p[1][15]}}, p[1]});
                w  <= (p[2] > 16'd2048) ? 12'd2048 : p[2][11:0];
                h  <= (p[3] > 16'd1024) ? 11'd1024 : p[3][10:0];
                i <= 11'd0; in_tm <= 1'b0;
                st <= S_ROW;
            end
            C_TMAP: begin
                ts   <= opt[0] ? 5'd16 : 5'd8;
                tmx  <= p[0][10:0]; tmy <= p[1][9:0]; tshx <= p[2][10:0]; tshy <= p[3][9:0];
                tdx  <= $signed({{2{p[4][15]}}, p[4]}); tdy <= $signed({{2{p[5][15]}}, p[5]});
                tox  <= p[8]; toy <= p[9];
                tr0  <= opt[0] ? p[9][15:4] : p[9][15:3];
                tc0  <= opt[0] ? p[8][15:4] : p[8][15:3];
                tc   <= opt[0] ? p[8][15:4] : p[8][15:3];
                tr1  <= opt[0] ? ((p[9] + p[7] - 16'd1) >> 4) : ((p[9] + p[7] - 16'd1) >> 3);
                tc1  <= opt[0] ? ((p[8] + p[6] - 16'd1) >> 4) : ((p[8] + p[6] - 16'd1) >> 3);
                // the engine's clip: CLIP and the rectangle
                ex0 <= ($signed({{2{p[4][15]}}, p[4]}) > $signed({7'd0, cx0})) ?
                       $signed({{2{p[4][15]}}, p[4]}) : $signed({7'd0, cx0});
                ey0 <= ($signed({{2{p[5][15]}}, p[5]}) > $signed({8'd0, cy0})) ?
                       $signed({{2{p[5][15]}}, p[5]}) : $signed({8'd0, cy0});
                ex1 <= ($signed({{2{p[4][15]}}, p[4]}) + $signed({2'b00, p[6]}) - 18'sd1 <
                        $signed({7'd0, cx1})) ?
                       $signed({{2{p[4][15]}}, p[4]}) + $signed({2'b00, p[6]}) - 18'sd1 :
                       $signed({7'd0, cx1});
                ey1 <= ($signed({{2{p[5][15]}}, p[5]}) + $signed({2'b00, p[7]}) - 18'sd1 <
                        $signed({8'd0, cy1})) ?
                       $signed({{2{p[5][15]}}, p[5]}) + $signed({2'b00, p[7]}) - 18'sd1 :
                       $signed({8'd0, cy1});
                in_tm <= 1'b1; dout <= 1'b0;
                st <= (p[6] == 16'd0 || p[7] == 16'd0) ? S_IDLE : S_TM;
            end
            C_DMAIN: begin                  // the RAM to the VRAM, as WRITE
                mode <= M_DMA; tr <= 1'b0; fh <= 1'b0; fv <= 1'b0; dout <= 1'b0;
                da <= {p[1][6:0], p[0]};
                dx <= $signed({{2{p[2][15]}}, p[2]}); dy <= $signed({{2{p[3][15]}}, p[3]});
                w  <= (p[4] > 16'd2048) ? 12'd2048 : p[4][11:0];
                h  <= (p[5] > 16'd1024) ? 11'd1024 : p[5][10:0];
                i <= 11'd0; in_tm <= 1'b0;
                st <= S_ROW;
            end
            C_DMAOUT: begin                 // the VRAM to the RAM: source rows as BLIT's
                mode <= M_VRAM; tr <= 1'b0; fh <= 1'b0; fv <= 1'b0; dout <= 1'b1;
                da <= {p[1][6:0], p[0]};
                sx <= p[2][10:0]; sy <= p[3][9:0];
                w  <= (p[4] > 16'd2048) ? 12'd2048 : p[4][11:0];
                h  <= (p[5] > 16'd1024) ? 11'd1024 : p[5][10:0];
                i <= 11'd0; in_tm <= 1'b0;
                st <= S_ROW;
            end
            default: ;                      // NOP, unknown
            endcase
        end

        S_WVBL: if (frame_go)
            st <= S_IDLE;

        // ---- A row: its span; the source
        S_ROW: begin
            if (i == h) begin
                st <= in_tm ? S_TMN : S_IDLE;
            end else begin
                a    <= ra[10:0];
                b    <= rb[10:0];
                q    <= ra[11:2];
                q1   <= rb[11:2];
                base <= (mode == M_VRAM) ? sx[1:0] : 2'd0;
                cnt  <= 11'd0;
                wq   <= 11'd0;
                if (mode == M_VRAM && (rvalid_row || (dout && w != 12'd0))) begin
                    b_req  <= 1'b1;
                    b_we   <= 1'b0;
                    b_addr <= VBASE + {2'b00, slin[20:2]};
                    b_len  <= srcw[9:0];
                    st     <= S_RD;
                end else if (mode == M_FIFO) begin
                    nw <= fwords[10:0];
                    st <= S_FIF;
                end else if (mode == M_DMA && rvalid_row) begin
                    base <= {1'b0, da[0]};
                    dwa  <= da[22:1];
                    nw   <= dwords[10:0];
                    st   <= S_DRD;
                end else if (mode == M_FILL && rvalid_row)
                    st <= S_GEN;
                else begin
                    i  <= i + 11'd1;
                    da <= da + {11'd0, w};
                end
            end
        end
        S_RD: st <= S_RDW;                  // (the request goes in)
        S_RDW: begin
            if (b_rvalid) begin
                lwe <= 4'b1111;
                lwa <= wq[9:0];
                lwd <= b_rdata;
                wq  <= wq + 11'd1;
            end
            if (!b_busy && !b_rvalid) begin
                st <= dout ? S_DO1 : S_GEN;
                // DMAOUT: the first word of the RAM and its first byte in the buffer
                dwa <= da[22:1];
                dk  <= {10'd0, sx[1:0]} - {11'd0, da[0]};
                db  <= -$signed({13'd0, da[0]});
                nw  <= dwords[10:0];
            end
        end
        // ---- DMAIN: the row's words from the RAM, one at a time
        S_DRD: begin
            dma_cyc <= 1'b1; dma_stb <= 1'b1; dma_we <= 1'b0; dma_sel <= 2'b11;
            dma_adr <= dwa;
            st      <= S_DRDW;
        end
        S_DRDW: begin
            if (dma_stb && !dma_stall)
                dma_stb <= 1'b0;
            if (dma_ack || dma_err) begin
                dma_cyc <= 1'b0;
                lwe <= wq[0] ? 4'b1100 : 4'b0011;
                lwa <= wq[10:1];
                lwd <= {dma_dat_i, dma_dat_i};
                wq  <= wq + 11'd1;
                cnt <= cnt + 11'd1;
                dwa <= dwa + 22'd1;
                st  <= (cnt + 11'd1 == nw) ? S_GEN : S_DGAP;
            end
        end
        S_DGAP: st <= S_DRD;                // (a free cycle: the CPU's)
        // ---- DMAOUT: the row buffer to the RAM, word by word
        S_DO1: st <= S_DO2;                 // (the two bytes are read: do_rd)
        S_DO2: begin
            dma_cyc <= 1'b1; dma_stb <= 1'b1; dma_we <= 1'b1;
            dma_adr <= dwa;
            dma_sel <= {(db + 14'sd1 >= 0) && (db + 14'sd1 < $signed({2'b00, w})),
                        (db >= 0) && (db < $signed({2'b00, w}))};
            dma_dat_o <= {lane_byte(dk[1:0] + 2'd1, lq0, lq1, lq2, lq3),
                          lane_byte(dk[1:0], lq0, lq1, lq2, lq3)};
            st <= S_DO3;
        end
        S_DO3: begin
            if (dma_stb && !dma_stall)
                dma_stb <= 1'b0;
            if (dma_ack || dma_err) begin
                dma_cyc <= 1'b0;
                dwa <= dwa + 22'd1;
                dk  <= dk + 12'd2;
                db  <= db + 14'sd2;
                cnt <= cnt + 11'd1;
                st  <= (cnt + 11'd1 == nw) ? S_NEXT : S_DOG;
            end
        end
        S_DOG: st <= S_DO1;
        S_FIF: begin                        // WRITE: the row's words from the FIFO
            if (cnt == nw && !take && !got)
                st <= rvalid_row ? S_GEN : S_NEXT;
            else if (!take && !got && !empty && cnt != nw)
                take <= 1'b1;
            if (got) begin
                lwe <= wq[0] ? 4'b1100 : 4'b0011;
                lwa <= wq[10:1];
                lwd <= {fq, fq};
                wq  <= wq + 11'd1;
                cnt <= cnt + 11'd1;
            end
        end
        // ---- The destination: generate into the queue, then the write run
        S_GEN: begin                        // (gq_q <= q: in the generator's block)
            gon  <= 1'b1;
            st   <= S_WR;
        end
        S_WR: if (gn + {2'b00, g1} >= ((q1 - q + 10'd1 < 10'd4) ? q1 - q + 10'd1 : 10'd4)) begin
            b_req  <= 1'b1;
            b_we   <= 1'b1;
            b_addr <= VBASE + {ry[9:0], 9'd0} + {11'd0, q};
            b_len  <= q1 - q + 10'd1;
            st     <= S_WRW;
        end
        S_WRW: if (!b_req && !b_busy) begin
            gon <= 1'b0;
            st  <= S_NEXT;
        end
        S_NEXT: begin
            i  <= i + 11'd1;
            da <= da + {11'd0, w};
            st <= S_ROW;
        end

        // ---- One pixel: PSET, a LINE's
        S_PIX: if (pin) begin
            gq[gt] <= {~(4'b0001 << px[1:0]), {4{colour}}};
            gt     <= gt + 2'd1;
            gn     <= gn + 3'd1;
            b_req  <= 1'b1;
            b_we   <= 1'b1;
            b_addr <= VBASE + {py[9:0], 9'd0} + {11'd0, px[10:2]};
            b_len  <= 10'd1;
            st     <= S_PIXW;
        end else
            st <= pline ? S_LINE : S_IDLE;
        S_PIXW: if (!b_req && !b_busy)
            st <= pline ? S_LINE : S_IDLE;
        S_LINE: begin                       // after a pixel: the end, or one step
            if (px == lx1 && py == ly1)
                st <= S_IDLE;
            else begin
                if (le2 >= $signed({ldy[17], ldy})) px <= px + lsx;
                if (le2 <= $signed({ldx[17], ldx})) py <= py + lsy;
                lerr <= lerr + ((le2 >= $signed({ldy[17], ldy})) ? ldy : 18'sd0)
                             + ((le2 <= $signed({ldx[17], ldx})) ? ldx : 18'sd0);
                st <= S_PIX;
            end
        end

        // ---- TILEMAP: each tile in the rectangle, a BLIT
        S_TM: begin                         // the entry: two words from the map
            b_req  <= 1'b1;
            b_we   <= 1'b0;
            b_addr <= VBASE + {2'b00, tlin[20:2]};
            b_len  <= 10'd2;
            tw     <= 2'd0;
            st     <= S_TMR;
        end
        S_TMR: st <= S_TMW;
        S_TMW: begin
            if (b_rvalid) begin
                if (tw == 2'd0) te[31:0] <= b_rdata; else te[63:32] <= b_rdata;
                tw <= tw + 2'd1;
            end
            if (!b_busy && !b_rvalid) begin
                mode <= M_VRAM;
                tr <= tent[12]; fh <= tent[10]; fv <= tent[11];
                sx <= tshx + (ts == 5'd16 ? {2'b00, tn[4:0], 4'd0} : {3'b000, tn[4:0], 3'd0});
                sy <= tshy + (ts == 5'd16 ? {1'b0, tn[9:5], 4'd0} : {2'b00, tn[9:5], 3'd0});
                dx <= tdx + (ts == 5'd16 ? $signed({1'b0, tc, 4'd0}) : $signed({2'b00, tc, 3'd0}))
                          - $signed({2'b00, tox});
                dy <= tdy + (ts == 5'd16 ? $signed({1'b0, tr0, 4'd0}) : $signed({2'b00, tr0, 3'd0}))
                          - $signed({2'b00, toy});
                w  <= {7'd0, ts};
                h  <= {6'd0, ts};
                i  <= 11'd0;
                st <= S_ROW;
            end
        end
        S_TMN: begin                        // the next tile
            if (tc == tc1) begin
                tc <= tc0;
                if (tr0 == tr1)
                    st <= S_IDLE;
                else begin
                    tr0 <= tr0 + 13'd1;
                    st  <= S_TM;
                end
            end else begin
                tc <= tc + 13'd1;
                st <= S_TM;
            end
        end
        default: st <= S_IDLE;
        endcase
    end

endmodule
