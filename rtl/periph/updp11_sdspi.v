// updp11_sdspi.v - Tarjeta SD en modo SPI: inicialización y bloques de 512 bytes
//
// Ver docs/soc.md §8 (aún no está en el SoC). Al salir del reset espera PWR_CYC ciclos, da 80 ciclos
// de reloj con CS a 1 y la inicializa a SCK lento (SLOW_HALF): CMD0, CMD8 (si
// no la reconoce, es una SD v1), CMD55 + ACMD41 hasta que deja de estar
// ocupada, CMD58 (CCS: SDHC/SDXC, direcciones por bloque) y, en una SDSC,
// CMD16 (512). Después pasa a SCK rápido (FAST_HALF) y sube ready; si algo
// falla, init_err.
//
// Una operación: start (con ready y sin busy) con lba (bloque de 512 bytes,
// 23 bits: hasta 4 GB) y we. Lectura (CMD17): cada byte sale por rd_data con
// rd_valid, que se mantiene hasta que rd_ready lo acepta; hasta entonces no se
// pide el siguiente a la tarjeta. Escritura (CMD24): el byte se toma en el
// ciclo en que wr_ready (combinacional) y wr_valid están a 1; el que escribe
// mantiene wr_valid y el dato hasta entonces. Al acabar, done (un ciclo), con
// err si la tarjeta rechazó la orden o no respondió a tiempo.
//
// Modo 0: SCK en reposo a 0, MOSI cambia al bajar SCK, MISO se toma al subir.

module updp11_sdspi #(
    parameter SLOW_HALF = 40,           // ciclos por medio periodo al inicializar (31,25 MHz: 390 kHz)
    parameter FAST_HALF = 2,            // después (31,25 MHz: 7,8 MHz)
    parameter PWR_CYC   = 31250         // espera inicial (1 ms)
) (
    input  wire        clk,
    input  wire        rst,
    output reg         ready,
    output reg         init_err,
    output reg         hc,              // SDHC/SDXC

    input  wire        start,
    input  wire        we,
    input  wire [22:0] lba,
    output wire        busy,
    output reg         done,
    output reg         err,

    output reg         rd_valid,
    output reg  [7:0]  rd_data,
    input  wire        rd_ready,
    output wire        wr_ready,
    input  wire        wr_valid,
    input  wire [7:0]  wr_data,

    output reg         sclk,
    output reg         cs_n,
    output reg         mosi,
    input  wire        miso
);

    // ------------------------------------------------------- byte por SPI
    reg         slow;                   // SCK lento (inicialización)
    reg         x_go, x_busy, x_ph;
    reg  [7:0]  x_out, x_in, x_cnt;
    reg  [2:0]  x_bit;
    reg         miso_q;
    wire [7:0]  half_m1 = slow ? SLOW_HALF - 1 : FAST_HALF - 1;

    // ---------------------------------------------------------- secuencia
    localparam
        S_PWR = 5'd0, S_CLK = 5'd1, S_CMD = 5'd2, S_GAP = 5'd3,
        S_I0 = 5'd4, S_I8 = 5'd5, S_I55 = 5'd6, S_I41 = 5'd7, S_I58 = 5'd8, S_I16 = 5'd9,
        S_IEND = 5'd10, S_FAIL = 5'd11, S_IDLE = 5'd12,
        S_RCMD = 5'd13, S_RTOK = 5'd14, S_RDATA = 5'd15, S_RHAND = 5'd16, S_RCRC = 5'd17,
        S_WCMD = 5'd18, S_WTOK = 5'd19, S_WDATA = 5'd20, S_WCRC = 5'd21, S_WRESP = 5'd22,
        S_WBUSY = 5'd23;

    reg  [4:0]  st, ret;                // estado; vuelta de S_CMD / S_GAP
    reg  [23:0] cnt;                    // esperas, reintentos y tiempos límite
    reg  [9:0]  n;                      // bytes
    reg         v2;                     // SD v2 (contestó a CMD8)
    reg         op, op_err;
    reg  [22:0] blk;
    // Un solo incremento de cada contador (si no, la síntesis hace uno por estado)
    wire [23:0] cnt_1 = cnt + 24'd1;
    wire [9:0]  n_1   = n + 10'd1;

    // Orden: S_CMD manda 0xFF, los 6 bytes y espera R1 (y 4 bytes más si c_long).
    // Los bytes se forman a partir del número de orden.
    reg  [5:0]  cidx;
    reg  [2:0]  c_i;
    reg         c_long, c_resp;
    reg  [7:0]  r1;
    reg  [31:0] r32;
    wire        c_blk  = (cidx == 6'd17) || (cidx == 6'd24);
    wire [31:0] c_arg  = c_blk ? (hc ? {9'd0, blk} : {blk, 9'd0}) :
                         (cidx == 6'd8)  ? 32'h000001AA :
                         (cidx == 6'd16) ? 32'h00000200 :
                         (cidx == 6'd41 && v2) ? 32'h40000000 : 32'd0;
    wire [7:0]  c_crc  = (cidx == 6'd0) ? 8'h95 : (cidx == 6'd8) ? 8'h87 : 8'h01;
    reg  [7:0]  c_byte;
    always @* begin
        case (c_i)
        3'd1: c_byte = {2'b01, cidx};
        3'd2: c_byte = c_arg[31:24];
        3'd3: c_byte = c_arg[23:16];
        3'd4: c_byte = c_arg[15:8];
        3'd5: c_byte = c_arg[7:0];
        3'd6: c_byte = c_crc;
        default: c_byte = 8'hFF;
        endcase
    end

    assign busy     = (st != S_IDLE);
    assign wr_ready = (st == S_WDATA) && !x_busy && !x_go;
    wire   x_free   = !x_busy && !x_go;

    task cmd(input [5:0] idx, input lng, input [4:0] back);
        begin
            cidx <= idx; c_i <= 3'd0; c_long <= lng; c_resp <= 1'b0;
            ret <= back; st <= S_CMD; cs_n <= 1'b0;
        end
    endtask

    task xfer(input [7:0] b);
        begin x_out <= b; x_go <= 1'b1; end
    endtask

    task finish(input e);               // CS a 1, un byte de reloj y a S_IDLE
        begin op_err <= op_err | e; ret <= S_IDLE; st <= S_GAP; end
    endtask

    always @(posedge clk) begin
        miso_q <= miso;
        done   <= 1'b0;
        x_go   <= 1'b0;
        if (rst) begin
            st <= S_PWR; cnt <= 24'd0; ready <= 1'b0; init_err <= 1'b0; hc <= 1'b0; v2 <= 1'b0;
            cs_n <= 1'b1; sclk <= 1'b0; mosi <= 1'b1; slow <= 1'b1;
            x_busy <= 1'b0; rd_valid <= 1'b0; err <= 1'b0; op <= 1'b0; op_err <= 1'b0;
        end else begin
            // ---- motor de bytes
            if (x_go) begin
                x_busy <= 1'b1; x_ph <= 1'b0; x_bit <= 3'd0; x_cnt <= half_m1;
                mosi   <= x_out[7];
            end else if (x_busy) begin
                if (x_cnt != 8'd0) x_cnt <= x_cnt - 8'd1;
                else begin
                    x_cnt <= half_m1;
                    if (!x_ph) begin
                        sclk <= 1'b1; x_ph <= 1'b1;
                        x_in <= {x_in[6:0], (FAST_HALF == 1 && !slow) ? miso : miso_q};
                    end else begin
                        sclk <= 1'b0; x_ph <= 1'b0;
                        if (x_bit == 3'd7) x_busy <= 1'b0;
                        else begin
                            x_bit <= x_bit + 3'd1;
                            x_out <= {x_out[6:0], 1'b1};
                            mosi  <= x_out[6];
                        end
                    end
                end
            end

            // ---- secuencia (avanza cuando el motor está libre)
            if (x_free) case (st)
            S_PWR: begin
                cnt <= cnt_1;
                if (cnt == PWR_CYC) begin cnt <= 24'd0; n <= 10'd0; st <= S_CLK; end
            end
            S_CLK: begin                                        // 80 ciclos con CS a 1
                if (n == 10'd10) cmd(6'd0, 1'b0, S_I0);
                else begin n <= n_1; xfer(8'hFF); end
            end

            // ---- orden genérica
            S_CMD: begin
                if (c_i != 3'd7) begin
                    xfer(c_byte);
                    c_i <= c_i + 3'd1;
                    n   <= 10'd0;
                end else if (!c_resp) begin
                    // R1: el primer byte con el bit 7 a 0 (hasta 16 intentos)
                    if (n != 10'd0 && !x_in[7]) begin
                        r1 <= x_in; c_resp <= 1'b1; n <= 10'd0;
                        if (!c_long) st <= ret;
                        else xfer(8'hFF);
                    end else if (n == 10'd17) begin r1 <= 8'hFF; st <= ret; end
                    else begin n <= n_1; xfer(8'hFF); end
                end else begin
                    r32 <= {r32[23:0], x_in};                    // R3/R7: 4 bytes más
                    n   <= n + 10'd1;
                    if (n == 10'd3) st <= ret;
                    else xfer(8'hFF);
                end
            end
            S_GAP: begin                                        // CS a 1 y un byte de reloj
                if (!cs_n) begin cs_n <= 1'b1; xfer(8'hFF); end
                else begin
                    st <= ret;
                    if (op && ret == S_IDLE) begin done <= 1'b1; err <= op_err; op <= 1'b0; end
                end
            end

            // ---- inicialización
            S_I0: begin                                         // CMD0 hecho
                cs_n <= 1'b1;
                if (r1 == 8'h01) begin cnt <= 24'd0; cmd(6'd8, 1'b1, S_I8); end
                else if (cnt == 24'd100) st <= S_FAIL;
                else begin cnt <= cnt_1; cmd(6'd0, 1'b0, S_I0); end
            end
            S_I8: begin                                         // CMD8: v2 si contesta 1AA
                cs_n <= 1'b1;
                v2   <= !r1[2];
                if (!r1[2] && r32[11:0] != 12'h1AA) st <= S_FAIL;
                else cmd(6'd55, 1'b0, S_I55);
            end
            S_I55: begin cs_n <= 1'b1; cmd(6'd41, 1'b0, S_I41); end
            S_I41: begin
                cs_n <= 1'b1;
                if (r1 == 8'h00) begin
                    if (v2) cmd(6'd58, 1'b1, S_I58);
                    else    cmd(6'd16, 1'b0, S_I16);
                end else if (r1 != 8'h01 || cnt == 24'd3000) st <= S_FAIL;     // ~2 s
                else begin cnt <= cnt_1; cmd(6'd55, 1'b0, S_I55); end
            end
            S_I58: begin
                cs_n <= 1'b1;
                if (r1 != 8'h00) st <= S_FAIL;
                else if (r32[30]) begin hc <= 1'b1; st <= S_IEND; end
                else cmd(6'd16, 1'b0, S_I16);
            end
            S_I16: begin
                cs_n <= 1'b1;
                st   <= (r1 == 8'h00) ? S_IEND : S_FAIL;
            end
            S_IEND: begin slow <= 1'b0; ret <= S_IDLE; st <= S_GAP; end
            S_FAIL: begin init_err <= 1'b1; cs_n <= 1'b1; end            // se queda aquí

            // ---- operaciones
            S_IDLE: if (!ready) ready <= 1'b1;                  // inicialización terminada
            else if (start) begin
                op <= 1'b1; op_err <= 1'b0; blk <= lba;
                if (we) cmd(6'd24, 1'b0, S_WCMD);
                else    cmd(6'd17, 1'b0, S_RCMD);
            end

            // Lectura: testigo FE, 512 bytes, 2 de CRC
            S_RCMD: begin
                if (r1 != 8'h00) finish(1'b1);
                else begin cnt <= 24'd0; st <= S_RTOK; xfer(8'hFF); end
            end
            S_RTOK: begin
                if (x_in == 8'hFE) begin n <= 10'd0; st <= S_RDATA; xfer(8'hFF); end
                else if (x_in != 8'hFF || cnt == 24'd200000) finish(1'b1);  // error o > 100 ms
                else begin cnt <= cnt_1; xfer(8'hFF); end
            end
            S_RDATA: begin rd_data <= x_in; rd_valid <= 1'b1; st <= S_RHAND; end
            S_RHAND: if (rd_ready) begin
                rd_valid <= 1'b0;
                n <= n_1;
                st <= (n == 10'd511) ? S_RCRC : S_RDATA;
                if (n == 10'd511) n <= 10'd0;
                xfer(8'hFF);
            end
            S_RCRC: begin
                if (n == 10'd1) finish(1'b0);
                else begin n <= n_1; xfer(8'hFF); end
            end

            // Escritura: FF, testigo FE, 512 bytes, 2 de CRC, respuesta y ocupada
            S_WCMD: begin
                if (r1 != 8'h00) finish(1'b1);
                else begin n <= 10'd0; st <= S_WTOK; xfer(8'hFF); end
            end
            S_WTOK: begin st <= S_WDATA; xfer(8'hFE); end
            S_WDATA: if (wr_valid) begin
                xfer(wr_data);
                n <= n_1;
                if (n == 10'd511) begin n <= 10'd0; st <= S_WCRC; end
            end
            S_WCRC: begin
                if (n == 10'd2) begin cnt <= 24'd0; st <= S_WRESP; end
                else n <= n_1;
                xfer(8'hFF);
            end
            S_WRESP: begin                                      // xxx0 0101: aceptados
                if (x_in[4:0] == 5'b00101) begin cnt <= 24'd0; st <= S_WBUSY; xfer(8'hFF); end
                else if (x_in != 8'hFF || cnt == 24'd16) finish(1'b1);
                else begin cnt <= cnt_1; xfer(8'hFF); end
            end
            S_WBUSY: begin                                      // 00 mientras está ocupada
                if (x_in != 8'h00) finish(1'b0);
                else if (cnt == 24'd1000000) finish(1'b1);       // > 500 ms
                else begin cnt <= cnt_1; xfer(8'hFF); end
            end
            default: st <= S_FAIL;
            endcase
        end
    end

endmodule
