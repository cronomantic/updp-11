// updp11_dbg.v - Debug interface over the console UART
//
// See docs/soc.md section 7. Sits between the UART and the console (DL11) and
// shares the serial line:
//
//  - Console mode (normal): bytes pass through unchanged in both directions.
//  - To enter debug mode the PC sends a BREAK (line at 0 for at least 12
//    bits) and, within about 50 ms of the line returning to 1, the signature
//    A5 5A C3 3C. A BREAK alone, or a signature without BREAK, does nothing.
//  - Debug mode: the PC sends 6-byte commands and the board answers with 5
//    (see the command table below). The CPU keeps running unless told to
//    halt; if it writes to the console it waits (XCSR not ready) and what
//    arrives on the line does not reach it. Back to console mode with the
//    EXIT command or after 3 s without any valid command.
//
// Command:   cmd, a (2 bytes, low first), b (2 bytes), crc
// Response:  status, value (2 bytes), info, crc
// crc: CRC-8 (polynomial 07, initial 00) of the preceding bytes of the packet.
// info: bit 0 CPU halted, bits 2:1 cause (0 debugger, 1 HALT, 2 breakpoint, 3 step)
// Status: 0 ok, 1 bad CRC (not executed), 2 unknown command, 3 bus error,
// 4 CPU not halted.
//
//   01 PING            value = 5501 (identification and protocol version)
//   02 STATUS          value = PC if halted
//   03 HALT            request a halt (the PC polls STATUS until it sees it)
//   04 RUN             continue
//   05 STEP            one instruction
//   06 RREG a          value = register a (0-7 R0-R7, 8 PSW); CPU halted
//   07 WREG a, b       register a = b; CPU halted
//   08 RMEM a          value = word at a (Wishbone bus; also with the CPU running)
//   09 WMEM a, b       word at a = b
//   0A WMEMB a, b      byte at a = b[7:0]
//   0B SETBP a, b      breakpoint b[0] at address a, enabled if b[8]
//   0C EXIT            back to console mode (after answering)
//   0D SETSW a         console switches (177570) = a
//   0E GETDISP         value = console display register

module updp11_dbg #(
    parameter DIV = 289                 // clock cycles per UART bit
) (
    input  wire        clk,
    input  wire        rst,
    output wire        active,          // in debug mode

    // UART
    input  wire        rxd,             // line, to detect the BREAK
    input  wire        u_rx_valid,
    input  wire [7:0]  u_rx_data,
    input  wire        u_rx_ferr,
    output wire        u_tx_start,
    output wire [7:0]  u_tx_data,
    input  wire        u_tx_busy,

    // Console (DL11)
    output wire        c_rx_valid,
    output wire [7:0]  c_rx_data,
    output wire        c_rx_ferr,
    input  wire        c_tx_start,
    input  wire [7:0]  c_tx_data,
    output wire        c_tx_busy,

    // Core debug port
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

    // Wishbone B4 pipelined master (memory and I/O)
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

    // Console switch and display registers
    output reg  [15:0] swr_sw,
    input  wire [15:0] swr_disp
);

    localparam [7:0] SIG0 = 8'hA5, SIG1 = 8'h5A, SIG2 = 8'hC3, SIG3 = 8'h3C;
    // Timeouts in bit times (at 115200 baud a bit is 8.7 us), counted with a
    // shared divider to keep the counters small
    localparam integer BRK_BITS  = 12;          // BREAK: 12 bits at 0
    localparam integer SIG_BITS  = 6000;        // ~50 ms for the signature
    localparam integer BYTE_BITS = 500;         // ~4 ms between bytes of a command
    localparam integer IDLE_BITS = 345600;      // ~3 s without valid commands
    localparam integer PW = (DIV > 1) ? $clog2(DIV) : 1;

    localparam M_CON = 2'd0, M_SIG = 2'd1, M_DBG = 2'd2;

    function [7:0] crc8;                // CRC-8, polynomial 07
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
    reg  [PW-1:0] pre;                  // divider: one tick per bit time
    wire          tick = (pre == {PW{1'b0}});
    reg  [12:0]   tmo;                  // bits since the last byte (or since arming)
    reg  [18:0]   idle;                 // bits since the last valid command
    reg  [3:0]    lowb;                 // bits with the line at 0 (saturates at 15)
    reg  [3:0]    hib;                  // bits with the line at 1 (saturates at 15)
    reg           armed;                // after the BREAK, the line has been at 1 for 12 bits
    reg  [1:0]    sidx;

    assign active = (mode == M_DBG);

    // ------------------------------------------------------------------ RX
    // In console mode bytes pass through, except the 00 with framing error
    // produced by the BREAK itself
    wire con = (mode == M_CON);
    assign c_rx_valid = con & u_rx_valid & ~(u_rx_ferr & (u_rx_data == 8'h00));
    assign c_rx_data  = u_rx_data;
    assign c_rx_ferr  = u_rx_ferr;

    // ------------------------------------------------------------------ TX
    // Response: status, value (low, high), info and CRC. Status, value and
    // info are stored; the CRC is computed as the bytes go out.
    reg  [2:0]  rstat;
    reg  [15:0] rval;
    reg  [2:0]  rinfo;                  // {cause, halted} when answering
    reg  [2:0]  rsp_n;                  // bytes still to send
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

    // ------------------------------------------------------------ Commands
    // The first 5 bytes (cmd, a, b) are stored; the sixth (CRC) is only
    // compared. No bytes are accepted while a command executes, so register,
    // address and data come straight from here.
    reg  [7:0]  cmd, pa_lo, pa_hi, pb_lo, pb_hi;
    reg  [2:0]  pidx;
    reg  [7:0]  pcrc;
    reg         exec;                   // command complete with a good CRC
    reg         busy;                   // executing (register read or bus access)
    reg         exit_pend;
    wire [15:0] pa = {pa_hi, pa_lo};
    wire [15:0] pb = {pb_hi, pb_lo};

    assign dbg_reg  = (cmd == 8'h02) ? 4'd7 : pa[3:0];     // STATUS reads the PC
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
            // Send the response byte by byte, with the CRC of what was sent
            if (!con && rsp_go) begin
                tcrc  <= crc8((rsp_n == 3'd5) ? 8'h00 : tcrc, tbyte);
                rsp_n <= rsp_n - 3'd1;
            end
            if (exit_pend && rsp_n == 3'd0 && !u_tx_busy) begin
                exit_pend <= 1'b0;
                mode      <= M_CON;
            end

            // Bit times
            pre <= tick ? DIV - 1 : pre - 1'b1;
            if (tick) begin
                if (tmo  != 13'h1FFF)  tmo  <= tmo + 13'd1;
                if (idle != 19'h7FFFF) idle <= idle + 19'd1;
                if (lowb != 4'hF)      lowb <= lowb + 4'd1;
                if (hib  != 4'hF)      hib  <= hib + 4'd1;
            end
            if (rxd)  lowb <= 4'd0;
            if (!rxd) hib  <= 4'd0;

            // BREAK: the line at 0 for BRK_BITS bits
            // (also in debug mode: the PC resynchronises with BREAK + signature)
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
                // Signature after the BREAK. Wait until the line has been at 1
                // for 12 bits: that way neither the 00s of the BREAK nor the
                // frame the UART completes when the line returns to 1 count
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
                // Receive 6-byte commands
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
                    pidx <= 3'd0;                       // partial command: dropped
                    pcrc <= 8'h00;
                end
                if (idle >= IDLE_BITS && !busy && rsp_n == 3'd0)
                    mode <= M_CON;
            end

            default: ;
            endcase

            // Execution
            if (exec) begin
                case (cmd)
                8'h01: respond(3'd0, 16'h5501);
                8'h02: begin
                    if (!cpu_halted) respond(3'd0, 16'h0000);
                    else busy <= 1'b1;                  // PC: read on the next cycle
                end
                8'h03: begin dbg_halt <= 1'b1; respond(3'd0, 16'h0000); end
                8'h04: begin dbg_run  <= 1'b1; respond(3'd0, 16'h0000); end
                8'h05: begin dbg_step <= 1'b1; respond(3'd0, 16'h0000); end
                8'h06: begin
                    if (!cpu_halted) respond(3'd4, 16'h0000);
                    else busy <= 1'b1;                  // read on the next cycle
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
                if (cmd == 8'h02 || cmd == 8'h06) begin // STATUS, RREG: register already selected
                    busy <= 1'b0;
                    respond(3'd0, dbg_rdat);
                end else begin                          // bus access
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
