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
    output wire [3:0]  dbg_reg,
    input  wire [15:0] dbg_rdat,
    output reg         dbg_we,
    output wire [15:0] dbg_wdat,

    // Maestro Wishbone B4 pipelined (memoria y E/S)
    output reg         m_cyc,
    output reg         m_stb,
    output wire        m_we,
    output wire [15:1] m_adr,
    output wire [1:0]  m_sel,
    output wire [15:0] m_dat_o,
    input  wire [15:0] m_dat_i,
    input  wire        m_ack,
    input  wire        m_err,
    input  wire        m_stall,

    // Registro de interruptores y visualización de la consola
    output reg  [15:0] swr_sw,
    input  wire [15:0] swr_disp
);

    localparam [7:0] SIG0 = 8'hA5, SIG1 = 8'h5A, SIG2 = 8'hC3, SIG3 = 8'h3C;
    // Plazos en tiempos de bit (a 115200 baudios, un bit son 8,7 us), contados
    // con un divisor común para que los contadores sean pequeños
    localparam integer BRK_BITS  = 12;          // BREAK: 12 bits a 0
    localparam integer SIG_BITS  = 6000;        // ~50 ms para la firma
    localparam integer BYTE_BITS = 500;         // ~4 ms entre bytes de una orden
    localparam integer IDLE_BITS = 345600;      // ~3 s sin órdenes válidas
    localparam integer PW = (DIV > 1) ? $clog2(DIV) : 1;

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

    reg  [1:0]    mode;
    reg  [PW-1:0] pre;                  // divisor: un tic por tiempo de bit
    wire          tick = (pre == {PW{1'b0}});
    reg  [12:0]   tmo;                  // bits desde el último byte (o desde que se armó)
    reg  [18:0]   idle;                 // bits desde la última orden válida
    reg  [3:0]    lowb;                 // bits con la línea a 0 (satura en 15)
    reg  [3:0]    hib;                  // bits con la línea a 1 (satura en 15)
    reg           armed;                // tras el BREAK, la línea ya estuvo 12 bits a 1
    reg  [1:0]    sidx;

    assign active = (mode == M_DBG);

    // ------------------------------------------------------------------ RX
    // En consola pasan los bytes, salvo el 00 con error de trama que produce
    // el propio BREAK
    wire con = (mode == M_CON);
    assign c_rx_valid = con & u_rx_valid & ~(u_rx_ferr & (u_rx_data == 8'h00));
    assign c_rx_data  = u_rx_data;
    assign c_rx_ferr  = u_rx_ferr;

    // ------------------------------------------------------------------ TX
    // Respuesta: estado, valor (bajo, alto), info y CRC. Se guardan estado,
    // valor e info; el CRC se va calculando mientras salen los bytes.
    reg  [2:0]  rstat;
    reg  [15:0] rval;
    reg  [2:0]  rinfo;                  // {causa, parada} al responder
    reg  [2:0]  rsp_n;                  // bytes que faltan por enviar
    reg  [7:0]  tcrc;
    reg  [7:0]  tbyte;
    always @* begin
        case (rsp_n)
        3'd5:    tbyte = {5'd0, rstat};
        3'd4:    tbyte = rval[7:0];
        3'd3:    tbyte = rval[15:8];
        3'd2:    tbyte = {5'd0, rinfo};
        default: tbyte = tcrc;
        endcase
    end
    wire        rsp_go = (rsp_n != 3'd0) && !u_tx_busy;
    assign u_tx_start = con ? c_tx_start : rsp_go;
    assign u_tx_data  = con ? c_tx_data  : tbyte;
    assign c_tx_busy  = con ? u_tx_busy  : 1'b1;

    // ------------------------------------------------------------- Órdenes
    // Se guardan los 5 primeros bytes (cmd, a, b); el sexto (CRC) solo se
    // compara. Mientras se ejecuta una orden no se aceptan bytes, así que
    // registro, dirección y dato salen directamente de aquí.
    reg  [7:0]  cmd, pa_lo, pa_hi, pb_lo, pb_hi;
    reg  [2:0]  pidx;
    reg  [7:0]  pcrc;
    reg         exec;                   // orden completa y con CRC bien
    reg         busy;                   // ejecutando (lectura de registro o acceso al bus)
    reg         exit_pend;
    wire [15:0] pa = {pa_hi, pa_lo};
    wire [15:0] pb = {pb_hi, pb_lo};

    assign dbg_reg  = (cmd == 8'h02) ? 4'd7 : pa[3:0];     // STATUS lee el PC
    assign dbg_wdat = pb;
    assign m_we     = (cmd != 8'h08);
    assign m_adr    = pa[15:1];
    assign m_sel    = (cmd == 8'h0A) ? (pa[0] ? 2'b10 : 2'b01) : 2'b11;
    assign m_dat_o  = (cmd == 8'h0A) ? {pb[7:0], pb[7:0]} : pb;

    task respond(input [2:0] st, input [15:0] val);
        begin
            rstat <= st;
            rval  <= val;
            rinfo <= {cpu_cause, cpu_halted};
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
            pre       <= {PW{1'b0}};
            tmo       <= 13'd0;
            idle      <= 19'd0;
            lowb      <= 4'd0;
            hib       <= 4'd0;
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
            // Envío de la respuesta, byte a byte, con el CRC de lo ya enviado
            if (!con && rsp_go) begin
                tcrc  <= crc8((rsp_n == 3'd5) ? 8'h00 : tcrc, tbyte);
                rsp_n <= rsp_n - 3'd1;
            end
            if (exit_pend && rsp_n == 3'd0 && !u_tx_busy) begin
                exit_pend <= 1'b0;
                mode      <= M_CON;
            end

            // Tiempos de bit
            pre <= tick ? DIV - 1 : pre - 1'b1;
            if (tick) begin
                if (tmo  != 13'h1FFF)  tmo  <= tmo + 13'd1;
                if (idle != 19'h7FFFF) idle <= idle + 19'd1;
                if (lowb != 4'hF)      lowb <= lowb + 4'd1;
                if (hib  != 4'hF)      hib  <= hib + 4'd1;
            end
            if (rxd)  lowb <= 4'd0;
            if (!rxd) hib  <= 4'd0;

            // BREAK: la línea a 0 durante BRK_BITS bits
            // (también en modo depuración: el PC se resincroniza con BREAK + firma)
            if (tick && !rxd && lowb == BRK_BITS - 1) begin
                mode  <= M_SIG;
                armed <= 1'b0;
                sidx  <= 2'd0;
                tmo   <= 13'd0;
                pidx  <= 3'd0;
                pcrc  <= 8'h00;
            end

            case (mode)
            M_SIG: begin
                // Firma tras el BREAK. Se espera a que la línea lleve 12 bits a 1:
                // así no cuentan los 00 del BREAK ni la trama que la UART
                // completa al volver la línea a 1
                if (!armed) begin
                    tmo <= 13'd0;
                    if (hib >= BRK_BITS) armed <= 1'b1;
                end else if (u_rx_valid) begin
                    tmo <= 13'd0;
                    if (u_rx_data == (sidx == 2'd0 ? SIG0 : sidx == 2'd1 ? SIG1 :
                                      sidx == 2'd2 ? SIG2 : SIG3) && !u_rx_ferr) begin
                        sidx <= sidx + 2'd1;
                        if (sidx == 2'd3) begin
                            mode <= M_DBG;
                            pidx <= 3'd0;
                            pcrc <= 8'h00;
                            idle <= 19'd0;
                        end
                    end else
                        mode <= M_CON;
                end else if (tmo >= SIG_BITS)
                    mode <= M_CON;
            end

            M_DBG: begin
                // Recepción de órdenes de 6 bytes
                if (u_rx_valid && !(u_rx_ferr && u_rx_data == 8'h00)) begin
                    tmo <= 13'd0;
                    if (!busy) begin
                        case (pidx)
                        3'd0: cmd   <= u_rx_data;
                        3'd1: pa_lo <= u_rx_data;
                        3'd2: pa_hi <= u_rx_data;
                        3'd3: pb_lo <= u_rx_data;
                        3'd4: pb_hi <= u_rx_data;
                        default: ;
                        endcase
                        if (pidx == 3'd5) begin
                            pidx <= 3'd0;
                            pcrc <= 8'h00;
                            if (pcrc == u_rx_data) begin
                                exec <= 1'b1;
                                idle <= 19'd0;
                            end else
                                respond(3'd1, 16'h0000);
                        end else begin
                            pidx <= pidx + 3'd1;
                            pcrc <= crc8(pcrc, u_rx_data);
                        end
                    end
                end else if (pidx != 3'd0 && tmo >= BYTE_BITS) begin
                    pidx <= 3'd0;                       // orden a medias: se descarta
                    pcrc <= 8'h00;
                end
                if (idle >= IDLE_BITS && !busy && rsp_n == 3'd0)
                    mode <= M_CON;
            end

            default: ;
            endcase

            // Ejecución
            if (exec) begin
                case (cmd)
                8'h01: respond(3'd0, 16'h5501);
                8'h02: begin
                    if (!cpu_halted) respond(3'd0, 16'h0000);
                    else busy <= 1'b1;                  // PC: se lee el ciclo siguiente
                end
                8'h03: begin dbg_halt <= 1'b1; respond(3'd0, 16'h0000); end
                8'h04: begin dbg_run  <= 1'b1; respond(3'd0, 16'h0000); end
                8'h05: begin dbg_step <= 1'b1; respond(3'd0, 16'h0000); end
                8'h06: begin
                    if (!cpu_halted) respond(3'd4, 16'h0000);
                    else busy <= 1'b1;                  // se lee el ciclo siguiente
                end
                8'h07: begin
                    if (!cpu_halted) respond(3'd4, 16'h0000);
                    else begin dbg_we <= 1'b1; respond(3'd0, 16'h0000); end
                end
                8'h08, 8'h09, 8'h0A: begin
                    m_cyc <= 1'b1;
                    m_stb <= 1'b1;
                    busy  <= 1'b1;
                end
                8'h0B: begin
                    if (pb[0]) begin dbg_bp1 <= pa; dbg_bp_en[1] <= pb[8]; end
                    else       begin dbg_bp0 <= pa; dbg_bp_en[0] <= pb[8]; end
                    respond(3'd0, 16'h0000);
                end
                8'h0C: begin exit_pend <= 1'b1; respond(3'd0, 16'h0000); end
                8'h0D: begin swr_sw <= pa; respond(3'd0, 16'h0000); end
                8'h0E: respond(3'd0, swr_disp);
                default: respond(3'd2, 16'h0000);
                endcase
            end else if (busy) begin
                if (cmd == 8'h02 || cmd == 8'h06) begin // STATUS, RREG: registro ya elegido
                    busy <= 1'b0;
                    respond(3'd0, dbg_rdat);
                end else begin                          // acceso al bus
                    if (m_stb && !m_stall) m_stb <= 1'b0;
                    if (m_ack || m_err) begin
                        m_cyc <= 1'b0;
                        m_stb <= 1'b0;
                        busy  <= 1'b0;
                        respond(m_err ? 3'd3 : 3'd0, (m_err || m_we) ? 16'h0000 : m_dat_i);
                    end
                end
            end
        end
    end

endmodule
