// tb_updp11_vga.v - VGA text screen: writes the screen through the bus (words
// and bytes), reads it back, tests CSR, FRM and the interrupt, and dumps the
// VGA output of two frames (vga_samples.txt) with the expected contents
// (vga_screen.txt) for sim/vga_check.py, which rebuilds the image from the
// syncs and compares it pixel by pixel. At the end, a bus INIT (rst) resets the
// registers and not the timing; the board's reset (rst_t) restarts the timing.
// With OWN = 1 (test "vga_2clk"), a pixel clock of its own: the system clock at
// 50.4 MHz and the pixel clock at 25.2 MHz, out of phase (the Tang Nano 20K).
`timescale 1ns/1ps

module tb_updp11_vga;
    parameter OWN = 0;
    reg clk = 0, rst = 1, rst_t = 1, pclk_r = 0;
    always #(OWN ? 9.921 : 20) clk = ~clk;          // 25 MHz: system and pixel clock;
    initial #3.7 forever #19.841 pclk_r = ~pclk_r;  // with OWN, 50.4 and 25.2 MHz
    wire pclk = OWN ? pclk_r : clk;
    integer pcnt = 0;                               // pixel clock cycles
    always @(posedge pclk) pcnt <= pcnt + 1;

    reg         cyc = 0, sstb = 0, rstb = 0, we = 0;
    reg  [11:1] adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] sq, rq;
    wire        sack, rack, irq;
    reg         irq_ack = 0;
    wire [1:0]  r, g, b;
    wire        hs, vs;

    updp11_vga #(.FONT("font.hex"), .OWN_PCLK(OWN)) dut (
        .clk(clk), .rst(rst), .pclk(pclk), .rst_t(rst_t),
        .cyc_i(cyc), .scr_stb(sstb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .scr_dat_o(sq), .scr_ack(sack), .reg_stb(rstb), .reg_dat_o(rq), .reg_ack(rack),
        .irq(irq), .irq_ack(irq_ack),
        .vga_r(r), .vga_g(g), .vga_b(b), .vga_hs(hs), .vga_vs(vs)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task bus(input scr, input w, input [11:1] a, input [1:0] s, input [15:0] d, output [15:0] q);
        begin
            @(posedge clk) #1; cyc = 1; sstb = scr; rstb = !scr; we = w; adr = a; sel = s; dat = d;
            @(posedge clk) #1; sstb = 0; rstb = 0; we = 0;
            while (!(scr ? sack : rack)) @(posedge clk) #1;
            q = scr ? sq : rq; cyc = 0;
        end
    endtask

    reg [15:0] mem [0:2047];
    reg [7:0]  pc, pk;                  // pattern color and character
    reg [7:0]  um [0:511];              // user-defined characters
    reg [15:0] q;
    integer i, f, n, fr0, p0, p1;

    // Output dump: {hs, vs, r, g, b} per pixel
    reg dump = 0;
    integer fd;
    integer ndump = 0;
    always @(posedge pclk)
        if (dump) begin
            $fwrite(fd, "%02x\n", {hs, vs, r, g, b});
            ndump = ndump + 1;
        end

    initial begin
        repeat (4) @(posedge pclk);
        @(negedge clk) rst = 0;
        @(negedge pclk) rst_t = 0;

        // Screen: words with a pattern, then single bytes
        for (i = 0; i < 2048; i = i + 1) begin
            pc = i * 13 + 7;
            pk = i * 7 + 3;
            mem[i] = {pc, pk};
            bus(1, 1, i, 2'b11, mem[i], q);
        end
        bus(1, 1, 11'd5, 2'b01, 16'h00C1, q); mem[5][7:0] = 8'hC1;     // character only
        bus(1, 1, 11'd6, 2'b10, 16'h1E00, q); mem[6][15:8] = 8'h1E;    // color only
        bus(1, 1, 11'd1199, 2'b11, 16'hF441, q); mem[1199] = 16'hF441;
        for (i = 0; i < 2048; i = i + 97) begin
            bus(1, 0, i, 2'b11, 0, q);
            check(q == mem[i], "screen read back");
        end
        bus(1, 0, 11'd5, 2'b11, 0, q); check(q == mem[5], "low byte");
        bus(1, 0, 11'd6, 2'b11, 0, q); check(q == mem[6], "high byte");
        f = $fopen("vga_screen.txt", "w");
        for (i = 0; i < 1200; i = i + 1) $fwrite(f, "%04x\n", mem[i]);
        $fclose(f);

        // Registers: VBL after a frame; FRM counts
        bus(0, 0, 11'd1, 2'b11, 0, q); fr0 = q;
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q == 16'o000000 || q == 16'o000200, "CSR after reset");
        bus(0, 1, 11'd0, 2'b01, 16'd0, q);                     // clears VBL
        wait (dut.vbl);
        repeat (4) @(posedge clk);
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q == 16'o000200, "VBL after the retrace");
        bus(0, 0, 11'd1, 2'b11, 0, q); check(q != fr0, "FRM counts");
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 0, "+4 reads 0");
        check(!irq, "no request without IE");
        bus(0, 1, 11'd0, 2'b01, 16'o000300, q);                // IE with VBL at 1: requests
        @(posedge clk) #1; check(irq, "IE with VBL at 1 requests");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "ack withdraws the request");
        bus(0, 1, 11'd0, 2'b01, 16'o000100, q);                // clears VBL
        wait (irq);
        check(dut.flag, "VBL requests with IE");
        bus(0, 1, 11'd0, 2'b01, 16'o000000, q);
        @(posedge clk) #1; check(!irq, "clearing IE withdraws request");

        // User-defined characters: all 64 through UDAT (UADR auto-increments), read back
        bus(0, 1, 11'd2, 2'b11, 16'd0, q);
        for (i = 0; i < 512; i = i + 1) begin
            um[i] = i * 37 + 5;
            bus(0, 1, 11'd3, 2'b01, {8'd0, um[i]}, q);
        end
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 16'd0, "UADR wraps around (9 bits)");
        for (i = 0; i < 512; i = i + 1) begin
            bus(0, 0, 11'd3, 2'b11, 0, q);
            if (q !== {8'd0, um[i]}) begin
                errors = errors + 1;
                if (errors < 5) $display("ERROR: UDAT %0d = %h, expected %h", i, q, um[i]);
            end
        end
        bus(0, 1, 11'd2, 2'b11, 16'd26, q);             // character 3 (C3), row 2
        bus(0, 0, 11'd3, 2'b11, 0, q); check(q == {8'd0, um[26]}, "UDAT at UADR = 26");
        bus(0, 0, 11'd2, 2'b11, 0, q); check(q == 16'd27, "UADR advances on UDAT read");
        bus(0, 1, 11'd0, 2'b01, 16'o000001, q);         // UCH: C0-FF from RAM
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q[0], "UCH reads back");
        f = $fopen("vga_user.txt", "w");
        for (i = 0; i < 512; i = i + 1) $fwrite(f, "%02x\n", um[i]);
        $fclose(f);

        // Two frames of VGA output, from the start of one
        fd = $fopen("vga_samples.txt", "w");
        // Meanwhile, the CPU reads the screen nonstop (it shares the read port)
        wait (dut.hc == 0 && dut.vc == 0);
        @(negedge pclk) dump = 1;
        while (ndump < 2 * 800 * 525 + 800) begin      // plus one more line (the pipeline)
            i = {$random} % 1200;
            bus(1, 0, i, 2'b11, 0, q);
            if (q !== mem[i]) begin
                errors = errors + 1;
                if (errors < 5) $display("ERROR: screen read with the VGA running");
            end
        end
        @(negedge pclk) dump = 0;
        $fclose(fd);

        // A bus INIT (the RESET instruction): the registers, not the timing
        @(negedge pclk) begin p0 = dut.vc * 800 + dut.hc; n = pcnt; end
        @(negedge clk) rst = 1;
        repeat (3) @(negedge clk);
        rst = 0;
        @(negedge pclk) p1 = dut.vc * 800 + dut.hc;
        check(p1 == (p0 + pcnt - n) % (800 * 525), "bus INIT keeps the timing");
        bus(0, 0, 11'd0, 2'b11, 0, q); check(q[0] == 1'b0, "bus INIT clears UCH");
        // The board's reset: the timing starts again
        @(negedge pclk) rst_t = 1;
        @(negedge pclk) rst_t = 0;
        @(negedge pclk); check(dut.vc == 0 && dut.hc == 1, "board reset restarts timing");

        if (errors == 0) $display("PASS: VGA bus and registers");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
