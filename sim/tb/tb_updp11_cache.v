// tb_updp11_cache.v - Write-back cache + SQI controller + 23AA02M model
//
// A random pipelined Wishbone master (back-to-back requests or with gaps,
// word and byte writes) against a mirror of the memory. The addresses are
// concentrated on a few cache indices with different tags, to force conflict
// misses and dirty victim write-backs; there are also sequential runs and
// uncached accesses (from 160000 / 0xE000) to a slave with random stall and
// latency. Checks the data and order of the responses, and that the uncached
// slave only ever sees one request at a time.
`timescale 1ns/1ps

module tb_updp11_cache;
    parameter HALF = 1;
    parameter KB   = 8;                 // cache size
    parameter PAW  = 16;                // 16, or 18 with the mapping registers
    localparam integer CW = (PAW == 16) ? 'o70000 : 'o370000;  // cached words (up to TOP)
    localparam integer MW = 1 << (PAW - 1);             // words of the physical space
    localparam integer LWORDS = KB * 512;               // words in the cache
    localparam integer LINES  = KB * 64;
    localparam integer NT     = (CW + LWORDS - 1) / LWORDS;      // tags with RAM behind them
    localparam integer NTAG   = (NT < 7) ? NT : 7;              // conflicting tags
    parameter N    = 4000;              // requests

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    // Master
    reg         cyc = 0, stb = 0, we = 0;
    reg  [PAW-1:1] adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] s_dat;
    wire        s_ack, s_err, s_stall;

    // Uncached slave
    wire        m_cyc, m_stb, m_we;
    wire [PAW-1:1] m_adr;
    wire [1:0]  m_sel;
    wire [15:0] m_dat_o;
    reg  [15:0] m_dat_i = 0;
    reg         m_ack = 0, m_stall = 0;

    // SQI
    wire        q_ready, q_busy, q_start, q_we, q_wnext, q_rvalid;
    wire [17:0] q_addr;
    wire [15:0] q_wdata, q_rdata;
    wire        cs_n, sck;
    wire [3:0]  sio_o, sio_oe, sio;

    updp11_cache #(.KB(KB), .PAW(PAW), .TOP(CW * 2)) dut (
        .clk(clk), .rst(rst),
        .s_cyc_i(cyc), .s_stb_i(stb), .s_we_i(we), .s_adr_i(adr), .s_io_i(adr >= CW), .s_sel_i(sel),
        .s_dat_i(dat), .s_dat_o(s_dat), .s_ack_o(s_ack), .s_err_o(s_err), .s_stall_o(s_stall),
        .m_cyc_o(m_cyc), .m_stb_o(m_stb), .m_we_o(m_we), .m_adr_o(m_adr), .m_sel_o(m_sel),
        .m_dat_o(m_dat_o), .m_dat_i(m_dat_i), .m_ack_i(m_ack), .m_err_i(1'b0), .m_stall_i(m_stall),
        .q_ready(q_ready), .q_busy(q_busy), .q_start(q_start), .q_we(q_we), .q_addr(q_addr),
        .q_wdata(q_wdata), .q_wnext(q_wnext), .q_rdata(q_rdata), .q_rvalid(q_rvalid)
    );

    updp11_sqi #(.HALF(HALF), .INIT_CYC(50), .WORDS(8)) sqi (
        .clk(clk), .rst(rst), .ready(q_ready), .busy(q_busy),
        .start(q_start), .we(q_we), .addr(q_addr), .wdata(q_wdata), .wnext(q_wnext),
        .rdata(q_rdata), .rvalid(q_rvalid),
        .cs_n(cs_n), .sck(sck), .sio_o(sio_o), .sio_oe(sio_oe), .sio_i(sio)
    );

    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;

    sram_23aa02m mem (.cs_n(cs_d), .sck(sck_d), .sio(sio));

    // Mirror: the whole physical space (the uncached part is the slave's memory)
    reg  [15:0] mirror [0:MW-1];
    integer     i, errors = 0;
    reg  [15:0] v;

    initial begin
        #1;
        for (i = 0; i < MW; i = i + 1) begin
            v = $random;
            mirror[i] = v;
            if (i < CW) begin
                mem.mem[2*i] = v[7:0];
                mem.mem[2*i+1] = v[15:8];
            end
        end
    end

    // ---- Uncached slave: random stall and latency, one request at a time
    reg         u_pend = 0;
    integer     u_cnt;
    reg  [PAW-1:1] u_adr;
    reg         u_we;
    always @(posedge clk) begin
        m_ack <= 1'b0;
        if (u_pend) begin
            if (u_cnt == 0) begin
                m_ack   <= 1'b1;
                m_dat_i <= u_we ? 16'hxxxx : mirror[u_adr];
                u_pend  <= 1'b0;
            end else u_cnt <= u_cnt - 1;
        end
        if (m_cyc && m_stb && !m_stall) begin
            if (u_pend || m_ack) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): second request to the uncached slave with one pending", $time);
            end
            if (m_adr < CW) begin
                errors = errors + 1;
                $display("ERROR (t=%0t): cached address %o sent to the decoder (we=%b)", $time, {m_adr, 1'b0}, m_we);
            end
            u_pend <= 1'b1; u_cnt <= {$random} % 4; u_adr <= m_adr; u_we <= m_we;
            // the master updates the mirror when the cache accepts the write
        end
        m_stall <= ({$random} % 3 == 0);
    end

    // ---- Master
    reg  [15:0] qexp [0:4095];
    reg         qrd  [0:4095];
    reg  [PAW-1:1] qadr [0:4095];
    integer     qh = 0, qt = 0, nreq = 0, nresp = 0, nrd = 0, cyc_n = 0, t_start;
    integer     idxs [0:3];
    reg  [PAW-1:1] last = 0, na;
    integer     r;

    task gen;
        begin
            r = {$random} % 100;
            if (r < 25)                 // conflicts: few indices, up to 7 tags
                na = ({$random} % NTAG) * LWORDS + idxs[{$random} % 4] * 8 + {$random} % 8;
            else if (r < 40)            // the same one (read after write)
                na = (last < CW) ? last : 0;
            else if (r < 50)            // the same line
                na = (last < CW) ? last ^ ({$random} % 4) : 0;
            else if (r < 85)            // sequential
                na = (last + 1 < CW) ? last + 1 : 0;
            else if (r < 92)            // anywhere cached
                na = {$random} % CW;
            else                        // uncached
                na = CW + ({$random} % 16);
            last = na;
            adr <= na;
            we  <= ({$random} % 5 < 2);
            r = {$random} % 4;
            sel <= (r == 0) ? 2'b01 : (r == 1) ? 2'b10 : 2'b11;
            dat <= $random;
        end
    endtask

    always @(posedge clk) begin
        if (!rst) begin
            cyc_n = cyc_n + 1;
            // Responses, in order
            if (s_ack || s_err) begin
                if (qh == qt) begin
                    errors = errors + 1; $display("ERROR: response without a request");
                end else begin
                    if (s_err) begin errors = errors + 1; $display("ERROR: err at %o", {qadr[qh % 4096], 1'b0}); end
                    if (qrd[qh % 4096] && s_dat !== qexp[qh % 4096]) begin
                        errors = errors + 1;
                        if (errors <= 10)
                            $display("ERROR: read %o = %o (%h), expected %o (%h)",
                                     {qadr[qh % 4096], 1'b0}, s_dat, s_dat,
                                     qexp[qh % 4096], qexp[qh % 4096]);
                    end
                    qh = qh + 1;
                    nresp = nresp + 1;
                end
            end
            // Request accepted
            if (stb && !s_stall) begin
                qrd[qt % 4096]  = !we;
                qadr[qt % 4096] = adr;
                if (we) begin
                    if (sel[0]) mirror[adr][7:0]  = dat[7:0];
                    if (sel[1]) mirror[adr][15:8] = dat[15:8];
                end else begin
                    qexp[qt % 4096] = mirror[adr];
                    nrd = nrd + 1;
                end
                qt = qt + 1;
                nreq = nreq + 1;
            end
            // Next request
            if (!stb || !s_stall) begin
                if (nreq + (stb ? 1 : 0) < N && ({$random} % 10 < 8)) begin
                    cyc <= 1'b1; stb <= 1'b1; gen;
                end else
                    stb <= 1'b0;
            end
        end
    end

    // Coverage (looks inside the cache: not with the netlist, -DNETLIST)
    integer c_miss = 0, c_wb = 0, c_unc = 0, c_rep = 0, c_lw = 0, c_lw2 = 0, c_hit = 0;
`ifndef NETLIST
    always @(posedge clk) begin
        if (dut.st == dut.ST_MTAG)   c_miss = c_miss + 1;
        if (dut.st == dut.ST_WB0)    c_wb  = c_wb + 1;
        if (dut.st == dut.ST_UNC && m_ack) c_unc = c_unc + 1;
        if (dut.st == dut.ST_REPLAY) c_rep = c_rep + 1;
        if (dut.st == dut.ST_RUN && dut.b_v && dut.b_c && dut.hit) begin
            c_hit = c_hit + 1;
            if (!dut.b_we && dut.lw_hit) c_lw = c_lw + 1;
            if (!dut.b_we && dut.lw2_hit && !dut.lw_hit) c_lw2 = c_lw2 + 1;
        end
    end
`endif

    initial begin
        idxs[0] = 0; idxs[1] = 1; idxs[2] = LINES * 3 / 5; idxs[3] = LINES - 1;
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;           // away from the active edge (netlist)
        t_start = $time;
        wait (nresp == N);
        repeat (5) @(posedge clk);
        if (qh != qt) begin errors = errors + 1; $display("ERROR: %0d responses pending", qt - qh); end
        $display("KB=%0d HALF=%0d: %0d requests (%0d reads) in %0d cycles", KB, HALF, N, nrd, ($time - t_start) / 32);
        $display("hits %0d, misses %0d, dirty victims %0d, uncached %0d, replayed %0d, forwards %0d + %0d",
                 c_hit, c_miss, c_wb, c_unc, c_rep, c_lw, c_lw2);
        if (errors == 0 && mem.errors == 0) $display("PASS");
        else $display("FAIL: %0d errors (model: %0d)", errors, mem.errors);
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL: timeout (%0d of %0d responses)", nresp, N);
        $finish;
    end
endmodule
