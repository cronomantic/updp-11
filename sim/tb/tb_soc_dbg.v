// tb_soc_dbg.v - SoC debug interface over the UART
//
// Reads dbg_input.txt, one action per line:
//   B                  BREAK (20 bits at 0), pause and the signature A5 5A C3 3C
//   P b0 b1 ... b5     6-byte command (hex); waits for the 5 response bytes
//   M k                k commands (on the next k lines, 6 bytes each) sent
//                      back to back without waiting; then waits for the 5k responses
//   K b                a single stray byte (hex) on the line (resync test)
//   W                  waits for the monitor prompt ("@ ")
//   D n                waits n character times
// Writes to dbg_output.txt every byte received ("R xx") and a mark per
// action ("A n"). sim/dbg_check.py does the checking.
`timescale 1ns/1ps

module tb_soc_dbg;
    parameter CLK_HZ  = 1600;           // with BAUD=100: 16 cycles per bit
    parameter BAUD    = 100;
    parameter LINE_HZ = 1;
    parameter MAX_CYC = 4000000;
    parameter HAS_SRAM = 0;             // 1: RAM in the 23AA02M model, with cache
    parameter CACHE_KB = 8;             // cache size (with HAS_SRAM)
    localparam DIV = CLK_HZ / BAUD;
    localparam HP  = HAS_SRAM ? 16 : 5; // half period (with SRAM, 31.25 MHz: SCK at 15.6 MHz)

    reg clk = 0, rst = 1;
    always #(HP) clk = ~clk;

    reg  rxd = 1;
    wire       cs_n, sck;               // serial SRAM
    wire [3:0] sio_o, sio_oe, sio;
    wire txd, halted, waiting, bus_init, dbg_active;

    updp11_soc_pdp11 #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .LINE_HZ(LINE_HZ),
                   .HAS_SRAM(HAS_SRAM), .CACHE_KB(CACHE_KB), .SQI_INIT(50)) soc (
        .clk(clk), .rst(rst), .uart_rxd(rxd), .uart_txd(txd),
        .halted(halted), .waiting(waiting), .bus_init(bus_init), .dbg_active(dbg_active),
        .sram_cs_n(cs_n), .sram_sck(sck), .sram_sio_o(sio_o), .sram_sio_oe(sio_oe),
        .sram_sio_i(sio)
    );

    // Serial SRAM (with HAS_SRAM)
    assign #1 sio[0] = sio_oe[0] ? sio_o[0] : 1'bz;
    assign #1 sio[1] = sio_oe[1] ? sio_o[1] : 1'bz;
    assign #1 sio[2] = sio_oe[2] ? sio_o[2] : 1'bz;
    assign #1 sio[3] = sio_oe[3] ? sio_o[3] : 1'bz;
    wire #1 sck_d = sck;
    wire #1 cs_d = cs_n;
    wire [31:0] sram_err;
    generate if (HAS_SRAM) begin : g_sram
        sram_23aa02m sram (.cs_n(cs_d), .sck(sck_d), .sio(sio));
        assign sram_err = sram.errors;
    end else begin : g_nosram
        assign sram_err = 0;
    end endgenerate

    // SRAM usage and model errors
    integer n_rd = 0, n_wr = 0;
    task sram_report;
        begin
            $display("SRAM: %0d line reads and %0d line writes", n_rd, n_wr);
            if (sram_err != 0) $display("FAIL: %0d errors in the SRAM model", sram_err);
            if (n_rd == 0) $display("FAIL: the SRAM was never read");
        end
    endtask
    generate if (HAS_SRAM) begin : g_cnt
        always @(posedge clk)
            if (soc.g_sram.q_start) begin
                if (soc.g_sram.q_we) n_wr = n_wr + 1; else n_rd = n_rd + 1;
            end
    end endgenerate

    integer fo, fi, r, nrx = 0, k;
    reg [7:0] rch, last1 = 0, last2 = 0;

    // SoC serial output
    initial begin
        forever begin
            @(negedge txd);
            repeat (DIV + DIV / 2) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin
                rch[k] = txd;
                repeat (DIV) @(posedge clk);
            end
            $fdisplay(fo, "R %02x", rch);
            last2 = last1; last1 = rch;
            nrx = nrx + 1;
        end
    end

    task send(input [7:0] c);
        integer b;
        begin
            rxd = 0;
            repeat (DIV) @(posedge clk);
            for (b = 0; b < 8; b = b + 1) begin
                rxd = c[b];
                repeat (DIV) @(posedge clk);
            end
            rxd = 1;
            repeat (DIV) @(posedge clk);
        end
    endtask

    task wait_n(input integer n0, input integer n);
        integer t;
        begin
            t = 0;
            while (nrx < n0 + n && t < 400 * DIV * 10) begin @(posedge clk); t = t + 1; end
        end
    endtask

    integer act = 0, c, n0, i, v;
    reg [7:0] b [0:5];
    reg [7:0] mb [0:383];               // up to 64 back-to-back commands
    integer   k2;
    initial begin
        fo = $fopen("dbg_output.txt", "w");
        fi = $fopen("dbg_input.txt", "r");
        repeat (5) @(posedge clk);
        rst = 0;
        c = $fgetc(fi);
        while (c != -1) begin
            $fdisplay(fo, "A %0d", act);
            act = act + 1;
            if (c == "B") begin
                rxd = 0;
                repeat (20 * DIV) @(posedge clk);
                rxd = 1;
                repeat (30 * DIV) @(posedge clk);
                send(8'hA5); send(8'h5A); send(8'hC3); send(8'h3C);
                repeat (10 * DIV) @(posedge clk);
            end else if (c == "P") begin
                r = $fscanf(fi, "%h %h %h %h %h %h", b[0], b[1], b[2], b[3], b[4], b[5]);
                n0 = nrx;
                for (i = 0; i < 6; i = i + 1) send(b[i]);
                wait_n(n0, 5);
            end else if (c == "M") begin
                r = $fscanf(fi, "%d", v);
                for (k2 = 0; k2 < v; k2 = k2 + 1) begin
                    r = $fscanf(fi, "%h %h %h %h %h %h", b[0], b[1], b[2], b[3], b[4], b[5]);
                    for (i = 0; i < 6; i = i + 1) mb[6 * k2 + i] = b[i];
                end
                n0 = nrx;
                for (i = 0; i < 6 * v; i = i + 1) send(mb[i]);
                wait_n(n0, 5 * v);
            end else if (c == "K") begin
                r = $fscanf(fi, "%h", v);
                send(v[7:0]);
            end else if (c == "W") begin
                i = 0;
                while (!(last2 == "@" && last1 == " ") && i < 400000) begin @(posedge clk); i = i + 1; end
                last1 = 0;
            end else if (c == "D") begin
                r = $fscanf(fi, "%d", v);
                repeat (v * 10 * DIV) @(posedge clk);
            end
            // rest of the line
            while (c != -1 && c != 10) c = $fgetc(fi);
            if (c == 10) c = $fgetc(fi);
        end
        repeat (20 * DIV) @(posedge clk);
        $fdisplay(fo, "E %0d %0d", halted, dbg_active);
        $fclose(fo);
        $display("SOC_DBG: %0d actions", act);
        if (HAS_SRAM) sram_report;
        $finish;
    end

    initial begin
        #(MAX_CYC * 2 * HP);
        $display("FAIL: timeout");
        $fclose(fo);
        $finish;
    end
endmodule
