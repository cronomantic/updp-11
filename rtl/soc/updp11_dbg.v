// updp11_dbg.v - Interfaz de depuración por la UART de la consola
//
// Ver docs/soc.md §7. Se pone entre la UART y la consola (DL11) y comparte la
// línea serie:
//
//  - Modo consola (normal): los bytes pasan tal cual en los dos sentidos.
//  - Para entrar en modo depuración el PC envía un BREAK (línea a 0 al menos
//    12 bits) y, en unos 50 ms desde que la línea vuelve a 1, la firma
//    A5 5A C3 3C. Un BREAK solo, o una firma sin BREAK, no hacen nada.
//  - Modo depuración: el PC manda órdenes de 6 bytes y la placa contesta con
//    5 (ver la tabla de órdenes abajo). La CPU sigue funcionando salvo que se
//    le ordene parar; si escribe en la consola, espera (XCSR no listo) y lo que
//    llega por la línea no le llega. Se vuelve a consola con la orden EXIT o
//    tras 3 s sin ninguna orden válida.
//
// Orden:     cmd, a (2 bytes, bajo primero), b (2 bytes), crc
// Respuesta: estado, valor (2 bytes), info, crc
// crc: CRC-8 (polinomio 07, inicial 00) de los bytes anteriores del paquete.
// info: bit 0 CPU parada, bits 2:1 causa (0 depurador, 1 HALT, 2 ruptura, 3 paso)
// Estado: 0 bien, 1 CRC mal (no se ejecuta), 2 orden desconocida, 3 error de
// bus, 4 la CPU no está parada.
//
//   01 PING            valor = 5501 (identificación y versión del protocolo)
//   02 STATUS          valor = PC si está parada
//   03 HALT            pedir parada (el PC consulta STATUS hasta verla)
//   04 RUN             continuar
//   05 STEP            una instrucción
//   06 RREG a          valor = registro a (0-7 R0-R7, 8 PSW); CPU parada
//   07 WREG a, b       registro a = b; CPU parada
//   08 RMEM a          valor = palabra en a (bus Wishbone; con la CPU en marcha también)
//   09 WMEM a, b       palabra en a = b
//   0A WMEMB a, b      byte en a = b[7:0]
//   0B SETBP a, b      punto de ruptura b[0] en la dirección a, activo si b[8]
//   0C EXIT            vuelta a modo consola (tras contestar)
//   0D SETSW a         interruptores de la consola (177570) = a
//   0E GETDISP         valor = registro de visualización de la consola

module updp11_dbg #(
    parameter DIV = 289                 // ciclos por bit de la UART
) (
    input  wire        clk,
    input  wire        rst,
    output wire        active,          // en modo depuración

    // UART
    input  wire        rxd,             // línea, para ver el BREAK
    input  wire        u_rx_valid,
    input  wire [7:0]  u_rx_data,
    input  wire        u_rx_ferr,
    output wire        u_tx_start,
    output wire [7:0]  u_tx_data,
    input  wire        u_tx_busy,

    // Consola (DL11)
    output wire        c_rx_valid,
    output wire [7:0]  c_rx_data,
    output wire        c_rx_ferr,
    input  wire        c_tx_start,
    input  wire [7:0]  c_tx_data,
    output wire        c_tx_busy,

    // Puerto de depuración del core
    output reg         dbg_halt,
    output reg         dbg_run,
    output reg         dbg_step,
    input  wire        cpu_halted,
    input  wire [1:0]  cpu_cause,
    output reg  [1:0]  dbg_bp_en,
    output reg  [15:0] dbg_bp0,
    output reg  [15:0] dbg_bp1,
    output reg  [3:0]  dbg_reg,
    input  wire [15:0] dbg_rdat,
    output reg         dbg_we,
    output reg  [15:0] dbg_wdat,

    // Maestro Wishbone B4 pipelined (memoria y E/S)
    output reg         m_cyc,
    output reg         m_stb,
    output reg         m_we,
    output reg  [15:1] m_adr,
    output reg  [1:0]  m_sel,
    output reg  [15:0] m_dat_o,
    input  wire [15:0] m_dat_i,
    input  wire        m_ack,
    input  wire        m_err,
    input  wire        m_stall,

    // Registro de interruptores y visualización de la consola
    output reg  [15:0] swr_sw,
    input  wire [15:0] swr_disp
);

    localparam [7:0] SIG0 = 8'hA5, SIG1 = 8'h5A, SIG2 = 8'hC3, SIG3 = 8'h3C;
    // Plazos en tiempos de bit (a 115200 baudios, un bit son 8,7 us)
    localparam integer BRK_CYC  = 12 * DIV;                 // BREAK: 12 bits a 0
    localparam integer SIG_CYC  = 6000 * DIV;               // ~50 ms para la firma
    localparam integer BYTE_CYC = 500 * DIV;                // ~4 ms entre bytes de una orden
    localparam integer IDLE_CYC = 345600 * DIV;             // ~3 s sin órdenes válidas

    localparam M_CON = 2'd0, M_SIG = 2'd1, M_DBG = 2'd2;

    function [7:0] crc8;                // CRC-8, polinomio 07
        input [7:0] c;
        input [7:0] d;
        integer i;
        reg [7:0] x;
        begin
            x = c ^ d;
            for (i = 0; i < 8; i = i + 1)
                x = x[7] ? {x[6:0], 1'b0} ^ 8'h07 : {x[6:0], 1'b0};
            crc8 = x;
        end
    endfunction

    reg  [1:0]  mode;
    reg  [27:0] tmo;                    // ciclos desde el último byte (o la última orden)
    reg  [27:0] idle;
    reg  [15:0] lowc;                   // ciclos con la línea a 0
    reg  [15:0] hic;                    // ciclos con la línea a 1
    reg         armed;                  // tras el BREAK, la línea ya estuvo 12 bits a 1
    reg  [1:0]  sidx;

    assign active = (mode == M_DBG);

    // ------------------------------------------------------------------ RX
    // En consola pasan los bytes, salvo el 00 con error de trama que produce
    // el propio BREAK
    wire con = (mode == M_CON);
    assign c_rx_valid = con & u_rx_valid & ~(u_rx_ferr & (u_rx_data == 8'h00));
    assign c_rx_data  = u_rx_data;
    assign c_rx_ferr  = u_rx_ferr;

    // ------------------------------------------------------------------ TX
    reg  [39:0] rsp;                    // respuesta: 5 bytes, el primero abajo
    reg  [2:0]  rsp_n;                  // bytes que faltan por enviar
    wire        rsp_go = (rsp_n != 3'd0) && !u_tx_busy;
    assign u_tx_start = con ? c_tx_start : rsp_go;
    assign u_tx_data  = con ? c_tx_data  : rsp[7:0];
    assign c_tx_busy  = con ? u_tx_busy  : 1'b1;

    // ------------------------------------------------------------- Órdenes
    reg  [7:0]  pk [0:5];
    reg  [2:0]  pidx;
    reg  [7:0]  pcrc;
    reg         exec;                   // orden completa y con CRC bien
    reg         busy;                   // ejecutando (acceso al bus)
    reg         exit_pend;
    wire [7:0]  cmd = pk[0];
    wire [15:0] pa  = {pk[2], pk[1]};
    wire [15:0] pb  = {pk[4], pk[3]};

    task respond(input [7:0] st, input [15:0] val);
        reg [7:0] c;
        reg [7:0] info;
        begin
            info = {5'd0, cpu_cause, cpu_halted};
            c = crc8(8'h00, st);
            c = crc8(c, val[7:0]);
            c = crc8(c, val[15:8]);
            c = crc8(c, info);
            rsp   <= {c, info, val[15:8], val[7:0], st};
            rsp_n <= 3'd5;
        end
    endtask

    always @(posedge clk) begin
        dbg_halt <= 1'b0;
        dbg_run  <= 1'b0;
        dbg_step <= 1'b0;
        dbg_we   <= 1'b0;
        exec     <= 1'b0;
        if (rst) begin
            mode      <= M_CON;
            tmo       <= 28'd0;
            idle      <= 28'd0;
            lowc      <= 16'd0;
            hic       <= 16'd0;
            armed     <= 1'b0;
            sidx      <= 2'd0;
            pidx      <= 3'd0;
            pcrc      <= 8'h00;
            rsp_n     <= 3'd0;
            busy      <= 1'b0;
            exit_pend <= 1'b0;
            dbg_bp_en <= 2'b00;
            swr_sw    <= 16'h0000;
            m_cyc     <= 1'b0;
            m_stb     <= 1'b0;
        end else begin
            // Envío de la respuesta, byte a byte
            if (!con && rsp_go) begin
                rsp   <= {8'h00, rsp[39:8]};
                rsp_n <= rsp_n - 3'd1;
            end
            if (exit_pend && rsp_n == 3'd0 && !u_tx_busy) begin
                exit_pend <= 1'b0;
                mode      <= M_CON;
            end

            // BREAK: la línea a 0 durante BRK_CYC ciclos
            if (rxd) lowc <= 16'd0;
            else if (lowc != 16'hFFFF) lowc <= lowc + 16'd1;
            if (!rxd) hic <= 16'd0;
            else if (hic != 16'hFFFF) hic <= hic + 16'd1;
            // (también en modo depuración: el PC se resincroniza con BREAK + firma)
            if (!rxd && lowc == BRK_CYC[15:0]) begin
                mode  <= M_SIG;
                armed <= 1'b0;
                sidx  <= 2'd0;
                tmo   <= 28'd0;
                pidx <= 3'd0;
                pcrc <= 8'h00;
            end

            if (tmo != 28'hFFFFFFF) tmo <= tmo + 28'd1;
            if (idle != 28'hFFFFFFF) idle <= idle + 28'd1;

            case (mode)
            M_SIG: begin
                // Firma tras el BREAK. Se espera a que la línea lleve 12 bits a 1:
                // así no cuentan los 00 del BREAK ni la trama que la UART
                // completa al volver la línea a 1
                if (!armed) begin
                    tmo <= 28'd0;
                    if (hic >= BRK_CYC[15:0]) armed <= 1'b1;
                end else if (u_rx_valid) begin
                    tmo <= 28'd0;
                    if (u_rx_data == (sidx == 2'd0 ? SIG0 : sidx == 2'd1 ? SIG1 :
                                      sidx == 2'd2 ? SIG2 : SIG3) && !u_rx_ferr) begin
                        sidx <= sidx + 2'd1;
                        if (sidx == 2'd3) begin
                            mode <= M_DBG;
                            pidx <= 3'd0;
                            pcrc <= 8'h00;
                            idle <= 28'd0;
                        end
                    end else
                        mode <= M_CON;
                end else if (tmo >= SIG_CYC[27:0])
                    mode <= M_CON;
            end

            M_DBG: begin
                // Recepción de órdenes de 6 bytes
                if (u_rx_valid && !(u_rx_ferr && u_rx_data == 8'h00)) begin
                    tmo <= 28'd0;
                    if (!busy) begin
                        pk[pidx] <= u_rx_data;
                        if (pidx == 3'd5) begin
                            pidx <= 3'd0;
                            pcrc <= 8'h00;
                            if (pcrc == u_rx_data) begin
                                exec <= 1'b1;
                                idle <= 28'd0;
                            end else
                                respond(8'd1, 16'h0000);
                        end else begin
                            pidx <= pidx + 3'd1;
                            pcrc <= crc8(pcrc, u_rx_data);
                        end
                    end
                end else if (pidx != 3'd0 && tmo >= BYTE_CYC[27:0]) begin
                    pidx <= 3'd0;                       // orden a medias: se descarta
                    pcrc <= 8'h00;
                end
                if (idle >= IDLE_CYC[27:0] && !busy && rsp_n == 3'd0)
                    mode <= M_CON;
            end

            default: ;
            endcase

            // Ejecución
            if (exec) begin
                case (cmd)
                8'h01: respond(8'd0, 16'h5501);
                8'h02: begin
                    if (!cpu_halted) respond(8'd0, 16'h0000);
                    else begin dbg_reg <= 4'd7; busy <= 1'b1; end    // PC: se lee el ciclo siguiente
                end
                8'h03: begin dbg_halt <= 1'b1; respond(8'd0, 16'h0000); end
                8'h04: begin dbg_run  <= 1'b1; respond(8'd0, 16'h0000); end
                8'h05: begin dbg_step <= 1'b1; respond(8'd0, 16'h0000); end
                8'h06: begin
                    if (!cpu_halted) respond(8'd4, 16'h0000);
                    else begin dbg_reg <= pa[3:0]; busy <= 1'b1; end   // se lee el ciclo siguiente
                end
                8'h07: begin
                    if (!cpu_halted) respond(8'd4, 16'h0000);
                    else begin
                        dbg_reg <= pa[3:0]; dbg_wdat <= pb; dbg_we <= 1'b1;
                        respond(8'd0, 16'h0000);
                    end
                end
                8'h08, 8'h09, 8'h0A: begin
                    m_cyc <= 1'b1; m_stb <= 1'b1;
                    m_we  <= (cmd != 8'h08);
                    m_adr <= pa[15:1];
                    m_sel <= (cmd == 8'h0A) ? (pa[0] ? 2'b10 : 2'b01) : 2'b11;
                    m_dat_o <= (cmd == 8'h0A) ? {pb[7:0], pb[7:0]} : pb;
                    busy  <= 1'b1;
                end
                8'h0B: begin
                    if (pb[0]) begin dbg_bp1 <= pa; dbg_bp_en[1] <= pb[8]; end
                    else       begin dbg_bp0 <= pa; dbg_bp_en[0] <= pb[8]; end
                    respond(8'd0, 16'h0000);
                end
                8'h0C: begin exit_pend <= 1'b1; respond(8'd0, 16'h0000); end
                8'h0D: begin swr_sw <= pa; respond(8'd0, 16'h0000); end
                8'h0E: respond(8'd0, swr_disp);
                default: respond(8'd2, 16'h0000);
                endcase
            end else if (busy) begin
                if (cmd == 8'h02 || cmd == 8'h06) begin // STATUS, RREG: registro ya elegido
                    busy <= 1'b0;
                    respond(8'd0, dbg_rdat);
                end else begin                          // acceso al bus
                    if (m_stb && !m_stall) m_stb <= 1'b0;
                    if (m_ack || m_err) begin
                        m_cyc <= 1'b0;
                        m_stb <= 1'b0;
                        busy  <= 1'b0;
                        respond(m_err ? 8'd3 : 8'd0, (m_err || m_we) ? 16'h0000 : m_dat_i);
                    end
                end
            end
        end
    end

endmodule
