// sram_23aa02m.v - Simulation model of the Microchip 23AA02M serial SRAM
//
// What the controller uses (datasheet DS20006861A): 256 KB, sequential mode,
// commands READ (03h), WRITE (02h), EQIO (38h), RSTIO (FFh) and RDSR (05h,
// status register: 4014h in SPI, 5014h in SQI), in SPI (at power-up) and
// SQI. Samples on the rising edge of SCK and drives data tV after the
// falling edge (mode 0). Reports with "FAIL" what the controller should not
// do: unknown commands, SCK too fast, contention on SIO or accesses before
// entering SQI.

`timescale 1ns/1ps

module sram_23aa02m #(
    parameter real TV   = 8.0,          // output valid after the falling edge (ns)
    parameter real TMIN = 30.0          // minimum accepted SCK period (ns, 03h: 40 MHz -> 25)
) (
    input  wire       cs_n,
    input  wire       sck,
    inout  wire [3:0] sio
);
    reg  [7:0]  mem [0:262143];
    reg  [3:0]  dout;
    reg  [3:0]  doe;
    integer     i;

    assign sio[0] = doe[0] ? dout[0] : 1'bz;
    assign sio[1] = doe[1] ? dout[1] : 1'bz;
    assign sio[2] = doe[2] ? dout[2] : 1'bz;
    assign sio[3] = doe[3] ? dout[3] : 1'bz;

    initial begin
        for (i = 0; i < 262144; i = i + 1) mem[i] = $random;
        doe = 4'b0000;
    end

    localparam SPI = 0, SQI = 1;
    reg         mode = SPI;
    reg  [7:0]  cmd;
    reg  [23:0] addr;
    reg  [7:0]  sh;
    integer     nbits;                  // bits received in this selection
    integer     phase;                  // 0 command, 1 address, 2 dummy, 3 data
    reg  [7:0]  obyte;
    integer     obit;
    realtime    last_rise = 0;
    integer     errors = 0;
    integer     sbit;                   // status register bit (RDSR in SPI)
    reg  [15:0] wsr = 16'h4014;         // writable part (WRSR in SQI): mode, page, SR, DRV
    wire [15:0] status = (wsr & 16'hC11F) | (mode == SQI ? 16'h1000 : 16'h0000);

    task fail(input [8*60-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("FAIL: 23AA02M (t=%0t): %0s", $time, msg);
        end
    endtask

    // Selection
    always @(negedge cs_n) begin
        nbits = 0; phase = 0; cmd = 8'h00; addr = 24'd0; sh = 8'h00;
    end
    always @(posedge cs_n) begin
        doe = 4'b0000;
        if (cmd == 8'hFF) mode = SPI;                                   // RSTIO
        else if (cmd == 8'h38 && mode == SPI && phase == 0) mode = SQI; // EQIO
    end

    // Input: rising edge
    always @(posedge sck) begin
        if (!cs_n) begin
            if ($realtime - last_rise < TMIN && last_rise > 0) fail("SCK too fast");
            last_rise = $realtime;
            if (mode == SPI) begin
                // SPI: one bit on SIO0 (only RSTIO and EQIO)
                sh = {sh[6:0], sio[0]};
                nbits = nbits + 1;
                if (nbits == 8 && phase == 0) begin
                    cmd = sh;
                    if (sh == 8'h05) begin phase = 5; sbit = 0; end
                    else if (sh != 8'hFF && sh != 8'h38) fail("SPI-mode command other than RSTIO/EQIO/RDSR");
                    if (sh == 8'h38 && sio[3] !== 1'b1) fail("EQIO with HOLD (SIO3) at 0");
                end
            end else begin
                // SQI: four bits per edge
                if (!(phase == 3 && (cmd == 8'h03 || cmd == 8'h05)) && phase != 2) begin   // read and dummy: nobody drives
                    if (^sio === 1'bx) fail("SIO undefined on an input edge");
                    sh = {sh[3:0], sio};
                end
                nbits = nbits + 4;
                case (phase)
                0: if (nbits == 8) begin
                        cmd = sh;
                        nbits = 0;
                        if (sh == 8'h03 || sh == 8'h02) phase = 1;
                        else if (sh == 8'h05) begin phase = 2; addr = 24'd0; end   // dummy and status
                        else if (sh == 8'h01) phase = 6;                            // WRSR
                        else if (sh != 8'hFF) fail("unknown command in SQI");
                        else phase = 4;                                 // RSTIO: rest ignored
                   end
                1: begin
                        addr = {addr[19:0], sio};
                        if (nbits == 24) begin
                            nbits = 0;
                            phase = (cmd == 8'h03) ? 2 : 3;
                        end
                   end
                2: if (nbits == 8) begin nbits = 0; phase = 3; obit = 0; end  // dummy
                6: begin
                        addr = {addr[19:0], sio};
                        if (nbits == 16) begin wsr = addr[15:0]; phase = 4; end
                   end
                3: if (cmd == 8'h02 && nbits == 8) begin
                        mem[addr[17:0]] = sh;
                        addr = addr + 1;
                        nbits = 0;
                   end
                default: ;
                endcase
            end
        end
    end

    // Output: falling edge (SQI read: high nibble, then low)
    always @(negedge sck) begin
        if (!cs_n && mode == SPI && cmd == 8'h05 && phase == 5) begin
            #(TV) begin
                dout[1] = status[15 - (sbit % 16)];
                doe     = 4'b0010;
            end
            sbit = sbit + 1;
        end
        if (!cs_n && mode == SQI && (cmd == 8'h03 || cmd == 8'h05) && phase == 3) begin
            if (obit == 0) obyte = (cmd == 8'h05) ? (addr[0] ? status[7:0] : status[15:8])
                                                  : mem[addr[17:0]];
            #(TV) begin
                dout = (obit == 0) ? obyte[7:4] : obyte[3:0];
                doe  = 4'b1111;
            end
            if (obit == 1) addr = addr + 1;
            obit = 1 - obit;
        end
    end

    // Contention: the master must not drive while the SRAM outputs data
    always @(sio[0], sio[1], sio[2], sio[3]) begin
        if (doe != 0 && (^sio === 1'bx) && !cs_n)
            fail("contention on SIO (both sides drive)");
    end
endmodule
