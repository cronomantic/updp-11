// tb_updp11_blit.v - The GPU's blitter against its reference (sim/gpu_ref.py)
//
// The SDRAM controller and model at 50.4 MHz, the VGA and the GPU (25.2 MHz
// pixel clock). The VRAM (the top 2 MB of the model) starts with
// blit_vram.hex; the words of blit_cmds.hex (a random command stream, from
// sim/blit_check.py) go to CMD as the CPU would write them (a few cycles
// apart; when the FIFO is full the write waits). Once the GPU is idle the
// whole VRAM goes to blit_out.hex and the registers to blit_regs.txt, for
// blit_check.py to compare with the reference, and the CPU's RAM to
// blit_ramout.hex: a model of 1 MB (blit_ram.hex) on the DMA's Wishbone
// port, with random waits and latencies. Then WAITVBL and FENCE: the FENCE
// must come after the next frame start, with its interrupt.
`timescale 1ns/1ps

module tb_updp11_blit;
    parameter NMAX = 200000;                // command words, at most
    reg clk = 0, pclk = 0, rst = 1;
    always #9.921 clk = ~clk;
    initial #3.7 forever #19.841 pclk = ~pclk;
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};
    wire prst = prst_s[1];

    localparam [20:0] VBASE = 21'h180000;

    // ---- The SDRAM
    wire        ready;
    wire        v_req, v_busy, v_rvalid, b_req, b_we, b_busy, b_wnext, b_rvalid;
    wire [20:0] v_addr, b_addr;
    wire [9:0]  v_len, b_len;
    wire [31:0] v_rdata, b_wdata, b_rdata;
    wire [3:0]  b_wmask;
    wire        cke, cs_n, ras_n, cas_n, we_n, dq_oe;
    wire [3:0]  dqm;
    wire [10:0] sa;
    wire [1:0]  ba;
    wire [31:0] dq_o, dq;
    updp11_sdram #(.AW(23), .INIT_CYC(120), .REF_CYC(760)) sd (
        .clk(clk), .rst(rst), .ready(ready), .busy(),
        .start(1'b0), .we(1'b0), .addr(23'd0), .wdata(16'd0), .wnext(), .rdata(), .rvalid(),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .a_req(1'b0), .a_addr(21'd0), .a_len(10'd0), .a_busy(), .a_rdata(), .a_rvalid(),
        .b_req(b_req), .b_we(b_we), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .sd_cke(cke), .sd_cs_n(cs_n), .sd_ras_n(ras_n), .sd_cas_n(cas_n), .sd_we_n(we_n),
        .sd_dqm(dqm), .sd_addr(sa), .sd_ba(ba), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(dq)
    );
    wire        p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n, p_oe;
    wire [3:0]  p_dqm;
    wire [10:0] p_a;
    wire [1:0]  p_ba;
    wire [31:0] p_dq;
    assign #1 {p_cke, p_cs_n, p_ras_n, p_cas_n, p_we_n, p_dqm, p_a, p_ba} =
              {cke, cs_n, ras_n, cas_n, we_n, dqm, sa, ba};
    assign #1 p_dq = dq_o;
    assign #1 p_oe = dq_oe;
    assign dq = p_oe ? p_dq : 32'hzzzzzzzz;
    wire #1 sclk = ~clk;
    sdram_gw2ar #(.TINIT(2000.0)) mem (
        .clk(sclk), .cke(p_cke), .cs_n(p_cs_n), .ras_n(p_ras_n), .cas_n(p_cas_n), .we_n(p_we_n),
        .dqm(p_dqm), .addr(p_a), .ba(p_ba), .dq(dq)
    );
    // the model's word for a word address (column 7-0, bank 9-8, row 20-10)
    function integer mw(input [20:0] wa);
        mw = (wa[9:8] << 19) | (wa[20:10] << 8) | wa[7:0];
    endfunction

    // ---- The VGA (for the timing) and the GPU
    wire [9:0] px, py;
    wire [3:0] t_idx;
    wire       t_ink, t_vis, v_hs, v_vs;
    updp11_vga #(.FONT("font.hex"), .OWN_PCLK(1)) vga (
        .clk(clk), .rst(rst), .pclk(pclk), .rst_t(prst),
        .cyc_i(1'b0), .scr_stb(1'b0), .we_i(1'b0), .adr_i(11'd0), .sel_i(2'b00), .dat_i(16'd0),
        .scr_dat_o(), .scr_ack(), .reg_stb(1'b0), .reg_dat_o(), .reg_ack(),
        .irq(), .irq_ack(1'b0),
        .vga_r(), .vga_g(), .vga_b(), .vga_hs(v_hs), .vga_vs(v_vs),
        .pix_x(px), .pix_y(py), .t_idx(t_idx), .t_ink(t_ink), .t_vis(t_vis)
    );
    // ---- The CPU's RAM: 1 MB, one request at a time, random stalls and latency
    wire        d_cyc, d_stb, d_we;
    wire [22:1] d_adr;
    wire [1:0]  d_sel;
    wire [15:0] d_wd;
    reg  [15:0] d_rd = 0;
    reg         d_ack = 0, d_pend = 0;
    reg  [15:0] cram [0:524287];
    reg  [2:0]  d_lat;
    reg  [19:1] d_a;
    reg         d_w;
    reg  [1:0]  d_s;
    reg  [15:0] d_d;
    reg         d_rs = 0;
    always @(posedge clk) d_rs <= ($random % 5) == 0;
    wire        d_stall = d_pend | d_rs;
    always @(posedge clk) begin
        d_ack <= 1'b0;
        if (d_cyc && d_stb && !d_stall) begin
            d_pend <= 1'b1; d_a <= d_adr[19:1]; d_w <= d_we; d_s <= d_sel; d_d <= d_wd;
            d_lat <= $random % 4;
        end else if (d_pend) begin
            if (d_lat != 0)
                d_lat <= d_lat - 3'd1;
            else begin
                d_pend <= 1'b0;
                d_ack  <= 1'b1;
                if (d_w) begin
                    if (d_s[0]) cram[d_a][7:0]  <= d_d[7:0];
                    if (d_s[1]) cram[d_a][15:8] <= d_d[15:8];
                end else
                    d_rd <= cram[d_a];
            end
        end
    end

    reg         cyc = 0, stb = 0, we = 0, irq_ack = 0;
    reg  [3:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, irq;
    updp11_gpu #(.VBASE(VBASE)) gpu (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(), .stall_o(), .irq(irq), .irq_ack(irq_ack),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .b_req(b_req), .b_we(b_we), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .dma_cyc(d_cyc), .dma_stb(d_stb), .dma_we(d_we), .dma_adr(d_adr), .dma_sel(d_sel),
        .dma_dat_o(d_wd), .dma_dat_i(d_rd), .dma_ack(d_ack), .dma_err(1'b0), .dma_stall(d_stall),
        .pclk(pclk), .pix_x(px), .pix_y(py), .t_idx(t_idx), .t_ink(t_ink), .t_vis(t_vis),
        .hs_i(v_hs), .vs_i(v_vs), .r(), .g(), .b(), .hs(), .vs()
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask
    integer nwait = 0;                      // cycles CMD writes waited (the FIFO full)
    task bus(input w, input [3:1] a, input [15:0] d, output [15:0] o);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = w; adr = a; sel = 2'b11; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) begin @(posedge clk) #1; nwait = nwait + 1; end
            o = q; cyc = 0;
            repeat (3) @(posedge clk);
        end
    endtask

    initial begin                           // (a command that never ends)
        #200000000;
        $display("FAIL: timeout");
        $finish;
    end

    reg  [31:0] vin [0:524287];
    reg  [15:0] cmds [0:NMAX-1];
    integer     i, n, fd, maxfree;
    reg  [15:0] o;
    real        t0, t1;
    initial begin
        $readmemh("blit_vram.hex", vin);
        $readmemh("blit_ram.hex", cram);
        for (i = 0; i < 524288; i = i + 1)
            mem.mem[mw(VBASE + i)] = vin[i];
        for (i = 0; i < NMAX; i = i + 1) cmds[i] = 16'hxxxx;
        $readmemh("blit_cmds.hex", cmds);
        n = 0; while (n < NMAX && cmds[n] !== 16'hxxxx) n = n + 1;
        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge ready);
        bus(0, 3'd1, 0, o); check(o == 16'd1024, "CMD: 1024 words free");
        bus(0, 3'd0, 0, o); check(o == 16'h4000, "CSR: idle, FIFO empty");
        t0 = $realtime;
        for (i = 0; i < n; i = i + 1)
            bus(1, 3'd1, cmds[i], o);
        // until it is idle
        o = 16'h8000;
        while (o[15]) bus(0, 3'd0, 0, o);
        t1 = $realtime;
        $display("%0d command words in %0.0f cycles; CMD writes waited %0d cycles (FIFO full)",
                 n, (t1 - t0) / 19.841, nwait);
        // the VRAM and the registers, for blit_check.py
        fd = $fopen("blit_out.hex", "w");
        for (i = 0; i < 524288; i = i + 1)
            $fwrite(fd, "%08x\n", mem.mem[mw(VBASE + i)]);
        $fclose(fd);
        fd = $fopen("blit_ramout.hex", "w");
        for (i = 0; i < 524288; i = i + 1)
            $fwrite(fd, "%04x\n", cram[i]);
        $fclose(fd);
        fd = $fopen("blit_regs.txt", "w");
        bus(0, 3'd7, 0, o); $fwrite(fd, "fence %0d\n", o);
        bus(0, 3'd3, 0, o); $fwrite(fd, "dispx %0d\n", o);
        bus(0, 3'd4, 0, o); $fwrite(fd, "dispy %0d\n", o);
        bus(0, 3'd0, 0, o); $fwrite(fd, "csr %0d\n", o);
        $fclose(fd);

        // WAITVBL, then FENCE (with its interrupt): only after the next frame start
        bus(1, 3'd0, 16'h0000, o);          // FDONE cleared, no IE
        bus(1, 3'd0, 16'h0040, o);          // IE
        check(!irq, "no request without FDONE");
        @(posedge gpu.frame_go);
        bus(1, 3'd1, 16'h000B, o);          // WAITVBL
        bus(1, 3'd1, 16'h000C, o);          // FENCE 4660
        bus(1, 3'd1, 16'd4660, o);
        repeat (2000) @(posedge clk);
        bus(0, 3'd7, 0, o); check(o != 16'd4660, "FENCE waits for the frame start");
        check(!irq, "no request before the FENCE");
        @(posedge gpu.frame_go);
        repeat (40) @(posedge clk);
        bus(0, 3'd7, 0, o); check(o == 16'd4660, "FENCE after the frame start");
        check(irq, "FENCE requests the interrupt (IE)");
        bus(0, 3'd0, 0, o); check(o[7] && o[6], "CSR: FDONE and IE");
        @(negedge clk) irq_ack = 1; @(negedge clk) irq_ack = 0;
        @(posedge clk) #1; check(!irq, "the ack withdraws the request");
        bus(1, 3'd0, 16'h0040, o);          // FDONE cleared
        bus(0, 3'd0, 0, o); check(!o[7], "FDONE cleared by writing 0");

        if (errors == 0 && mem.errors == 0)
            $display("PASS: blitter registers (VRAM in blit_out.hex)");
        else
            $display("FAIL: %0d errors, %0d of the SDRAM model", errors, mem.errors);
        $finish;
    end
endmodule
