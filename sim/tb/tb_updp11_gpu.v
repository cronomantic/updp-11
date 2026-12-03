// tb_updp11_gpu.v - The GPU's picture: the bitmap from the VRAM (in the SDRAM
// model, through the controller's video port) with updp11_vga's text over it
//
// The system clock at 50.4 MHz and the pixel clock at 25.2 MHz, out of phase,
// as on the Tang Nano 20K. The blitter port of the controller writes a pattern
// into the VRAM (gpu_check.vram: the byte at x, y), the registers load the
// whole palette (gpu_check.palette) and read some entries back, the text screen
// is filled straight into updp11_vga's RAMs (gpu_check.screen: backgrounds 0,
// 8 and others). Then three frames of the output are dumped (gpu_frames.txt:
// {hs, vs, r, g, b} per pixel) for sim/gpu_check.py:
//   frame 0  DISPX = 3, DISPY = 5; DCTL = BMP, TXT, TRN, TCOL 0
//   frame 1  the same: DISPX and DISPY are written with 8 and 2 in the middle of
//            it, and must not change it
//   frame 2  DISPX = 8, DISPY = 2 (taken at the retrace); DCTL with TCOL 8
//            (written in the vertical blank before it)
`timescale 1ns/1ps

module tb_updp11_gpu;
    reg clk = 0, pclk = 0, rst = 1;
    always #9.921 clk = ~clk;                       // 50.4 MHz
    initial #3.7 forever #19.841 pclk = ~pclk;      // 25.2 MHz
    reg [1:0] prst_s = 2'b11;
    always @(posedge pclk) prst_s <= {prst_s[0], rst};
    wire prst = prst_s[1];

    localparam [20:0] VBASE = 21'h180000;

    // ---- The SDRAM: the controller and the model
    wire        ready;
    wire        v_req, v_busy, v_rvalid;
    wire [20:0] v_addr;
    wire [9:0]  v_len;
    wire [31:0] v_rdata;
    reg         b_req = 0;
    reg  [20:0] b_addr = 0;
    reg  [9:0]  b_len = 0;
    wire        b_busy, b_wnext;
    reg  [20:0] bw;
    wire        cke, cs_n, ras_n, cas_n, we_n, dq_oe;
    wire [3:0]  dqm;
    wire [10:0] sa;
    wire [1:0]  ba;
    wire [31:0] dq_o, dq;

    // the pattern of the VRAM (as gpu_check.vram)
    function [7:0] vbyte(input [10:0] x, input [9:0] y);
        vbyte = (x * 7) ^ (y * 13) ^ (x >> 3);
    endfunction
    wire [10:0] bx = {bw[8:0], 2'b00};
    wire [9:0]  by = bw[18:9];
    wire [31:0] b_wdata = {vbyte(bx + 11'd3, by), vbyte(bx + 11'd2, by),
                           vbyte(bx + 11'd1, by), vbyte(bx, by)};

    updp11_sdram #(.AW(23), .INIT_CYC(120), .REF_CYC(760)) sd (
        .clk(clk), .rst(rst), .ready(ready), .busy(),
        .start(1'b0), .we(1'b0), .addr(23'd0), .wdata(16'd0), .wnext(), .rdata(), .rvalid(),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .a_req(1'b0), .a_addr(21'd0), .a_len(10'd0), .a_busy(), .a_rdata(), .a_rvalid(),
        .b_req(b_req), .b_we(1'b1), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(4'h0), .b_wnext(b_wnext), .b_rdata(), .b_rvalid(),
        .sd_cke(cke), .sd_cs_n(cs_n), .sd_ras_n(ras_n), .sd_cas_n(cas_n), .sd_we_n(we_n),
        .sd_dqm(dqm), .sd_addr(sa), .sd_ba(ba), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe), .sd_dq_i(dq)
    );
    always @(posedge clk) if (b_wnext) bw <= bw + 21'd1;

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

    // ---- The VGA (text) and the GPU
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

    reg         cyc = 0, stb = 0, we = 0;
    reg  [3:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack;
    wire [7:0]  r, g, b;
    wire        hs, vs;
    updp11_gpu #(.VBASE(VBASE)) gpu (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(), .stall_o(), .irq(), .irq_ack(1'b0),
        .v_req(v_req), .v_addr(v_addr), .v_len(v_len), .v_busy(v_busy), .v_rdata(v_rdata),
        .v_rvalid(v_rvalid),
        .b_req(), .b_we(), .b_addr(), .b_len(), .b_busy(1'b0), .b_wdata(), .b_wmask(),
        .b_wnext(1'b0), .b_rdata(32'd0), .b_rvalid(1'b0),
        .pclk(pclk), .pix_x(px), .pix_y(py), .t_idx(t_idx), .t_ink(t_ink), .t_vis(t_vis),
        .hs_i(v_hs), .vs_i(v_vs), .r(r), .g(g), .b(b), .hs(hs), .vs(vs)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask
    task bus(input w, input [3:1] a, input [15:0] d, output [15:0] o);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = w; adr = a; sel = 2'b11; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            o = q; cyc = 0;
            repeat (4) @(posedge clk);      // (as the CPU: I/O accesses cycles apart)
        end
    endtask

    // the palette (as gpu_check.palette)
    function [15:0] pent(input integer i);
        pent = (i * 16'h9E37 + 16'h1234) & 16'h7FFF;
    endfunction

    // ---- The dump: three frames from a vertical sync
    integer fd, n = 0;
    reg     dump = 0;
    always @(posedge pclk)
        if (dump) begin
            $fwrite(fd, "%07x\n", {hs, vs, r, g, b});
            n = n + 1;
        end

    integer i, y, k, k2;
    reg [15:0] o;
    initial begin
        // the text screen (as gpu_check.screen)
        for (i = 0; i < 2048; i = i + 1) begin
            vga.ram_ch[i] = 8'h20 + (i * 7) % 95;
            k = i % 5; k2 = i % 16;
            vga.ram_co[i] = {(k == 0 || k == 1) ? 4'd0 : (k == 2) ? 4'd8 : (k == 3) ? 4'd1 : 4'd6,
                             k2[3:0]};
        end
        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge ready);
        // the VRAM: lines 0-259, x 0-403
        for (y = 0; y < 260; y = y + 1) begin
            @(negedge clk);
            while (b_busy) @(negedge clk);
            b_addr = VBASE + y * 512; b_len = 10'd101; bw = VBASE + y * 512; b_req = 1;
            @(negedge clk);
            b_req = 0;
        end
        @(negedge clk);
        while (b_busy) @(negedge clk);
        // the palette: the default first entries, then all of it, some read back
        bus(1, 3'd5, 16'd0, o);
        bus(0, 3'd6, 0, o); check(o == 16'h0000, "palette 0: black");
        bus(0, 3'd6, 0, o); check(o == 16'h0015, "palette 1: blue (0, 0, 170)");
        bus(0, 3'd5, 0, o); check(o == 16'd2, "PALIDX goes on after a read");
        bus(1, 3'd5, 16'd0, o);
        for (i = 0; i < 256; i = i + 1)
            bus(1, 3'd6, pent(i), o);
        bus(0, 3'd5, 0, o); check(o == 16'd0, "PALIDX wraps round");
        bus(1, 3'd5, 16'd77, o);
        bus(0, 3'd6, 0, o); check(o == pent(77), "palette 77 reads back");
        bus(0, 3'd6, 0, o); check(o == pent(78), "palette 78 reads back");
        bus(0, 3'd2, 0, o); check(o == 16'h0006, "DCTL after reset: TXT, TRN");
        // DISP, DCTL
        bus(1, 3'd3, 16'd3, o);
        bus(1, 3'd4, 16'd5, o);
        bus(1, 3'd2, 16'h0007, o);
        bus(0, 3'd3, 0, o); check(o == 16'd3, "DISPX reads back");
        // a whole frame for DISP to be taken, then the dump from the line before a
        // vertical sync (so that its fall is seen)
        @(negedge v_vs);
        wait (py == 10'd489);
        fd = $fopen("gpu_frames.txt", "w");
        @(negedge pclk) dump = 1;
        // frame 1: DISP written in its middle
        wait (n > 420000 + 200000);
        bus(1, 3'd3, 16'd8, o);
        bus(1, 3'd4, 16'd2, o);
        // its vertical blank: TCOL 8
        wait (py == 10'd490);
        bus(1, 3'd2, 16'h0087, o);
        wait (n >= 3 * 420000 + 30000);
        dump = 0;
        $fclose(fd);
        if (errors == 0 && mem.errors == 0)
            $display("PASS: gpu registers (picture in gpu_frames.txt)");
        else
            $display("FAIL: %0d errors, %0d of the SDRAM model", errors, mem.errors);
        $finish;
    end
endmodule
