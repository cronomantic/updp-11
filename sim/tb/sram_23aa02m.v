// sram_23aa02m.v - Modelo de simulación de la SRAM serie Microchip 23AA02M
//
// Lo que usa el controlador (hoja de datos DS20006861A): 256 KB, modo
// secuencial, órdenes READ (03h), WRITE (02h), EQIO (38h), RSTIO (FFh) y RDSR
// (05h, registro de estado: 4014h en SPI, 5014h en SQI), en SPI (al arrancar)
// y SQI. Muestrea en el flanco de subida de SCK y saca los
// datos tV tras el de bajada (modo 0). Avisa con "FAIL" de lo que el
// controlador no debería hacer: órdenes desconocidas, SCK demasiado rápido,
// conflictos en SIO o accesos antes de estar en SQI.

`timescale 1ns/1ps

module sram_23aa02m #(
    parameter real TV   = 8.0,          // salida válida tras el flanco de bajada (ns)
    parameter real TMIN = 30.0          // periodo mínimo de SCK que se acepta (ns, 03h: 40 MHz -> 25)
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
    integer     nbits;                  // bits recibidos en esta selección
    integer     phase;                  // 0 orden, 1 dirección, 2 espera, 3 datos
    reg  [7:0]  obyte;
    integer     obit;
    realtime    last_rise = 0;
    integer     errors = 0;
    integer     sbit;                   // bit del registro de estado (RDSR en SPI)
    reg  [15:0] wsr = 16'h4014;         // parte escribible (WRSR en SQI): modo, página, SR, DRV
    wire [15:0] status = (wsr & 16'hC11F) | (mode == SQI ? 16'h1000 : 16'h0000);

    task fail(input [8*60-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 10) $display("FAIL: 23AA02M (t=%0t): %0s", $time, msg);
        end
    endtask

    // Selección
    always @(negedge cs_n) begin
        nbits = 0; phase = 0; cmd = 8'h00; addr = 24'd0; sh = 8'h00;
    end
    always @(posedge cs_n) begin
        doe = 4'b0000;
        if (cmd == 8'hFF) mode = SPI;                                   // RSTIO
        else if (cmd == 8'h38 && mode == SPI && phase == 0) mode = SQI; // EQIO
    end

    // Entrada: flanco de subida
    always @(posedge sck) begin
        if (!cs_n) begin
            if ($realtime - last_rise < TMIN && last_rise > 0) fail("SCK demasiado rápido");
            last_rise = $realtime;
            if (mode == SPI) begin
                // SPI: un bit por SIO0 (solo RSTIO y EQIO)
                sh = {sh[6:0], sio[0]};
                nbits = nbits + 1;
                if (nbits == 8 && phase == 0) begin
                    cmd = sh;
                    if (sh == 8'h05) begin phase = 5; sbit = 0; end
                    else if (sh != 8'hFF && sh != 8'h38) fail("orden en modo SPI distinta de RSTIO/EQIO/RDSR");
                    if (sh == 8'h38 && sio[3] !== 1'b1) fail("EQIO con HOLD (SIO3) a 0");
                end
            end else begin
                // SQI: cuatro bits por flanco
                if (!(phase == 3 && (cmd == 8'h03 || cmd == 8'h05)) && phase != 2) begin   // lectura y espera: nadie conduce
                    if (^sio === 1'bx) fail("SIO indefinido en un flanco de entrada");
                    sh = {sh[3:0], sio};
                end
                nbits = nbits + 4;
                case (phase)
                0: if (nbits == 8) begin
                        cmd = sh;
                        nbits = 0;
                        if (sh == 8'h03 || sh == 8'h02) phase = 1;
                        else if (sh == 8'h05) begin phase = 2; addr = 24'd0; end   // espera y estado
                        else if (sh == 8'h01) phase = 6;                            // WRSR
                        else if (sh != 8'hFF) fail("orden desconocida en SQI");
                        else phase = 4;                                 // RSTIO: resto ignorado
                   end
                1: begin
                        addr = {addr[19:0], sio};
                        if (nbits == 24) begin
                            nbits = 0;
                            phase = (cmd == 8'h03) ? 2 : 3;
                        end
                   end
                2: if (nbits == 8) begin nbits = 0; phase = 3; obit = 0; end  // espera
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

    // Salida: flanco de bajada (lectura SQI: nibble alto y luego bajo)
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

    // Conflictos: el maestro no debe conducir mientras la SRAM saca datos
    always @(sio[0], sio[1], sio[2], sio[3]) begin
        if (doe != 0 && (^sio === 1'bx) && !cs_n)
            fail("conflicto en SIO (los dos conducen)");
    end
endmodule
