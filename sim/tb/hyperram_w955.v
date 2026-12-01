// hyperram_w955.v - Simulation model of the Winbond W955D8MBYA HyperRAM (one
// of the two in the GW1NR-9 of the Tang Nano 9K)
//
// What updp11_psram uses (datasheet A01-001, 2019): CS# low with CK idle, the
// 48-bit command and address over three CK cycles (first byte on the rising
// edge), the memory (wrapped bursts of 16, 32, 64 or 128 bytes, CR0[1:0]) and
// register spaces (ID0, ID1, CR0, CR1; a register write takes its word right
// after the CA), the initial latency of CR0[7:4] (3 to 6 clocks), fixed (2x,
// CR0[3]) or variable (here: 2x when refresh_due), counted from the third CA
// cycle (the first data word in CK cycle 2 + latency), RWDS high during the CA
// when the latency is 2x, read data edge aligned with RWDS (first byte, bits
// 15-8, after the rising edge of CK) and write data sampled on the CK edges
// with RWDS as the byte mask. RESET# low brings the registers back to their
// defaults.
//
// It reports with "FAIL" what a controller should not do: an access before
// tVCS (150 us) after power-up or before tRH after RESET#, CS# low longer than
// tCSM (4 us), less than tRWR (36 ns) between transactions, CK faster than
// 166 MHz, contention on RWDS or DQ, and a transaction that is not a whole
// CA.

`timescale 1ns/1ps

module hyperram_w955 #(
    parameter      AW   = 17,               // word address bits modelled (2^AW words)
    parameter real TCKD = 3.0,              // CK edge to DQ and RWDS (1 to 5.5 ns)
    parameter real TVCS = 150000.0,         // power-up wait (ns)
    parameter      DOFF = 2                 // the latency counted from CA cycle DOFF (2: the
                                            // third; 3: after the CA, the other reading)
) (
    input  wire       ck,
    input  wire       ck_n,
    input  wire       cs_n,
    input  wire       reset_n,
    inout  wire [7:0] dq,
    inout  wire       rwds
);
    reg  [15:0] mem [0:(1 << AW) - 1];
    reg  [15:0] cr0, cr1;
    reg  [7:0]  dout;
    reg         doe, rout, roe;
    reg         refresh_due = 1'b0;         // (the testbench may set it: variable latency)

    assign dq   = doe ? dout : 8'hzz;
    assign rwds = roe ? rout : 1'bz;

    reg  [47:0] ca;
    integer     e;                          // CK edges since CS# fell
    integer     dstart;                     // CK cycle of the first data word
    reg         is_read, is_reg, active;
    reg  [AW-1:0] wa;                       // word address of the burst
    reg  [15:0] wword;
    real        t_cs_fall, t_cs_rise, t_ready, t_last_edge;
    integer     errors = 0;

    integer     k0;
    initial begin
        for (k0 = 0; k0 < (1 << AW); k0 = k0 + 1)
            mem[k0] = $random;              // what a PSRAM holds at power-up: anything
        cr0 = 16'h8F1F;                     // default: latency 6, fixed, wrapped 32 bytes
        cr1 = 16'h0041;
        doe = 1'b0;
        roe = 1'b0;
        rout = 1'b0;
        active = 1'b0;
        t_ready = TVCS;
        t_cs_rise = -1000.0;
        t_last_edge = -1000.0;
    end

    task fail(input [8*80-1:0] msg);
        begin
            errors = errors + 1;
            $display("FAIL: hyperram (t=%0t): %0s", $time, msg);
        end
    endtask

    function integer latency;               // CR0[7:4] -> clocks
        input [3:0] code;
        case (code)
        4'b1110: latency = 3;
        4'b1111: latency = 4;
        4'b0000: latency = 5;
        4'b0001: latency = 6;
        default: latency = 6;
        endcase
    endfunction

    function integer burst_words;           // CR0[1:0] -> words of the wrap
        input [1:0] bl;
        case (bl)
        2'b00: burst_words = 64;
        2'b01: burst_words = 32;
        2'b10: burst_words = 8;
        default: burst_words = 16;
        endcase
    endfunction

    // The word address of data word n of a wrapped burst starting at wa
    function [AW-1:0] waddr;
        input [AW-1:0] start;
        input integer n;
        integer bw;
        begin
            bw = burst_words(cr0[1:0]);
            waddr = (start & ~(bw - 1)) | ((start + n) & (bw - 1));
        end
    endfunction

    function [15:0] reg_read;
        input [47:0] a;
        if (a[24] == 1'b0)                  // CA[31:24] = 00: ID registers
            reg_read = a[0] ? 16'h000F : 16'h005F;      // ID1: HyperRAM; ID0: 32 Mb, Winbond
        else
            reg_read = a[0] ? cr1 : cr0;
    endfunction

    // ---- RESET#
    always @(negedge reset_n) begin
        cr0 = 16'h8F1F;
        cr1 = 16'h0041;
        doe = 1'b0;
        roe = 1'b0;
        active = 1'b0;
    end
    always @(posedge reset_n)
        if ($realtime + 200.0 > t_ready)
            t_ready = $realtime + 200.0;

    // ---- CS#
    always @(negedge cs_n) if (cs_n === 1'b0) begin
        if (reset_n !== 1'b1)
            fail("CS# low while RESET# is low");
        if ($realtime < t_ready)
            fail("access before tVCS / tRH");
        if ($realtime - t_cs_rise < 36.0)
            fail("CS# high for less than tRWR (36 ns)");
        if (ck !== 1'b0)
            fail("CS# falls with CK not idle");
        t_cs_fall = $realtime;
        e = 0;
        ca = 48'd0;
        active = 1'b1;
        doe = 1'b0;
        // RWDS during the CA: high = the latency is 2x
        roe  = 1'b1;
        rout = cr0[3] | refresh_due;
    end

    always @(posedge cs_n) if (cs_n === 1'b1) begin
        if (active && e < 6 && e > 0)
            fail("CS# high before the whole CA");
        if ($realtime - t_cs_fall > 4000.0)
            fail("CS# low longer than tCSM (4 us)");
        t_cs_rise = $realtime;
        active = 1'b0;
        #(TCKD) begin
            doe = 1'b0;
            roe = 1'b0;
        end
    end

    // ---- Contention: the controller drives what the memory drives
    always @(rwds)
        if (roe && rwds === 1'bx)
            fail("contention on RWDS");
    always @(dq)
        #0.1 if (doe && dq !== dout)
            fail("contention on DQ");

    // ---- CK edges while selected
    always @(ck) begin
        if (active && (ck === 1'b1 || ck === 1'b0)) begin
            if (ck_n !== ~ck)
                fail("CK# is not the complement of CK");
            if (t_last_edge > 0 && $realtime - t_last_edge < 3.0)
                fail("CK faster than 166 MHz");
            t_last_edge = $realtime;
            edge_(ck);
        end
    end

    task edge_(input rising);
        integer cyc, n, total;
        reg [AW-1:0] a;
        reg [15:0] rv;
        begin
            cyc = e / 2;
            if (e < 6) begin                // the CA
                ca = {ca[39:0], dq};
                if (e == 5) begin
                    is_read = ca[47];
                    is_reg  = ca[46];
                    if ($test$plusargs("hrtrace"))
                        $display("hyperram: t=%0t CA %012x (read %0d, register %0d)", $time, ca,
                                 ca[47], ca[46]);
                    wa = {ca[33:22], ca[21:16], ca[2:0]};
                    total = latency(cr0[7:4]) * ((cr0[3] | rout) ? 2 : 1);
                    dstart = DOFF + total;
                    // after the CA: RWDS low during a read's latency, released for a write
                    #(TCKD) begin
                        roe  = is_read;
                        rout = 1'b0;
                    end
                    if (!is_read && is_reg)
                        dstart = 3;         // a register write: no latency
                end
            end else if (cyc >= dstart) begin
                n = cyc - dstart;
                if (is_read) begin          // edge aligned: first byte after the rising edge
                    a = waddr(wa, n);
                    #(TCKD) begin
                        doe  = 1'b1;
                        roe  = 1'b1;
                        rout = rising;
                        rv = is_reg ? reg_read(ca) : mem[a];
                        dout = rising ? rv[15:8] : rv[7:0];
                    end
                end else if (is_reg) begin  // a register write: one word
                    if (rising)
                        wword[15:8] = dq;
                    else begin
                        wword[7:0] = dq;
                        if (n == 0) begin
                            if (ca[0]) cr1 = wword;
                            else       cr0 = wword;
                        end
                    end
                end else begin              // a memory write, RWDS the mask
                    a = waddr(wa, n);
                    if (rwds === 1'bz || rwds === 1'bx)
                        fail("write data with RWDS not driven");
                    if (rising) begin
                        if (rwds === 1'b0)
                            mem[a][15:8] = dq;
                    end else if (rwds === 1'b0)
                        mem[a][7:0] = dq;
                end
            end
            e = e + 1;
        end
    endtask

endmodule
