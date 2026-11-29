// i2c_eeprom.v - EEPROM-like I2C slave model (256 bytes, one-byte pointer)
//
// On an open-collector bus: scl and sda are the lines (with pull-ups in the
// testbench) and scl_low / sda_low are what the slave pulls to 0. Write:
// address, pointer and data; read: address with R/W at 1 and bytes from the
// pointer (sequential read). STRETCH: ns that SCL is held low after each
// bit. Counts the STARTs (repeated ones too) and STOPs it sees.
`timescale 1ns/1ps

module i2c_eeprom #(
    parameter [6:0] ADDR    = 7'h50,
    parameter       STRETCH = 0
) (
    input  wire scl,
    input  wire sda,
    output reg  scl_low,
    output reg  sda_low
);
    reg  [7:0] mem [0:255];
    reg  [7:0] sh, ptr;
    reg        rw, first, m_nak;
    integer    st = 0, bitc = 0, nstart = 0, nstop = 0, i;

    initial begin
        scl_low = 0; sda_low = 0;
        for (i = 0; i < 256; i = i + 1) mem[i] = 8'hEE;
    end

    always @(negedge sda) if (scl === 1'b1) begin       // START
        // the SCL falling edge that closes the START is not a bit
        st = 1; bitc = -1; sda_low = 0; nstart = nstart + 1;
    end
    always @(posedge sda) if (scl === 1'b1) begin       // STOP
        st = 0; sda_low = 0; nstop = nstop + 1;
    end
    always @(posedge scl) begin
        if ((st == 1 || st == 2) && bitc < 8) sh = {sh[6:0], sda};
        else if (st == 3 && bitc == 8) m_nak = sda;
    end
    always @(negedge scl) if (st != 0) begin
        bitc = bitc + 1;
        if (bitc == 8) begin                            // ACK phase
            if (st == 1) begin
                if (sh[7:1] == ADDR) begin sda_low = 1; rw = sh[0]; first = 1; end
                else st = 0;                            // not addressed to me: NACK
            end else if (st == 2) begin
                if (first) ptr = sh; else begin mem[ptr] = sh; ptr = ptr + 1; end
                first = 0;
                sda_low = 1;
            end else
                sda_low = 0;                            // release: master's ACK
        end else if (bitc == 9) begin
            bitc = 0;
            if (st == 1) st = rw ? 3 : 2;
            else if (st == 3 && m_nak) st = 0;
            if (st == 3) begin
                sh = mem[ptr]; ptr = ptr + 1;
                sda_low = !sh[7];
            end else
                sda_low = 0;
        end else if (st == 3)
            sda_low = !sh[7 - bitc];
        if (STRETCH > 0) begin
            scl_low = 1; #(STRETCH) scl_low = 0;
        end
    end
endmodule
