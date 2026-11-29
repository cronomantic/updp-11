// spi_flash_model.v - Model of an SPI NOR flash (W25Q128-like) for the tests
//
// Mode 0, MSB first. Commands: 9F (JEDEC ID: EF 70 18, the Xyloni's part), 05
// (status: bit 0 BUSY, bit 1 WEL), 06 (WREN), 04 (WRDI), 03 (read, 24-bit
// address), 02 (program a 256-byte page: wraps within the page and only
// turns bits from 1 to 0), 20 (erase 4 KB) and D8 (erase 64 KB). Program and
// erase require WEL and clear it; while BUSY, only 05 is served. It stays
// busy for T_PROG or T_ERASE after CS rises. B9 puts it to sleep (deep
// power-down) and AB wakes it up; while asleep it only serves AB, and after
// AB T_RES must elapse before another command. With DPD = 1 it starts asleep,
// as the Trion leaves it after configuration. To save memory only SIZE bytes
// are modelled (the address is taken modulo SIZE); FILE (optional) is loaded
// at OFFSET. Usage errors (unknown commands, writing without WEL or during
// BUSY, commands while asleep or before T_RES) are counted in "errors".
`timescale 1ns/1ps

module spi_flash_model #(
    parameter SIZE    = 2 * 1024 * 1024,
    parameter FILE    = "",
    parameter OFFSET  = 0,
    parameter T_PROG  = 20000,          // ns
    parameter T_ERASE = 50000,          // ns
    parameter T_RES   = 3000,           // ns: after AB
    parameter DPD     = 0               // 1: starts asleep
) (
    input  wire cs_n,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
    reg [7:0] mem [0:SIZE-1];
    integer   i, errors = 0;
    initial begin
        for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;
        if (FILE != "") $readmemh(FILE, mem, OFFSET);
    end

    reg        busy = 0, wel = 0;
    reg        dpd = DPD;
    realtime   t_wake = -1.0e9;
    reg [7:0]  cmd, sh, out;
    reg [23:0] adr;
    integer    nbits, nbytes;           // bits of the current byte, bytes received
    reg        pend_prog, pend_erase;
    integer    erase_len;
    reg [7:0]  page [0:255];
    reg        pg_used [0:255];
    integer    j;

    function [7:0] nextout(input integer n);   // byte sent after n bytes received
        begin
            nextout = 8'hFF;
            case (cmd)
            8'h9F: nextout = (n == 1) ? 8'hEF : (n == 2) ? 8'h70 : (n == 3) ? 8'h18 : 8'h00;
            8'h05: nextout = {6'd0, wel, busy};
            8'h03: if (n >= 4) nextout = mem[(adr + n - 4) % SIZE];
            default: nextout = 8'hFF;
            endcase
        end
    endfunction

    always @(negedge cs_n) begin
        nbits = 0; nbytes = 0; out = 8'hFF; miso = 1'b1;
        pend_prog = 0; pend_erase = 0;
        for (j = 0; j < 256; j = j + 1) pg_used[j] = 0;
    end

    always @(posedge sck) if (!cs_n) begin
        sh = {sh[6:0], mosi};
        nbits = nbits + 1;
        if (nbits == 8) begin
            nbits = 0;
            if (nbytes == 0) begin
                cmd = sh;
                if (dpd && cmd != 8'hAB) begin
                    errors = errors + 1;
                    $display("flash: command %h while asleep", cmd);
                    cmd = 8'hFF;
                end else if (cmd != 8'hAB && $realtime - t_wake < T_RES) begin
                    errors = errors + 1;
                    $display("flash: command %h before tRES1 after AB", cmd);
                end
                if (busy && cmd != 8'h05) begin
                    errors = errors + 1;
                    $display("flash: command %h during BUSY", cmd);
                end
                case (cmd)
                8'h06: if (!busy) wel = 1;
                8'h04: if (!busy) wel = 0;
                8'hB9: if (!busy) begin dpd = 1; end
                8'hAB: if (dpd) begin dpd = 0; t_wake = $realtime; end
                8'h9F, 8'h05, 8'h03, 8'h02, 8'h20, 8'hD8, 8'hFF: ;
                default: begin
                    errors = errors + 1;
                    $display("flash: unknown command %h", cmd);
                end
                endcase
            end else if (nbytes <= 3)
                adr = {adr[15:0], sh};
            else if (cmd == 8'h02) begin
                j = (adr[7:0] + nbytes - 4) % 256;
                page[j] = pg_used[j] ? (page[j] & sh) : sh;
                pg_used[j] = 1;
                pend_prog = 1;
            end
            nbytes = nbytes + 1;
            if ((cmd == 8'h20 || cmd == 8'hD8) && nbytes == 4) begin
                pend_erase = 1;
                erase_len  = (cmd == 8'h20) ? 4096 : 65536;
            end
            out = nextout(nbytes);
        end
    end

    // Data changes on the falling edge
    always @(negedge sck) if (!cs_n) miso <= out[7 - nbits];

    always @(posedge cs_n) begin
        miso = 1'b1;
        if ((pend_prog || pend_erase) && !busy) begin
            if (!wel) begin
                errors = errors + 1;
                $display("flash: program or erase without WEL");
            end else if (pend_prog) begin
                for (j = 0; j < 256; j = j + 1)
                    if (pg_used[j]) mem[({adr[23:8], 8'd0} + j) % SIZE] =
                                        mem[({adr[23:8], 8'd0} + j) % SIZE] & page[j];
                wel = 0; busy = 1;
                #(T_PROG) busy = 0;
            end else begin
                for (j = 0; j < erase_len; j = j + 1)
                    mem[((adr & ~(erase_len - 1)) + j) % SIZE] = 8'hFF;
                wel = 0; busy = 1;
                #(T_ERASE) busy = 0;
            end
        end
    end
endmodule
