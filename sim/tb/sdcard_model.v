// sdcard_model.v - Simulation model of an SD card in SPI mode
//
// What updp11_sdspi uses: CMD0, CMD8, CMD55 + ACMD41, CMD58, CMD16, CMD17
// (read one block) and CMD24 (write one block). SDHC (HC = 1: block
// addressing) or SDSC (HC = 0: byte addressing). Mode 0: samples MOSI on the
// rising edge of SCK and changes MISO on the falling edge. Reports with
// "FAIL" what the controller should not do: unknown or malformed commands,
// bad CRC on CMD0/CMD8, SCK above 400 kHz before initialisation completes,
// accesses before initialisation or beyond the card.

`timescale 1ns/1ps

module sdcard_model #(
    parameter HC      = 1,              // 1: SDHC, 0: SDSC
    parameter BLOCKS  = 40000,          // 512-byte blocks (8 RK05 = 38976)
    parameter BUSY    = 3,              // "busy" ACMD41 responses before it is ready
    parameter real TSLOW = 2400.0       // minimum SCK period during initialisation (ns, ~400 kHz)
) (
    input  wire cs_n,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
    reg  [7:0] mem [0:BLOCKS*512-1];
    integer    i, errors = 0;

    // Initial contents: E5 ("formatted") and, with +sdimg=file, a hex image
    // with byte addresses (@addr)
    reg [8*256-1:0] fname;
    initial begin
        for (i = 0; i < BLOCKS * 512; i = i + 1) mem[i] = 8'hE5;
        if ($value$plusargs("sdimg=%s", fname)) $readmemh(fname, mem);
        miso = 1'b1;
    end

    task fail(input [8*64-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("FAIL: SD (t=%0t): %0s", $time, msg);
        end
    endtask

    // ---------------------------------------------------------------- CRC7
    function [6:0] crc7(input [39:0] d);
        integer k;
        reg [6:0] c;
        reg       b;
        begin
            c = 7'd0;
            for (k = 39; k >= 0; k = k - 1) begin
                b = d[k] ^ c[6];
                c = {c[5:0], 1'b0};
                if (b) c = c ^ 7'h09;
            end
            crc7 = c;
        end
    endfunction

    // ----------------------------------------------------------- state
    reg        idle_st = 1'b1;          // in "idle" until ACMD41 completes
    reg        ready_st = 1'b0;
    reg        app = 1'b0;              // the previous command was CMD55
    integer    busy_left = BUSY;
    realtime   last_rise = 0;

    // Byte reception on MOSI
    reg  [7:0]  rx;
    integer     rbits = 0;
    reg  [47:0] cmd;                    // current command (6 bytes)
    integer     cbytes = 0;

    // Transmission: queue of bytes to send on MISO
    reg  [7:0]  txq [0:1023];
    integer     tq_h = 0, tq_t = 0;
    reg  [7:0]  tx = 8'hFF;
    integer     tbits = 8;

    // Block write (CMD24)
    integer     wstate = 0;             // 0 idle, 1 waiting for the token, 2 data, 3 CRC
    integer     wcount;
    integer     waddr;

    task push(input [7:0] b);
        begin txq[tq_t % 1024] = b; tq_t = tq_t + 1; end
    endtask

    // On selection: bit 7 of the first byte (FF) is already on MISO before the
    // first rising edge; each falling edge drives the next bit
    always @(negedge cs_n) begin
        rbits = 0; tbits = 1; tx = 8'hFF; miso = 1'b1;
    end
    always @(posedge cs_n) begin
        miso = 1'b1;
        if (wstate != 0) fail("CS high in the middle of a write");
        cbytes = 0; tq_h = tq_t;
    end

    // Input: rising edge
    always @(posedge sck) begin
        if (!ready_st && last_rise > 0 && ($realtime - last_rise) < TSLOW && !cs_n)
            fail("SCK above 400 kHz before initialisation");
        last_rise = $realtime;
        if (!cs_n) begin
            rx = {rx[6:0], mosi};
            rbits = rbits + 1;
            if (rbits == 8) begin
                rbits = 0;
                got_byte(rx);
            end
        end
    end

    // Output: falling edge
    always @(negedge sck) begin
        if (!cs_n) begin
            if (tbits == 8) begin
                tbits = 0;
                if (tq_h != tq_t) begin tx = txq[tq_h % 1024]; tq_h = tq_h + 1; end
                else tx = 8'hFF;
            end
            #2 miso = tx[7 - tbits];
            tbits = tbits + 1;
        end
    end

    task got_byte(input [7:0] b);
        integer a, k;
        begin
            if (wstate == 1) begin
                if (b == 8'hFE) begin wstate = 2; wcount = 0; end
                else if (b != 8'hFF) fail("unexpected byte before the write token");
            end else if (wstate == 2) begin
                if (waddr + wcount < BLOCKS * 512) mem[waddr + wcount] = b;
                wcount = wcount + 1;
                if (wcount == 512) begin wstate = 3; wcount = 0; end
            end else if (wstate == 3) begin
                wcount = wcount + 1;
                if (wcount == 2) begin
                    wstate = 0;
                    push(8'hE5);                                    // data accepted (xxx0 0101)
                    for (k = 0; k < 5; k = k + 1) push(8'h00);      // busy
                end
            end else if (cbytes == 0) begin
                if (b[7:6] == 2'b01) begin cmd = {b, 40'd0}; cbytes = 1; end
                else if (b != 8'hFF) fail("byte outside a command");
            end else begin
                cmd = cmd | ({40'd0, b} << (8 * (5 - cbytes)));
                cbytes = cbytes + 1;
                if (cbytes == 6) begin cbytes = 0; do_cmd; end
            end
        end
    endtask

    task r1(input [7:0] v);
        begin push(8'hFF); push(v); end                             // Ncr = 1
    endtask

    task do_cmd;
        reg [5:0]  n;
        reg [31:0] arg;
        integer    a, k;
        begin
            n   = cmd[45:40];
            arg = cmd[39:8];
            if (cmd[0] != 1'b1) fail("command without the end bit");
            if ((n == 0 || n == 8) && cmd[7:1] != crc7(cmd[47:8])) fail("bad CRC on CMD0/CMD8");
            if (app && n == 41) begin                               // ACMD41
                app = 1'b0;
                if (HC && !arg[30]) fail("ACMD41 without HCS on an SDHC");
                if (busy_left > 0) begin busy_left = busy_left - 1; r1(8'h01); end
                else begin idle_st = 1'b0; ready_st = 1'b1; r1(8'h00); end
            end else begin
                app = 1'b0;
                case (n)
                0:  begin idle_st = 1'b1; ready_st = 1'b0; busy_left = BUSY; r1(8'h01); end
                8:  begin
                        r1({7'd0, idle_st});
                        push(8'h00); push(8'h00); push({4'd0, arg[11:8]}); push(arg[7:0]);
                        if (arg[11:0] != 12'h1AA) fail("CMD8 with an argument other than 1AA");
                    end
                55: begin app = 1'b1; r1({7'd0, idle_st}); end
                58: begin
                        r1({7'd0, idle_st});
                        push({1'b1, HC[0] & ready_st, 6'd0}); push(8'hFF); push(8'h80); push(8'h00);
                    end
                16: begin
                        r1({7'd0, idle_st});
                        if (arg != 512) fail("CMD16 with a size other than 512");
                    end
                17, 24: begin
                        if (!ready_st) begin fail("read/write before initialisation"); r1(8'h04); end
                        else begin
                            a = HC ? arg * 512 : arg;
                            if (!HC && arg[8:0] != 0) fail("SDSC: address not aligned to 512");
                            if (a >= BLOCKS * 512) begin fail("block beyond the end of the card"); r1(8'h40); end
                            else if (n == 17) begin
                                r1(8'h00);
                                for (k = 0; k < 1 + ($random & 3); k = k + 1) push(8'hFF);  // wait
                                push(8'hFE);
                                for (k = 0; k < 512; k = k + 1) push(mem[a + k]);
                                push(8'h12); push(8'h34);                                     // CRC (not checked)
                            end else begin
                                r1(8'h00);
                                wstate = 1; waddr = a;
                            end
                        end
                    end
                default: begin fail("unknown command"); r1(8'h04); end
                endcase
            end
        end
    endtask
endmodule
