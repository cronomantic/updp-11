// updp11_cache.v - Write-back cache in front of the SoC decoder
//
// See docs/soc.md section 6. Wishbone B4 pipelined slave towards the masters
// (CPU and debugger, behind their arbiter) and master towards the decoder:
//
//  - Physical addresses (PAW bits: 16, or 18, 22 or 23 with the mapping registers)
//    below TOP: cached memory, backed by the serial SRAM (updp11_sqi).
//    KB kilobytes (1 to 32, power of 2; 32 on the Tang boards), direct mapped,
//    16-byte lines (KB x 64 lines), write-back. A hit answers on the next
//    cycle and a new request can be accepted every cycle, like block RAM.
//  - From TOP up (ROM, I/O): passed to the decoder, one at a time.
//
// Stages: A accepts the request and reads tag and data from the blocks
// (synchronous read); B, on the next cycle, compares the tag. On a miss, the
// request accepted in that same cycle is held (N) and the bus stalls (stall
// always comes from a register) until the miss is resolved: write back the
// victim line if dirty, fetch the new one (a missed write is merged while
// fetching), answer and replay the held request. Responses always come out
// in order.
//
// At startup it sweeps all lines marking them invalid (it does not rely on
// initialising the blocks). The SRAM starts with undefined contents, like a
// real RAM.

module updp11_cache #(
    parameter            PAW = 16,          // physical address width: 16, or 18, 22 or 23 (with mapping)
    parameter [PAW-1:0]  TOP = 'o160000,    // first uncached address
    parameter            KB  = 8,           // size: 1, 2, 4, 8, 16 or 32 KB
    parameter            QAW = (PAW > 18) ? PAW : 18   // q_addr bits (not to be set)
) (
    input  wire        clk,
    input  wire        rst,

    // Slave (from the masters)
    input  wire        s_cyc_i,
    input  wire        s_stb_i,
    input  wire        s_we_i,
    input  wire [PAW-1:1] s_adr_i,
    input  wire        s_io_i,          // with mapping (PAW > 16): the address is I/O (uncached)
    input  wire [1:0]  s_sel_i,
    input  wire [15:0] s_dat_i,
    output reg  [15:0] s_dat_o,
    output reg         s_ack_o,
    output reg         s_err_o,
    output wire        s_stall_o,

    // Master (to the decoder: ROM, I/O)
    output reg         m_cyc_o,
    output reg         m_stb_o,
    output reg         m_we_o,
    output reg  [PAW-1:1] m_adr_o,
    output reg  [1:0]  m_sel_o,
    output reg  [15:0] m_dat_o,
    input  wire [15:0] m_dat_i,
    input  wire        m_ack_i,
    input  wire        m_err_i,
    input  wire        m_stall_i,

    // SRAM controller (updp11_sqi)
    input  wire        q_ready,
    input  wire        q_busy,
    output reg         q_start,
    output reg         q_we,
    output reg  [QAW-1:0] q_addr,       // byte address (18 bits, or PAW if more)
    output wire [15:0] q_wdata,
    input  wire        q_wnext,
    input  wire [15:0] q_rdata,
    input  wire        q_rvalid
);

    // Widths (with 8 KB: 13, 9 for the line, 3 for the tag, 12 for the word)
    localparam integer AW = $clog2(KB * 1024);  // byte address bits inside the cache
    localparam integer IW = AW - 4;             // line index
    localparam integer TW = PAW - AW;           // tag
    localparam integer DW = AW - 1;             // word in the data memory
    localparam integer XW = TW + 2;             // stored tag: {valid, dirty, tag}

    initial if (PAW != 16 && PAW != 18 && PAW != 22 && PAW != 23) begin
        $display("updp11_cache: PAW = %0d is not valid (16, 18, 22 or 23)", PAW);
        $finish;
    end
    initial if (KB < 1 || KB > 32 || (1 << $clog2(KB)) != KB) begin
        $display("updp11_cache: KB = %0d is not valid (1, 2, 4, 8, 16 or 32)", KB);
        $finish;
    end

    // -------------------------------------------------------------------
    // Memories: data (two byte banks) and tags, one per line
    // -------------------------------------------------------------------
    // The data go in banks of 2048 x 8, each one a block RAM 8 bits wide. As two
    // plain memories of 16384 x 8, Gowin makes them of blocks 1 bit wide, and on
    // the Tang Nano 20K those blocks now and then also wrote the data of the
    // previous write into the new row (docs/tang20k.md section 3; the test for the
    // board, sw/examples/cachetest.s)
    localparam integer BW = (DW > 11) ? 11 : DW;        // word in its bank
    localparam integer NB = 1 << (DW - BW);             // banks
    reg  [XW-1:0] tmem [0:(1 << IW) - 1];

    reg  [DW-1:0] d_ra, d_wa;
    reg  [IW-1:0] t_ra, t_wa;
    reg  [15:0]   d_wd;
    reg  [1:0]    d_we;
    reg  [XW-1:0] t_wd;
    reg           t_we;
    wire [15:0]   d_q;
    reg  [XW-1:0] t_q;
    wire          t_valid = t_q[TW + 1];
    wire          t_dirty = t_q[TW];
    wire [TW-1:0] t_tag   = t_q[TW-1:0];

    wire [4:0]    d_wb = d_wa >> BW;    // the bank written
    reg  [4:0]    d_rb;                 // and the one read
    wire [15:0]   bank_q [0:NB];        // the data read, through the banks up to each one
    genvar        g;
    generate for (g = 0; g < NB; g = g + 1) begin : bank
        reg [7:0] lo [0:(1 << BW) - 1];
        reg [7:0] hi [0:(1 << BW) - 1];
        reg [7:0] lo_q, hi_q;
        always @(posedge clk) begin
            if (d_we[0] && d_wb == g) lo[d_wa[BW-1:0]] <= d_wd[7:0];
            if (d_we[1] && d_wb == g) hi[d_wa[BW-1:0]] <= d_wd[15:8];
            lo_q <= lo[d_ra[BW-1:0]];
            hi_q <= hi[d_ra[BW-1:0]];
        end
        assign bank_q[g+1] = bank_q[g] | ({hi_q, lo_q} & {16{d_rb == g}});
    end endgenerate
    assign bank_q[0] = 16'd0;
    assign d_q = bank_q[NB];

    always @(posedge clk) begin
        d_rb <= d_ra >> BW;
        if (t_we) tmem[t_wa] <= t_wd;
        t_q <= tmem[t_ra];
    end

    // -------------------------------------------------------------------
    // State
    // -------------------------------------------------------------------
    localparam ST_INV = 4'd0, ST_RUN = 4'd1, ST_UNC = 4'd2, ST_MTAG = 4'd3, ST_MCHK = 4'd4,
               ST_WB0 = 4'd5, ST_WB = 4'd6, ST_RF0 = 4'd7, ST_RF = 4'd8, ST_DONE = 4'd9,
               ST_REPLAY = 4'd10;

    reg  [3:0]  st;
    reg         stall_r;
    assign s_stall_o = stall_r;

    // Request in stage B and the held one (N)
    reg         b_v, b_we, b_c;         // valid, write, cached
    reg  [PAW-1:1] b_adr;
    reg  [1:0]  b_sel;
    reg  [15:0] b_dat;
    reg         n_v, n_we, n_c;
    reg  [PAW-1:1] n_adr;
    reg  [1:0]  n_sel;
    reg  [15:0] n_dat;

    // Last two writes to the data memory: the write happens one cycle after
    // it is registered, so a read in the next two cycles does not see it yet
    // and it is forwarded (lw is the most recent)
    reg         lw_v, lw2_v;
    reg  [DW-1:0] lw_a, lw2_a;
    reg  [15:0] lw_d, lw2_d;
    reg  [1:0]  lw_s, lw2_s;

    reg  [IW:0] inv;                    // initial sweep (top bit: finished)
    reg  [2:0]  wi, ri;                 // word of the line being written / read
    reg  [15:0] rword;                  // requested word, fetched from the SRAM
    reg  [TW-1:0] vtag;
    reg         vdirty;

    wire        s_req    = s_cyc_i & s_stb_i;
    wire        accept   = s_req & ~stall_r;
    // With mapping (PAW > 16) the mapper says whether it is I/O (TOP is then
    // 760000): no need to compare the physical address, which comes from a mux
    wire        s_cached = (PAW > 16) ? !s_io_i : ({s_adr_i, 1'b0} < TOP);

    wire [IW-1:0] b_idx  = b_adr[AW-1:4];
    wire [2:0]    b_word = b_adr[3:1];
    wire [TW-1:0] b_tag  = b_adr[PAW-1:AW];
    wire          hit    = t_valid && (t_tag == b_tag);
    // Read data, including the previous cycle's write if it hit the same word
    wire        lw_hit  = lw_v  && (lw_a  == {b_idx, b_word});
    wire        lw2_hit = lw2_v && (lw2_a == {b_idx, b_word});
    wire [15:0] b_rd   = {(lw_hit  && lw_s[1])  ? lw_d[15:8]  :
                          (lw2_hit && lw2_s[1]) ? lw2_d[15:8] : d_q[15:8],
                          (lw_hit  && lw_s[0])  ? lw_d[7:0]   :
                          (lw2_hit && lw2_s[0]) ? lw2_d[7:0]  : d_q[7:0]};
    wire [15:0] b_wmix = {b_sel[1] ? b_dat[15:8] : b_rd[15:8], b_sel[0] ? b_dat[7:0] : b_rd[7:0]};

    assign q_wdata = d_q;               // victim write-back: word read from the data memory

    // Memory read addresses (combinational: the memories register them)
    always @* begin
        d_ra = s_adr_i[AW-1:1];
        t_ra = s_adr_i[AW-1:4];
        case (st)
        ST_MTAG, ST_MCHK, ST_WB0: begin d_ra = {b_idx, 3'd0}; t_ra = b_idx; end
        ST_WB:     d_ra = {b_idx, wi};
        ST_REPLAY: begin d_ra = n_adr[AW-1:1]; t_ra = n_adr[AW-1:4]; end
        default: ;
        endcase
    end

    always @(posedge clk) begin
        s_ack_o <= 1'b0;
        s_err_o <= 1'b0;
        d_we    <= 2'b00;
        t_we    <= 1'b0;
        q_start <= 1'b0;
        lw_v    <= 1'b0;
        lw2_v   <= lw_v;
        lw2_a   <= lw_a;
        lw2_d   <= lw_d;
        lw2_s   <= lw_s;
        if (rst) begin
            st      <= ST_INV;
            stall_r <= 1'b1;
            inv     <= {(IW + 1){1'b0}};
            b_v     <= 1'b0;
            n_v     <= 1'b0;
            m_cyc_o <= 1'b0;
            m_stb_o <= 1'b0;
        end else begin
            case (st)
            // ---- Initial sweep: every line invalid
            ST_INV: begin
                t_wa <= inv[IW-1:0]; t_wd <= {XW{1'b0}}; t_we <= !inv[IW];
                inv  <= inv + 1'b1;
                if (inv[IW]) begin st <= ST_RUN; stall_r <= 1'b0; end
            end

            // ---- Normal operation
            ST_RUN: begin
                // Stage B
                if (b_v && b_c) begin
                    if (hit) begin
                        s_ack_o <= 1'b1;
                        s_dat_o <= b_rd;
                        if (b_we) begin
                            d_wa <= {b_idx, b_word}; d_wd <= b_dat; d_we <= b_sel;
                            lw_v <= 1'b1; lw_a <= {b_idx, b_word}; lw_d <= b_dat; lw_s <= b_sel;
                            if (!t_dirty) begin t_wa <= b_idx; t_wd <= {2'b11, b_tag}; t_we <= 1'b1; end
                        end
                    end else begin
                        st      <= ST_MTAG;         // miss
                        stall_r <= 1'b1;
                    end
                end else if (b_v && !b_c) begin
                    st      <= ST_UNC;              // uncached: to the decoder
                    m_cyc_o <= 1'b1; m_stb_o <= 1'b1; m_we_o <= b_we;
                    m_adr_o <= b_adr; m_sel_o <= b_sel; m_dat_o <= b_dat;
                end
                // Stage A: accept (into B, or into N if B has not finished)
                if (accept) begin
                    if (b_v && b_c && !hit) begin
                        n_v <= 1'b1; n_we <= s_we_i; n_c <= s_cached;
                        n_adr <= s_adr_i; n_sel <= s_sel_i; n_dat <= s_dat_i;
                    end else begin
                        b_v <= 1'b1; b_we <= s_we_i; b_c <= s_cached;
                        b_adr <= s_adr_i; b_sel <= s_sel_i; b_dat <= s_dat_i;
                        if (!s_cached) stall_r <= 1'b1;     // uncached: one at a time
                    end
                end else if (!(b_v && b_c && !hit))
                    b_v <= 1'b0;
            end

            // ---- Uncached: wait for the decoder's response
            ST_UNC: begin
                if (m_stb_o && !m_stall_i) m_stb_o <= 1'b0;
                if (m_ack_i || m_err_i) begin
                    m_cyc_o <= 1'b0; m_stb_o <= 1'b0;
                    s_ack_o <= m_ack_i; s_err_o <= m_err_i; s_dat_o <= m_dat_i;
                    b_v     <= 1'b0;
                    st      <= ST_RUN;
                    stall_r <= 1'b0;
                end
            end

            // ---- Miss: reread the tag (the dirty bit may have changed)
            ST_MTAG: st <= ST_MCHK;                 // t_ra = index; d_ra = word 0
            ST_MCHK: begin
                vtag   <= t_tag;
                vdirty <= t_valid & t_dirty;
                if (q_ready && !q_busy)
                    st <= (t_valid & t_dirty) ? ST_WB0 : ST_RF0;
            end
            // Write back the victim: d_q holds word 0
            ST_WB0: begin
                q_start <= 1'b1; q_we <= 1'b1;
                q_addr  <= {vtag, b_idx, 4'b0000};          // zero-extended to QAW bits
                wi      <= 3'd0;
                st      <= ST_WB;
            end
            ST_WB: begin
                if (q_wnext) wi <= wi + 3'd1;       // taken: next one (d_q has it in 2 cycles)
                if (!q_busy && !q_start) st <= ST_RF0;
            end
            // Fetch the new line
            ST_RF0: begin
                q_start <= 1'b1; q_we <= 1'b0;
                q_addr  <= {b_tag, b_idx, 4'b0000};
                ri      <= 3'd0;
                st      <= ST_RF;
            end
            ST_RF: begin
                if (q_rvalid) begin
                    d_wa <= {b_idx, ri};
                    d_we <= 2'b11;
                    if (ri == b_word) begin
                        rword <= q_rdata;
                        d_wd  <= b_we ? {b_sel[1] ? b_dat[15:8] : q_rdata[15:8],
                                         b_sel[0] ? b_dat[7:0]  : q_rdata[7:0]} : q_rdata;
                    end else
                        d_wd <= q_rdata;
                    ri <= ri + 3'd1;
                end
                if (!q_busy && !q_start) begin
                    t_wa <= b_idx; t_wd <= {1'b1, b_we, b_tag}; t_we <= 1'b1;
                    st   <= ST_DONE;
                end
            end
            // Answer the missed request and continue with the held one
            ST_DONE: begin
                s_ack_o <= 1'b1;
                s_dat_o <= rword;
                b_v     <= 1'b0;
                if (n_v) st <= ST_REPLAY;               // reread for N
                else begin st <= ST_RUN; stall_r <= 1'b0; end
            end
            ST_REPLAY: begin
                b_v <= 1'b1; b_we <= n_we; b_c <= n_c;
                b_adr <= n_adr; b_sel <= n_sel; b_dat <= n_dat;
                n_v <= 1'b0;
                st  <= ST_RUN;
                stall_r <= !n_c;                        // uncached: one at a time
            end

            default: st <= ST_RUN;
            endcase
        end
    end

endmodule
