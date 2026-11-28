// sdcard_model.v - Modelo de simulación de una tarjeta SD en modo SPI
//
// Lo que usa updp11_sdspi: CMD0, CMD8, CMD55 + ACMD41, CMD58, CMD16, CMD17
// (leer un bloque) y CMD24 (escribir un bloque). SDHC (HC = 1: dirección en
// bloques) o SDSC (HC = 0: dirección en bytes). Modo 0: muestrea MOSI al subir
// SCK y cambia MISO al bajar. Avisa con "FAIL" de lo que el controlador no
// debería hacer: órdenes desconocidas o mal formadas, CRC mal en CMD0/CMD8,
// SCK de más de 400 kHz antes de terminar la inicialización, accesos sin
// inicializar o fuera de la tarjeta.

`timescale 1ns/1ps

module sdcard_model #(
    parameter HC      = 1,              // 1: SDHC, 0: SDSC
    parameter BLOCKS  = 40000,          // bloques de 512 bytes (8 RK05 = 38976)
    parameter BUSY    = 3,              // respuestas "ocupada" de ACMD41 antes de estar lista
    parameter real TSLOW = 2400.0       // periodo mínimo de SCK al inicializar (ns, ~400 kHz)
) (
    input  wire cs_n,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
    reg  [7:0] mem [0:BLOCKS*512-1];
    integer    i, errors = 0;

    // Contenido inicial: E5 ("formateada") y, con +sdimg=fichero, una imagen en
    // hexadecimal con direcciones de byte (@dir)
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

    // ---------------------------------------------------------- estado
    reg        idle_st = 1'b1;          // en "idle" hasta que ACMD41 termina
    reg        ready_st = 1'b0;
    reg        app = 1'b0;              // la orden anterior fue CMD55
    integer    busy_left = BUSY;
    realtime   last_rise = 0;

    // Recepción de bytes por MOSI
    reg  [7:0]  rx;
    integer     rbits = 0;
    reg  [47:0] cmd;                    // orden en curso (6 bytes)
    integer     cbytes = 0;

    // Transmisión: cola de bytes a mandar por MISO
    reg  [7:0]  txq [0:1023];
    integer     tq_h = 0, tq_t = 0;
    reg  [7:0]  tx = 8'hFF;
    integer     tbits = 8;

    // Escritura de un bloque (CMD24)
    integer     wstate = 0;             // 0 nada, 1 esperando el testigo, 2 datos, 3 CRC
    integer     wcount;
    integer     waddr;

    task push(input [7:0] b);
        begin txq[tq_t % 1024] = b; tq_t = tq_t + 1; end
    endtask

    // Al seleccionar: el bit 7 del primer byte (FF) ya está en MISO antes de la
    // primera subida; cada bajada pone el bit siguiente
    always @(negedge cs_n) begin
        rbits = 0; tbits = 1; tx = 8'hFF; miso = 1'b1;
    end
    always @(posedge cs_n) begin
        miso = 1'b1;
        if (wstate != 0) fail("CS a 1 en mitad de una escritura");
        cbytes = 0; tq_h = tq_t;
    end

    // Entrada: flanco de subida
    always @(posedge sck) begin
        if (!ready_st && last_rise > 0 && ($realtime - last_rise) < TSLOW && !cs_n)
            fail("SCK de más de 400 kHz antes de inicializar");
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

    // Salida: flanco de bajada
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
                else if (b != 8'hFF) fail("byte inesperado antes del testigo de escritura");
            end else if (wstate == 2) begin
                if (waddr + wcount < BLOCKS * 512) mem[waddr + wcount] = b;
                wcount = wcount + 1;
                if (wcount == 512) begin wstate = 3; wcount = 0; end
            end else if (wstate == 3) begin
                wcount = wcount + 1;
                if (wcount == 2) begin
                    wstate = 0;
                    push(8'hE5);                                    // datos aceptados (xxx0 0101)
                    for (k = 0; k < 5; k = k + 1) push(8'h00);      // ocupada
                end
            end else if (cbytes == 0) begin
                if (b[7:6] == 2'b01) begin cmd = {b, 40'd0}; cbytes = 1; end
                else if (b != 8'hFF) fail("byte fuera de una orden");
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
            if (cmd[0] != 1'b1) fail("orden sin el bit de fin");
            if ((n == 0 || n == 8) && cmd[7:1] != crc7(cmd[47:8])) fail("CRC mal en CMD0/CMD8");
            if (app && n == 41) begin                               // ACMD41
                app = 1'b0;
                if (HC && !arg[30]) fail("ACMD41 sin HCS con una SDHC");
                if (busy_left > 0) begin busy_left = busy_left - 1; r1(8'h01); end
                else begin idle_st = 1'b0; ready_st = 1'b1; r1(8'h00); end
            end else begin
                app = 1'b0;
                case (n)
                0:  begin idle_st = 1'b1; ready_st = 1'b0; busy_left = BUSY; r1(8'h01); end
                8:  begin
                        r1({7'd0, idle_st});
                        push(8'h00); push(8'h00); push({4'd0, arg[11:8]}); push(arg[7:0]);
                        if (arg[11:0] != 12'h1AA) fail("CMD8 con argumento distinto de 1AA");
                    end
                55: begin app = 1'b1; r1({7'd0, idle_st}); end
                58: begin
                        r1({7'd0, idle_st});
                        push({1'b1, HC[0] & ready_st, 6'd0}); push(8'hFF); push(8'h80); push(8'h00);
                    end
                16: begin
                        r1({7'd0, idle_st});
                        if (arg != 512) fail("CMD16 con tamaño distinto de 512");
                    end
                17, 24: begin
                        if (!ready_st) begin fail("lectura/escritura sin inicializar"); r1(8'h04); end
                        else begin
                            a = HC ? arg * 512 : arg;
                            if (!HC && arg[8:0] != 0) fail("SDSC: dirección no alineada a 512");
                            if (a >= BLOCKS * 512) begin fail("bloque fuera de la tarjeta"); r1(8'h40); end
                            else if (n == 17) begin
                                r1(8'h00);
                                for (k = 0; k < 1 + ($random & 3); k = k + 1) push(8'hFF);  // espera
                                push(8'hFE);
                                for (k = 0; k < 512; k = k + 1) push(mem[a + k]);
                                push(8'h12); push(8'h34);                                     // CRC (no se mira)
                            end else begin
                                r1(8'h00);
                                wstate = 1; waddr = a;
                            end
                        end
                    end
                default: begin fail("orden desconocida"); r1(8'h04); end
                endcase
            end
        end
    endtask
endmodule
