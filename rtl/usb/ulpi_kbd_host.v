// ulpi_kbd_host.v - A USB keyboard on a ULPI PHY, as a PS/2 keyboard's lines
//
// The whole of a host for one keyboard plugged straight into the port of a ULPI PHY (an
// SMSC/Microchip USB3317 on the Tang Primer 20K's Dock), low speed (1.5 Mb/s) or full
// speed (12 Mb/s), and the PS/2 keyboard it plays for the rest of the machine: it finds
// the keyboard, enumerates it, puts it in the boot protocol, asks it for its keys and
// sends the scan codes of set 2 for them (make, break, E0, typematic repeat) on a PS/2
// clock and data line (ps2_clk, ps2_dat: device-to-host frames at BIT_HZ, the lines high
// when idle), which any PS/2 receiver takes (updp11_ps2 in uPDP-11). Generic: no vendor
// primitives (its two memories are inferred as block RAM).
//
// Small: what is sequential is a micro-program (usbkbd.s, assembled by
// tools/usbkbd_asm.py into usbkbd_rom.v, which also holds the table usage -> set 2 code),
// run by a little engine; in logic only the link (ULPI, CRCs), the transaction (token,
// data, answer, ACK), the frames, the timer and the PS/2 lines.
//
// Everything runs on the PHY's 60 MHz clock (clk = the ULPI clock). dir, nxt and data_i:
// with ineg, sampled on the falling edge (mid-cycle: right whatever the clock's delay into
// the FPGA, up to half a period), else on the rising edge (right only with a small delay:
// the PHY changes them 1.5-3.5 ns after its edge); either way the logic sees, at a rising
// edge, what the PHY drove in the cycle before it. stp and data_o leave from registers;
// data_oe is the link's drive enable (low while the PHY has the bus, from the pin itself,
// and in the turnaround cycle after it gives it back) for the board's tristate buffers.
//
// The engine (an instruction in 2-3 cycles): A (8 bits), X (8 bits, an index), flags Z and
// C, a return stack of 2, the data memory M (256 bytes: the program's variables at 00-7F,
// the bytes of the last packet received after its PID at 80-FF). Instructions: 18 bits,
// op (17:13), f (12:10, a jump's condition), n (9:0):
//   0 NOP        1 LDI n: A = n      2 LD n: A = M[n]     3 ST n: M[n] = A
//   4 LDX n: A = M[X+n]              5 STX n: M[X+n] = A
//   6 ADDI n: A += n (Z, C carry)    7 CMPI n: Z = A == n, C = A < n
//   8 CMP n: Z = A == M[n], C = A < M[n]    9 ANDI n: A &= n (Z)
//  10 XOR n: A ^= M[n] (Z)          11 SHR: C = A[0], A >>= 1 (Z)
//  12 TAX: X = A   13 TXA: A = X   14 INX: X += 1   26 CMPX n: Z = X == n   27 LDXI n: X = n
//  15 J f, n: jump if f (0 always, 1 Z, 2 NZ, 3 C, 4 NC, 5 the timer at 0, 6 running)
//  16 CALL n    17 RET
//  18 LKP: A = the table's code for usage A (in the ROM at 300h + A), C = its E0, Z = A == 0
//  19 REGW n: PHY register n = A
//  20 XFER n: a transaction (0 SETUP + DATA0 with the 8 bytes of TXB, 1 IN, 2 OUT + an empty
//     DATA1) with the address and endpoint set, after the next SOF; A = the outcome
//     (0 ACK, 1 DATA0, 2 DATA1 (acknowledged), 3 NAK, 4 STALL, 5 nothing or a bad packet)
//  21 LDS n: A = 0 the line state (bit 0 D+, bit 1 D-), 1 the payload's length
//  22 SETS n: = A: 0 the device's address, 1 the endpoint, 2 the mode (bit 0: frames on and
//     a disconnect watched for; bit 1: low speed)
//  23 TXB n: the SETUP data's byte n = A     24 TMR n: the timer = n frames (counts down)
//  25 EMIT: A to the PS/2 lines (through a FIFO of 32 bytes; waits while it is full)
//  28 REGR n: A = PHY register n
// A keyboard gone (the line at SE0 for DISC_US with frames on and nothing on the bus):
// frames off, and the program goes on at 1.
//
// The link (ULPI 1.1, the USB3317's datasheet §6): commands with NXT, register writes
// (10aaaaaa, data, STP), packets (01 + PID, bytes, STP), RX CMDs (line state, RxActive).
// A command ends with STP held (and the bus at 00) until the PHY's NXT: the USB3317 takes
// STP only "while NXT is asserted" (§6.2.4.6); at full and low speed NXT is a pulse per
// byte, so after the last one STP waits for the next pulse (an STP without NXT is ignored
// and the PHY goes on fetching bytes). A register write's STP: one cycle, after the data
// (fig. 6.3; on the board the USB3317 drops NXT there, unlike the figure);
// after each packet of ours, the EOP (the line out of SE0) and a gap before the next;
// an answer waited for about 128 bit times; a data packet's CRC16 checked, a bad one not
// acknowledged. Frames: every millisecond (CLK_HZ / 1000 cycles) a SOF at full speed; at
// low speed its PID alone, which the USB3317 turns into the keep-alive.
//
// diag (for a debugger): {the program counter (10 bits), the engine's step (2), the mode (2),
// the line state (2), the transaction's step (3), the link's (2), the last outcome (3), A}.

module ulpi_kbd_host #(
    parameter CLK_HZ  = 60000000,           // the ULPI clock (frames and PS/2 bits)
    parameter BIT_HZ  = 12500,              // the PS/2 clock
    parameter DISC_US = 50                  // SE0 this long with the bus quiet: gone
) (
    input  wire       clk,
    input  wire       rst,
    // ULPI
    input  wire       dir,
    input  wire       nxt,
    input  wire [7:0] data_i,
    input  wire       ineg,                 // 1: the pins sampled on the falling edge (see above)
    output reg  [7:0] data_o,
    output wire       data_oe,
    output reg        stp,
    // the PS/2 keyboard
    output reg        ps2_clk,
    output reg        ps2_dat,
    output wire [31:0] diag,
    output wire [23:0] dbg2                 // TEMPORARY: {Function Control, OTG Control, Vendor ID low} as read
);
    localparam integer MS_CYC   = CLK_HZ / 1000;
    localparam integer DISC_CYC = CLK_HZ / 1000000 * DISC_US;
    localparam integer QB       = CLK_HZ / (BIT_HZ * 4);       // a quarter of a PS/2 bit

    // ================================================================ CRCs
    function [15:0] crc16_byte(input [15:0] c, input [7:0] d);     // CRC-16/USB, LSB first
        integer b;
        reg [15:0] x;
        begin
            x = c;
            for (b = 0; b < 8; b = b + 1)
                x = (x[0] ^ d[b]) ? ((x >> 1) ^ 16'hA001) : (x >> 1);
            crc16_byte = x;
        end
    endfunction
    function [4:0] crc5(input [10:0] v);                            // CRC-5/USB, inverted
        integer b;
        reg [4:0] x;
        begin
            x = 5'h1F;
            for (b = 0; b < 11; b = b + 1)
                x = (x[0] ^ v[b]) ? ((x >> 1) ^ 5'h14) : (x >> 1);
            crc5 = ~x;
        end
    endfunction

    // ================================================================ the engine's state
    localparam [1:0] U_F = 2'd0, U_X = 2'd1, U_M = 2'd2, U_L = 2'd3;
    reg  [1:0]  us;
    reg  [9:0]  pc, st0, st1;               // the program counter, the return stack
    reg  [7:0]  A, X;
    reg         Z, C, busy;

    // ================================================================ the memories
    // the program and the table (usbkbd_rom.v, a ROM in block RAM): q a cycle after ra
    wire [9:0]  ra = us == U_L ? {2'b11, A} : pc;
    wire [17:0] q;
    usbkbd_rom rom (.clk(clk), .a(ra), .q(q));
    wire [4:0]  op = q[17:13];
    wire [2:0]  f  = q[12:10];
    wire [9:0]  n  = q[9:0];
    wire [7:0]  n8 = q[7:0];

    // the data memory: one write port (the program, or the bytes received), one read port
    // (the address of the instruction in U_X, the data in U_M)
    reg  [7:0]  dmem [0:255];
    reg  [7:0]  dw_a, dw_d, dq;
    reg         dw_e;
    wire [7:0]  dr_a = op == 5'd4 ? X + n8 : n8;
    always @(posedge clk) begin
        if (dw_e) dmem[dw_a] <= dw_d;
        dq <= dmem[dr_a];
    end

    // ================================================================ the bus
    reg        dir_n, nxt_n;                // the pins on the falling edge
    reg  [7:0] din_n;
    always @(negedge clk) begin dir_n <= dir; nxt_n <= nxt; din_n <= data_i; end
    wire       dir_s = ineg ? dir_n : dir;
    wire       nxt_s = ineg ? nxt_n : nxt;
    wire [7:0] din_s = ineg ? din_n : data_i;
    reg dir_q, dir_p;
    always @(posedge clk) begin dir_q <= rst ? 1'b1 : dir_s; dir_p <= rst ? 1'b1 : dir; end
    assign data_oe = !dir && !dir_p && !dir_q;

    // ---------------------------------------------------------------- receiving
    reg  [1:0]  ls;                         // LineState: bit 0 D+, bit 1 D-
    reg         rdw;                        // a register read: waiting for its value
    reg  [7:0]  rd_val;
    reg         rx_on, rx_bad, rx_done;
    reg  [6:0]  rx_n;                       // bytes with the PID
    reg  [7:0]  rx_pid;
    reg  [15:0] rx_crc;
    reg         rx_we;                      // a byte to M[80h + rx_n - 1]
    reg  [7:0]  rx_wd;
    reg  [6:0]  rx_wa;
    always @(posedge clk) begin
        rx_done <= 1'b0;
        rx_we <= 1'b0;
        if (dir_s && !dir_q && nxt_s) begin                         // turnaround with RxActive
            rx_on <= 1'b1; rx_n <= 7'd0; rx_bad <= 1'b0; rx_crc <= 16'hFFFF;
        end else if (dir_s && dir_q && !nxt_s && !rdw) begin        // RX CMD (not a register's value)
            ls <= din_s[1:0];
            if (din_s[4]) begin                                // RxActive
                if (!rx_on) begin rx_n <= 7'd0; rx_bad <= 1'b0; rx_crc <= 16'hFFFF; end
                rx_on <= 1'b1;
                if (din_s[5]) rx_bad <= 1'b1;                  // RxError
            end else if (rx_on) begin
                rx_on <= 1'b0; rx_done <= 1'b1;
            end
        end else if (dir_s && dir_q && nxt_s) begin                 // a byte
            if (rx_on) begin
                if (rx_n == 7'd0) rx_pid <= din_s;
                else begin
                    rx_we <= 1'b1; rx_wd <= din_s; rx_wa <= rx_n - 7'd1;
                    rx_crc <= crc16_byte(rx_crc, din_s);
                end
                if (rx_n != 7'd127) rx_n <= rx_n + 7'd1;
            end
        end else if (!dir_s && dir_q && rx_on) begin              // the PHY let go
            rx_on <= 1'b0; rx_done <= 1'b1;
        end
        if (rst) begin rx_on <= 1'b0; ls <= 2'b00; end
    end
    reg  [3:0] d_wd, d_gto;
    reg  [7:0] d_rx, d_eop;
    reg  [7:0] d_vid, d_otg, d_fc;          // TEMPORARY: the registers read back
    always @(posedge clk) if (rst) d_rx <= 8'd0; else if (rx_done) d_rx <= d_rx + 8'd1;
    assign dbg2 = {d_fc, d_otg, d_vid};
    wire       pid_ok = rx_pid[3:0] == ~rx_pid[7:4];
    wire       crc_ok = rx_crc == 16'hB001;

    // ---------------------------------------------------------------- sending
    // A command: a register write (tq_addr <- tq_wd), or a packet: its PID and, by kind, a
    // token's two bytes (tq_tok: address and endpoint, or a frame number, and the CRC5), a
    // data packet's payload (tq_len bytes of txb, 0 or 8) and its CRC16, or nothing.
    localparam [1:0] K_REG = 2'd0, K_TOK = 2'd1, K_DAT = 2'd2, K_HS = 2'd3;
    reg         tq_go, tq_done;
    reg  [1:0]  tq_k;
    reg         tq_rd;                      // with K_REG: a read (11aaaaaa), its value in rd_val
    reg  [5:0]  tq_addr;
    reg  [7:0]  tq_wd;
    reg  [3:0]  tq_pid;
    reg  [10:0] tq_tok;
    reg  [3:0]  tq_len;
    reg  [7:0]  txb [0:7];                  // the SETUP data (TXB)
    reg  [15:0] tx_crc;
    reg  [3:0]  tk;                         // the byte on the bus (0: the first after the command)
    reg  [1:0]  lst;                        // 0 idle, 1 command, 2 bytes, 3 STP (until NXT)
    reg  [11:0] wdog;                       // cycles waiting for NXT
    wire        pay_acc = lst == 2'd2 && nxt_s && !dir_s && tq_k == K_DAT && tk < tq_len;
    wire [15:0] crc_nx  = pay_acc ? crc16_byte(tx_crc, data_o) : tx_crc;
    wire [15:0] tokv    = {crc5(tq_tok), tq_tok};
    wire [3:0]  tq_nb   = tq_k == K_REG ? 4'd1 : tq_k == K_TOK ? 4'd2 :
                          tq_k == K_DAT ? tq_len + 4'd2 : 4'd0;
    function [7:0] tbyte(input [3:0] i);    // byte i after the command
        begin
            if (tq_k == K_REG)      tbyte = tq_wd;
            else if (tq_k == K_TOK) tbyte = i[0] ? tokv[15:8] : tokv[7:0];
            else if (i < tq_len)    tbyte = txb[i[2:0]];
            else if (i == tq_len)   tbyte = ~crc_nx[7:0];
            else                    tbyte = ~crc_nx[15:8];
        end
    endfunction
    always @(posedge clk) begin
        tq_done <= 1'b0;
        stp <= 1'b0;
        wdog <= lst != 2'd0 && !nxt_s ? wdog + 12'd1 : 12'd0;
        case (lst)
        2'd0: begin
            data_o <= 8'h00;
            if (tq_go && !tq_done && !rdw && !dir_s && !dir_q) begin
                data_o <= tq_k == K_REG ? {!tq_rd ? 2'b10 : 2'b11, tq_addr} : {4'b0100, tq_pid};
                tx_crc <= 16'hFFFF;
                tk <= 4'd0;
                lst <= 2'd1;
            end
        end
        2'd1:                                   // the command, until NXT
            if (dir_s) begin data_o <= 8'h00; lst <= 2'd0; end
            else if (wdog == 12'hFFF) begin data_o <= 8'h00; stp <= 1'b1; lst <= 2'd3; end
            else if (nxt_s) begin
                if (tq_k == K_REG && tq_rd) begin data_o <= 8'h00; lst <= 2'd0; rdw <= 1'b1; end
                else if (tq_nb == 4'd0) begin data_o <= 8'h00; stp <= 1'b1; lst <= 2'd3; end
                else begin data_o <= tbyte(4'd0); lst <= 2'd2; end
            end
        2'd2:                                   // the bytes, each until NXT
            if (dir_s) begin data_o <= 8'h00; lst <= 2'd0; end        // (should not happen)
            else if (wdog == 12'hFFF) begin data_o <= 8'h00; stp <= 1'b1; lst <= 2'd3; end
            else if (nxt_s) begin
                tx_crc <= crc_nx;
                if (tk + 4'd1 == tq_nb) begin data_o <= 8'h00; stp <= 1'b1; lst <= 2'd3; end
                else begin data_o <= tbyte(tk + 4'd1); tk <= tk + 4'd1; end
            end
        default:                                // STP out until NXT: then done
            if (nxt_s || wdog == 12'hFFF || tq_k == K_REG) begin
                if (!nxt_s) d_wd <= d_wd + 4'd1;
                tq_done <= 1'b1;
                lst <= 2'd0;
            end else begin
                stp <= 1'b1;
                data_o <= 8'h00;
            end
        endcase
        if (rdw && dir_s && dir_q) begin          // the register's value (the PHY has the bus)
            rd_val <= din_s; rdw <= 1'b0; tq_done <= 1'b1;
            if (tq_addr == 6'h00) d_vid <= din_s;
            if (tq_addr == 6'h04) d_fc <= din_s;
            if (tq_addr == 6'h0A) d_otg <= din_s;
        end
        if (rst) begin lst <= 2'd0; data_o <= 8'h00; d_wd <= 4'd0; rdw <= 1'b0; end
    end

    // ================================================================ frames, timer
    reg  [16:0] fcnt;
    reg  [10:0] frame;
    reg  [9:0]  tmr;
    wire        tick = fcnt == MS_CYC - 1;
    always @(posedge clk) begin
        fcnt <= tick ? 17'd0 : fcnt + 17'd1;
        if (tick) frame <= frame + 11'd1;
        if (rst) begin fcnt <= 17'd0; frame <= 11'd0; end
    end

    // ================================================================ the transaction
    reg  [6:0]  dev_addr;
    reg  [3:0]  dev_ep;
    reg  [1:0]  mode;                       // bit 0 frames on, bit 1 low speed
    wire        lowsp = mode[1];
    wire [5:0]  bitc = lowsp ? 6'd40 : 6'd5;                // cycles of a bit
    reg  [15:0] gap;                        // the line after a packet; the wait for an answer
    reg         gap_se0;
    reg         sof_due, slot;

    localparam [2:0] R_ACK = 3'd0, R_D0 = 3'd1, R_D1 = 3'd2, R_NAK = 3'd3, R_STALL = 3'd4, R_ERR = 3'd5;
    localparam [3:0] P_OUT = 4'h1, P_IN = 4'h9, P_SOF = 4'h5, P_SETUP = 4'hD,
                     P_DATA0 = 4'h3, P_DATA1 = 4'hB, P_ACK = 4'h2, P_NAK = 4'hA, P_STALL = 4'hE;
    localparam [2:0] T_IDLE = 3'd0, T_TOK = 3'd1, T_DAT = 3'd2, T_WAIT = 3'd3, T_ACK = 3'd4,
                     T_GAP = 3'd5, T_SOF = 3'd6;
    reg  [2:0]  ts, ts_after;
    reg         t_go, t_done;
    reg  [1:0]  t_kind;                     // 0 SETUP, 1 IN, 2 OUT
    reg  [2:0]  t_res;
    reg  [6:0]  rx_len;                     // the last data packet's payload

    // ================================================================ the PS/2 keyboard's lines
    reg  [7:0]  fifo [0:31];
    reg  [5:0]  fw, fr;
    wire        f_full  = (fw - fr) == 6'd32;
    wire        f_empty = fw == fr;
    reg         push, pop;
    reg  [7:0]  push_d;
    always @(posedge clk) begin
        if (push) begin fifo[fw[4:0]] <= push_d; fw <= fw + 6'd1; end
        if (pop) fr <= fr + 6'd1;
        if (rst) begin fw <= 6'd0; fr <= 6'd0; end
    end
    // a bit: data set, a quarter; clock low, two quarters; clock high, a quarter; after the
    // stop bit the lines rest four bits
    reg  [10:0] sh;
    reg  [3:0]  nb;
    reg  [1:0]  qq;
    reg  [15:0] qc;
    reg  [5:0]  rest;
    always @(posedge clk) begin
        pop <= 1'b0;
        if (qc != 16'd0) qc <= qc - 16'd1;
        else if (rest != 6'd0) begin rest <= rest - 6'd1; qc <= QB - 1; end
        else if (nb == 4'd0) begin
            if (!f_empty && !pop) begin
                sh  <= {1'b1, ~^fifo[fr[4:0]], fifo[fr[4:0]], 1'b0};
                pop <= 1'b1;
                nb  <= 4'd11;
                qq  <= 2'd0;
            end
        end else begin
            qc <= QB - 1;
            qq <= qq + 2'd1;
            case (qq)
            2'd0: ps2_dat <= sh[0];
            2'd1: ps2_clk <= 1'b0;
            2'd2: ;
            2'd3: begin
                ps2_clk <= 1'b1;
                sh <= {1'b1, sh[10:1]};
                nb <= nb - 4'd1;
                if (nb == 4'd1) rest <= 6'd16;
            end
            endcase
        end
        if (rst) begin ps2_clk <= 1'b1; ps2_dat <= 1'b1; nb <= 4'd0; qc <= 16'd0; rest <= 6'd0; end
    end

    // ================================================================ the engine
    wire [7:0]  m = dq;                     // M[...], in U_M
    wire        cond = f == 3'd0 || (f == 3'd1 && Z) || (f == 3'd2 && !Z) || (f == 3'd3 && C) ||
                       (f == 3'd4 && !C) || (f == 3'd5 && tmr == 10'd0) || (f == 3'd6 && tmr != 10'd0);
    wire [8:0]  sum = {1'b0, A} + {1'b0, n8};
    reg  [15:0] dcnt;

    always @(posedge clk) begin
        t_done <= 1'b0;
        push <= 1'b0;
        dw_e <= 1'b0;
        if (rx_we) begin dw_e <= 1'b1; dw_a <= {1'b1, rx_wa}; dw_d <= rx_wd; end
        if (tick) begin
            if (mode[0]) sof_due <= 1'b1;
            if (tmr != 10'd0) tmr <= tmr - 10'd1;
        end

        // ------------------------------------------------ the transaction
        case (ts)
        T_IDLE:
            if (sof_due && !tq_go) begin
                sof_due <= 1'b0;
                slot <= 1'b1;
                tq_rd <= 1'b0;
                tq_k <= lowsp ? K_HS : K_TOK; tq_pid <= P_SOF; tq_tok <= frame; tq_go <= 1'b1;
                ts <= T_SOF;
            end else if (t_go) begin
                t_go <= 1'b0;
                tq_k <= K_TOK; tq_rd <= 1'b0; tq_pid <= t_kind == 2'd0 ? P_SETUP : t_kind == 2'd1 ? P_IN : P_OUT;
                tq_tok <= {dev_ep, dev_addr}; tq_go <= 1'b1;
                ts <= T_TOK;
            end
        T_SOF:
            if (tq_done) begin tq_go <= 1'b0; ts_after <= T_IDLE; gap <= 16'd0; gap_se0 <= 1'b0; ts <= T_GAP; end
        T_TOK:
            if (tq_done) begin
                tq_go <= 1'b0; gap <= 16'd0; gap_se0 <= 1'b0;
                ts_after <= t_kind == 2'd1 ? T_WAIT : T_DAT;
                ts <= T_GAP;
            end
        T_DAT:
            if (!tq_go) begin
                tq_k <= K_DAT; tq_pid <= t_kind == 2'd0 ? P_DATA0 : P_DATA1;
                tq_len <= t_kind == 2'd0 ? 4'd8 : 4'd0;
                tq_go <= 1'b1;
            end else if (tq_done) begin
                tq_go <= 1'b0; gap <= 16'd0; gap_se0 <= 1'b0; ts_after <= T_WAIT; ts <= T_GAP;
            end
        T_WAIT: begin                           // the answer (gap: the time waited)
            gap <= gap + 16'd1;
            if (rx_done) begin
                rx_len <= rx_n - 7'd3;
                ts <= T_IDLE; t_done <= 1'b1;
                if (!pid_ok || rx_bad) t_res <= R_ERR;
                else if (rx_pid[3:0] == P_ACK)   t_res <= R_ACK;
                else if (rx_pid[3:0] == P_NAK)   t_res <= R_NAK;
                else if (rx_pid[3:0] == P_STALL) t_res <= R_STALL;
                else if ((rx_pid[3:0] == P_DATA0 || rx_pid[3:0] == P_DATA1) && t_kind == 2'd1 &&
                         crc_ok && rx_n >= 7'd3 && rx_n <= 7'd67) begin
                    t_done <= 1'b0; gap <= 16'd0; ts <= T_ACK;
                end else t_res <= R_ERR;
            end else if (!rx_on && gap == {bitc, 7'd0} + 16'd400) begin    // ~128 bit times
                t_res <= R_ERR; t_done <= 1'b1; ts <= T_IDLE;
            end
        end
        T_ACK:                                  // a few bit times, then the ACK
            if (!tq_go) begin
                gap <= gap + 16'd1;
                if (gap == {10'd0, bitc} * 3) begin tq_k <= K_HS; tq_pid <= P_ACK; tq_go <= 1'b1; end
            end else if (tq_done) begin
                tq_go <= 1'b0; t_res <= rx_pid[3] ? R_D1 : R_D0; gap <= 16'd0; gap_se0 <= 1'b0;
                ts_after <= T_IDLE; ts <= T_GAP;
                t_done <= 1'b1;
            end
        T_GAP: begin                            // the EOP of what we sent, and a gap
            gap <= gap + 16'd1;
            if (ls == 2'b00) gap_se0 <= 1'b1;
            if (gap_se0 && ls != 2'b00 && gap[15:12] == 4'd0) gap <= 16'h1000;   // EOP over
            if (gap == 16'h1000 + {10'd0, bitc} * 4 || (!gap_se0 && gap == {6'd0, bitc, 4'd0}) ||
                gap == 16'h0FFF) begin
                ts <= ts_after;
                gap <= 16'd0;
                if (gap[12]) d_eop <= d_eop + 8'd1; else d_gto <= d_gto + 4'd1;   // TEMPORARY
            end
            if (ts_after == T_WAIT && rx_on) begin ts <= T_WAIT; gap <= 16'd0; end   // (an answer already)
        end
        default: ts <= T_IDLE;
        endcase

        // ------------------------------------------------ the program
        case (us)
        U_F: us <= U_X;                         // (the ROM reads pc)
        U_X: begin
            us <= U_F;
            pc <= pc + 10'd1;
            case (op)
            5'd1:  A <= n8;
            5'd2, 5'd4, 5'd8, 5'd10: begin us <= U_M; pc <= pc; end    // (dq: M[dr_a])
            5'd3:  begin dw_e <= 1'b1; dw_a <= n8; dw_d <= A; end
            5'd5:  begin dw_e <= 1'b1; dw_a <= X + n8; dw_d <= A; end
            5'd6:  begin A <= sum[7:0]; Z <= sum[7:0] == 8'd0; C <= sum[8]; end
            5'd7:  begin Z <= A == n8; C <= A < n8; end
            5'd9:  begin A <= A & n8; Z <= (A & n8) == 8'd0; end
            5'd11: begin A <= {1'b0, A[7:1]}; C <= A[0]; Z <= A[7:1] == 7'd0; end
            5'd12: X <= A;
            5'd13: A <= X;
            5'd14: X <= X + 8'd1;
            5'd26: Z <= X == n8;
            5'd27: X <= n8;
            5'd15: if (cond) pc <= n;
            5'd16: begin pc <= n; st1 <= st0; st0 <= pc + 10'd1; end
            5'd17: begin pc <= st0; st0 <= st1; end
            5'd18: begin us <= U_L; pc <= pc; busy <= 1'b0; end
            5'd19, 5'd28:                       // REGW, REGR: through the link, when it is free
                if (!busy) begin
                    pc <= pc; us <= U_X;
                    if (!tq_go && ts == T_IDLE && !sof_due) begin
                        tq_k <= K_REG; tq_rd <= op[3]; tq_addr <= n[5:0]; tq_wd <= A;
                        tq_go <= 1'b1; busy <= 1'b1;
                    end
                end else if (!tq_done) begin pc <= pc; us <= U_X; end
                else begin tq_go <= 1'b0; busy <= 1'b0; if (op[3]) A <= rd_val; end
            5'd20:                              // XFER: after a SOF, one a frame
                if (!busy) begin
                    pc <= pc; us <= U_X;
                    if (ts == T_IDLE && !t_go && slot && !sof_due) begin
                        slot <= 1'b0; t_kind <= n[1:0]; t_go <= 1'b1; busy <= 1'b1;
                    end
                end else if (!t_done) begin pc <= pc; us <= U_X; end
                else begin busy <= 1'b0; A <= {5'd0, t_res}; Z <= t_res == R_ACK; end
            5'd21: A <= n[0] ? {1'b0, rx_len} : {6'd0, ls};
            5'd22: case (n[1:0])
                   2'd0: dev_addr <= A[6:0];
                   2'd1: dev_ep <= A[3:0];
                   default: begin mode <= A[1:0]; slot <= 1'b0; sof_due <= 1'b0; end
                   endcase
            5'd23: txb[n[2:0]] <= A;
            5'd24: tmr <= n;
            5'd25: if (f_full || push) begin pc <= pc; us <= U_X; end
                   else begin push <= 1'b1; push_d <= A; end
            default: ;
            endcase
        end
        U_M: begin                              // M[...] in dq
            us <= U_F;
            pc <= pc + 10'd1;
            case (op)
            5'd8:    begin Z <= A == m; C <= A < m; end
            5'd10:   begin A <= A ^ m; Z <= (A ^ m) == 8'd0; end
            default: A <= m;                    // LD, LDX
            endcase
        end
        default:                                // U_L: the ROM reads the table, then q has it
            if (!busy) busy <= 1'b1;
            else begin
                busy <= 1'b0;
                us <= U_F;
                pc <= pc + 10'd1;
                A <= q[7:0]; C <= q[8]; Z <= q[7:0] == 8'd0;
            end
        endcase

        // ------------------------------------------------ a keyboard gone
        if (mode[0]) begin
            if (ls != 2'b00 || rx_on || lst != 2'd0 || ts == T_GAP || ts == T_ACK) dcnt <= 16'd0;
            else if (dcnt == DISC_CYC) begin
                mode <= 2'b00; sof_due <= 1'b0; slot <= 1'b0; t_go <= 1'b0;
                tq_go <= 1'b0; ts <= T_IDLE;
                busy <= 1'b0; us <= U_F; pc <= 10'd1;
                dcnt <= 16'd0;
            end else dcnt <= dcnt + 16'd1;
        end else dcnt <= 16'd0;

        if (rst) begin
            us <= U_F; pc <= 10'd0; busy <= 1'b0; mode <= 2'b00; ts <= T_IDLE; tq_go <= 1'b0;
            t_go <= 1'b0; sof_due <= 1'b0; slot <= 1'b0; tmr <= 10'd0; dcnt <= 16'd0;
            A <= 8'd0; X <= 8'd0; Z <= 1'b0; C <= 1'b0; dev_addr <= 7'd0; dev_ep <= 4'd0;
            d_eop <= 8'd0; d_gto <= 4'd0;
        end
    end

    assign diag = {pc, us, mode, ls, ts, lst, t_res, A};
endmodule
