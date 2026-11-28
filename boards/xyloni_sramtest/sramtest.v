// sramtest.v - Prueba aislada de la SRAM serie 23AA02M en la Xyloni (sin CPU)
//
// Mismos pines que updp11_xyloni (Pmod J3, docs/soc.md §6.3). Cada segundo,
// manejando los pines a mano con SCK ~1 MHz (clk / 32):
//
//   1. PINES: las cuatro líneas SIO en reposo y con cada una puesta a 0 por
//      separado (CS a 1): con los pull-up, "F" en reposo y solo la línea
//      bajada a 0 (L0=E, L1=D, L2=B, L3=7). Otra cosa: cruces o cortos.
//   2. RSTIO (FFh con las cuatro líneas a 1) y RDSR (05h) en SPI: el registro
//      de estado por SO. Al arrancar vale 4014h (secuencial, SPI).
//   3. EQIO (38h en SPI); WRSR (01h) en SQI con la fuerza (DRV) y la velocidad
//      (SR) de las salidas de la SRAM, que cambian en cada vuelta (DRV = bits
//      2-0 de la vuelta, SR = bits 4-3); RDSR en SQI: el valor escrito, con
//      PROT (bits 12-11) a 10.
//   4. 256 escrituras (02h) de 8 bytes en SQI, cada una leída (03h) y
//      comparada; cuenta los errores y guarda el primero.
//   5. RSTIO, para volver a SPI en la vuelta siguiente.
//
// Escribe el resultado por la UART de la consola (115200 8N1) y en los LEDs:
// LED1 latido, LED2 RDSR en SPI bien, LED3 paso a SQI bien, LED4 lectura bien.

module sramtest (
    input  wire       clk,              // PLL, 31,25 MHz
    input  wire       pll_locked,
    input  wire       btn1_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire [3:0] led,

    output wire       sram_cs_n,
    output wire       sram_sck,
    output wire [3:0] sram_sio_o,
    output wire [3:0] sram_sio_oe,
    input  wire [3:0] sram_sio_i
);

    // ------------------------------------------------------------- reset
    reg [10:0] rcnt = 11'd0;
    reg        rst  = 1'b1;
    always @(posedge clk)
        if (!pll_locked || !btn1_n) begin rcnt <= 11'd0; rst <= 1'b1; end
        else if (!rcnt[10])         begin rcnt <= rcnt + 11'd1; rst <= 1'b1; end
        else                        rst <= 1'b0;

    // -------------------------------------------------------------- UART
    reg        txs;
    reg  [7:0] txd;
    wire       txb;
    updp11_uart #(.DIV(271)) uart (
        .clk(clk), .rst(rst), .tx_start(txs), .tx_data(txd), .tx_busy(txb), .txd(uart_tx),
        .rxd(1'b1), .rx_valid(), .rx_data(), .rx_ferr()
    );

    // Mensaje: texto alineado a la derecha en msg; se mandan los bytes no nulos
    // del más alto al más bajo
    reg  [8*96-1:0] msg;
    reg  [6:0]      mi;                 // byte siguiente + 1 (0: nada que mandar)
    reg             tguard;
    wire            msg_busy = (mi != 7'd0) || txb || tguard;

    function [7:0] hx(input [3:0] v);
        hx = (v < 4'd10) ? 8'h30 + v : 8'h37 + v;
    endfunction
    function [31:0] hx16(input [15:0] v);
        hx16 = {hx(v[15:12]), hx(v[11:8]), hx(v[7:4]), hx(v[3:0])};
    endfunction
    function [127:0] hx64(input [63:0] v);
        hx64 = {hx16(v[63:48]), hx16(v[47:32]), hx16(v[31:16]), hx16(v[15:0])};
    endfunction

    // ----------------------------------------------------------- pines
    reg        cs_n, sck;
    reg  [3:0] so, soe;
    reg  [3:0] si1, si;
    assign sram_cs_n   = cs_n;
    assign sram_sck    = sck;
    assign sram_sio_o  = so;
    assign sram_sio_oe = soe;

    // Motor de bits: e_n periodos de SCK (32 ciclos), SPI (1 bit por SIO0,
    // HOLD y SIO2 a 1, captura de SIO1) o SQI (4 bits, captura de los 4)
    reg        e_busy, e_quad;
    reg  [6:0] e_n;
    reg  [4:0] ph;
    reg  [3:0] e_oe;
    reg  [63:0] e_out, e_in;

    // -------------------------------------------------------- secuencia
    localparam
        S_WAIT = 0, S_IDLE = 1, S_LT = 2, S_LT2 = 3, S_MSG1 = 4,
        S_RST1 = 5, S_RST2 = 6, S_RST3 = 7,
        S_SR1 = 8, S_SR2 = 9, S_SR3 = 10, S_SR4 = 11,
        S_EQ1 = 12, S_EQ2 = 13, S_EQ3 = 14,
        S_QS1 = 15, S_QS2 = 16, S_QS3 = 17, S_QS4 = 18, S_QS5 = 19, S_MSG2 = 20,
        S_W1 = 21, S_W2 = 22, S_W3 = 23, S_W4 = 24,
        S_R1 = 25, S_R2 = 26, S_R3 = 27, S_R4 = 28, S_R5 = 29, S_MSG3 = 30,
        S_X1 = 31, S_X2 = 32, S_X3 = 33, S_END = 34, S_WR1 = 35, S_WR2 = 36;

    reg  [5:0]  st;
    reg  [24:0] wt;                     // espera
    reg  [1:0]  li;                     // línea en la prueba de pines
    reg  [3:0]  idle, lt0, lt1, lt2, lt3;
    reg  [15:0] sr_spi, sr_sqi;
    reg  [63:0] pat, rd;
    reg  [7:0]  vuelta;
    reg  [7:0]  j;                      // transferencia de la vuelta
    reg  [15:0] nerr;
    reg  [63:0] lfsr, e_pat, e_rd;      // patrones; primer error
    wire [2:0]  drv = vuelta[2:0];
    wire [1:0]  srt = vuelta[4:3];
    wire [15:0] wrsr = {2'b01, 1'b0, 2'b00, 2'b00, 1'b0, 3'b000, srt, drv};
    reg  [24:0] beat = 25'd0;
    reg         ok_spi, ok_sqi, ok_rd;

    assign led = {ok_rd, ok_sqi, ok_spi, beat[23]};

    // Arranca el motor
    task go(input quad, input [6:0] n, input [3:0] oe, input [63:0] out);
        begin
            e_quad <= quad; e_n <= n; e_oe <= oe; e_out <= out; e_busy <= 1'b1; ph <= 5'd0;
        end
    endtask

    always @(posedge clk) begin
        si1  <= sram_sio_i;
        si   <= si1;
        beat <= beat + 25'd1;
        txs  <= 1'b0;
        tguard <= 1'b0;
        if (rst) begin
            st <= S_WAIT; wt <= 25'd0; cs_n <= 1'b1; sck <= 1'b0; so <= 4'hF; soe <= 4'h0;
            e_busy <= 1'b0; mi <= 7'd0; vuelta <= 8'd0;
            ok_spi <= 1'b0; ok_sqi <= 1'b0; ok_rd <= 1'b0;
            msg <= {8'd13, 8'd10, "sramtest: 23AA02M en J3", 8'd13, 8'd10};
            mi  <= 7'd96;
        end else begin
            // ---- UART: un byte cada vez
            if (mi != 7'd0 && !txb && !tguard && !txs) begin
                if (msg[8*(mi-1) +: 8] != 8'd0) begin
                    txd <= msg[8*(mi-1) +: 8]; txs <= 1'b1; tguard <= 1'b1;
                end
                mi <= mi - 7'd1;
            end

            // ---- Motor de bits
            if (e_busy) begin
                ph <= ph + 5'd1;
                if (ph == 5'd0) begin
                    soe <= e_oe;
                    so  <= e_quad ? e_out[63:60] : {2'b11, 1'b0, e_out[63]};
                end
                if (ph == 5'd16) sck <= 1'b1;
                if (ph == 5'd30) e_in <= e_quad ? {e_in[59:0], si} : {e_in[62:0], si[1]};
                if (ph == 5'd31) begin
                    sck   <= 1'b0;
                    e_out <= e_quad ? {e_out[59:0], 4'h0} : {e_out[62:0], 1'b0};
                    e_n   <= e_n - 7'd1;
                    if (e_n == 7'd1) e_busy <= 1'b0;
                end
            end

            // ---- Secuencia
            if (wt != 25'd0) wt <= wt - 25'd1;
            else if (!e_busy) case (st)
            S_WAIT: begin st <= S_IDLE; wt <= 25'd31250; end    // 1 ms
            // 1. Pines
            S_IDLE: begin idle <= si; li <= 2'd0; st <= S_LT; end
            S_LT:   begin soe <= 4'b0001 << li; so <= 4'h0; wt <= 25'd31250; st <= S_LT2; end
            S_LT2:  begin
                case (li) 2'd0: lt0 <= si; 2'd1: lt1 <= si; 2'd2: lt2 <= si; default: lt3 <= si; endcase
                soe <= 4'h0; so <= 4'hF; wt <= 25'd31250;
                li  <= li + 2'd1;
                st  <= (li == 2'd3) ? S_MSG1 : S_LT;
            end
            S_MSG1: if (!msg_busy) begin
                msg <= {"V", hx16({8'd0, vuelta}), " PINES reposo=", hx(idle), " L0=", hx(lt0),
                        " L1=", hx(lt1), " L2=", hx(lt2), " L3=", hx(lt3), 8'd13, 8'd10};
                mi  <= 7'd96;
                st  <= S_RST1;
            end
            // 2. RSTIO y RDSR en SPI
            S_RST1: begin cs_n <= 1'b0; st <= S_RST2; end
            S_RST2: begin go(1'b1, 7'd8, 4'b1111, {64{1'b1}}); st <= S_RST3; end
            S_RST3: begin cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_SR1; end
            S_SR1:  begin cs_n <= 1'b0; go(1'b0, 7'd8, 4'b1101, {8'h05, 56'd0}); st <= S_SR2; end
            S_SR2:  begin go(1'b0, 7'd16, 4'b1101, 64'd0); st <= S_SR3; end
            S_SR3:  begin sr_spi <= e_in[15:0]; cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_EQ1; end
            // 3. EQIO y RDSR en SQI
            S_EQ1:  begin cs_n <= 1'b0; go(1'b0, 7'd8, 4'b1101, {8'h38, 56'd0}); st <= S_EQ2; end
            S_EQ2:  begin cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_WR1; end
            S_WR1:  begin cs_n <= 1'b0; go(1'b1, 7'd6, 4'b1111, {8'h01, wrsr, 40'd0}); st <= S_WR2; end
            S_WR2:  begin cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_QS1; end
            S_QS1:  begin cs_n <= 1'b0; go(1'b1, 7'd2, 4'b1111, {8'h05, 56'd0}); st <= S_QS2; end
            S_QS2:  begin go(1'b1, 7'd2, 4'b0000, 64'd0); st <= S_QS3; end     // espera
            S_QS3:  begin go(1'b1, 7'd4, 4'b0000, 64'd0); st <= S_QS4; end     // 2 bytes
            S_QS4:  begin sr_sqi <= e_in[15:0]; cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_MSG2; end
            S_MSG2: if (!msg_busy) begin
                ok_spi <= (sr_spi[12:11] == 2'b00) && (sr_spi != 16'hFFFF) && (sr_spi != 16'h0000);
                ok_sqi <= (sr_sqi == (wrsr | 16'h1000));
                msg <= {"  RDSR SPI=", hx16(sr_spi), " (4014)  SQI=", hx16(sr_sqi), " (",
                        hx16(wrsr | 16'h1000), ")", 8'd13, 8'd10};
                mi  <= 7'd96;
                j    <= 8'd0;
                nerr <= 16'd0;
                lfsr <= 64'h0123456789ABCDEF ^ {8{vuelta}};
                st  <= S_W1;
            end
            // 4. Escritura y lectura en SQI
            S_W1:   begin
                pat  <= lfsr;
                lfsr <= {lfsr[62:0], lfsr[63] ^ lfsr[62] ^ lfsr[60] ^ lfsr[59]};
                cs_n <= 1'b0; go(1'b1, 7'd8, 4'b1111, {8'h02, 4'd0, 3'd0, vuelta[5:0], j, 3'b000, 32'd0});
                st <= S_W2;
            end
            S_W2:   begin go(1'b1, 7'd16, 4'b1111, pat); st <= S_W3; end
            S_W3:   begin cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd100; st <= S_R1; end
            S_R1:   begin cs_n <= 1'b0; go(1'b1, 7'd8, 4'b1111, {8'h03, 4'd0, 3'd0, vuelta[5:0], j, 3'b000, 32'd0}); st <= S_R2; end
            S_R2:   begin go(1'b1, 7'd2, 4'b0000, 64'd0); st <= S_R3; end      // espera
            S_R3:   begin go(1'b1, 7'd16, 4'b0000, 64'd0); st <= S_R4; end
            S_R4:   begin
                cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd10;
                if (e_in != pat) begin
                    if (nerr == 16'd0) begin e_pat <= pat; e_rd <= e_in; end
                    nerr <= nerr + 16'd1;
                end
                j  <= j + 8'd1;
                st <= (j == 8'd255) ? S_MSG3 : S_W1;
            end
            S_MSG3: if (!msg_busy) begin
                ok_rd <= (nerr == 16'd0);
                if (nerr == 16'd0)
                    msg <= {"  DRV=", hx({1'b0, drv}), " SR=", hx({2'b0, srt}),
                            " errores=0000/0100 BIEN", 8'd13, 8'd10};
                else
                    msg <= {"  DRV=", hx({1'b0, drv}), " SR=", hx({2'b0, srt}), " errores=",
                            hx16(nerr), "/0100 esc=", hx64(e_pat), " lei=", hx64(e_rd), 8'd13, 8'd10};
                mi  <= 7'd96;
                st  <= S_X1;
            end
            // 5. RSTIO (vuelta a SPI) y espera hasta la vuelta siguiente
            S_X1:   begin cs_n <= 1'b0; go(1'b1, 7'd8, 4'b1111, {64{1'b1}}); st <= S_X2; end
            S_X2:   begin cs_n <= 1'b1; soe <= 4'h0; wt <= 25'd31250000; st <= S_X3; end   // 1 s
            S_X3:   begin vuelta <= vuelta + 8'd1; st <= S_IDLE; end
            default: st <= S_WAIT;
            endcase
        end
    end

endmodule
