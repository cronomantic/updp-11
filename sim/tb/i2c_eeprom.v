// i2c_eeprom.v - Modelo de esclavo I²C tipo EEPROM (256 bytes, puntero de un byte)
//
// En un bus de colector abierto: scl y sda son las líneas (con pull-up en el
// banco de pruebas) y scl_low / sda_low, lo que el esclavo tira a 0. Escritura:
// dirección, puntero y datos; lectura: dirección con R/W a 1 y bytes desde el
// puntero (lectura secuencial). STRETCH: ns que retiene SCL a 0 tras cada bit.
// Cuenta los START (también los repetidos) y los STOP que ve.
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
        // el flanco de bajada de SCL que cierra el START no es un bit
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
        if (bitc == 8) begin                            // fase del ACK
            if (st == 1) begin
                if (sh[7:1] == ADDR) begin sda_low = 1; rw = sh[0]; first = 1; end
                else st = 0;                            // no es para mí: NACK
            end else if (st == 2) begin
                if (first) ptr = sh; else begin mem[ptr] = sh; ptr = ptr + 1; end
                first = 0;
                sda_low = 1;
            end else
                sda_low = 0;                            // suelta: ACK del maestro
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
