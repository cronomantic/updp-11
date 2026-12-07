// ulpi_kbd_model.v - A ULPI PHY (the USB3317's link side) with a USB keyboard behind it,
// for testing a host link (rtl/usb/ulpi_kbd_host.v)
//
// The PHY: the 60 MHz clock, DIR/NXT/DATA as in the USB3317's datasheet (§6: a command
// taken with NXT, register writes and reads, a transmit's bytes taken one per NXT and
// ended by STP, RX CMDs on a line state change, a received packet framed by DIR and NXT
// with RX CMDs between its bytes); now and then it takes the bus before accepting a
// command (the link must try again). The bytes of a transmit are taken at the line's
// pace (a byte every 8 bit times, NXT a pulse); a transmit ends only with STP in a cycle
// with NXT high (§6.2.4.6: an STP without NXT is ignored, and the next NXT takes the bus's
// 00 as a byte); a register write keeps NXT high in its STP cycle (fig. 6.3); after STP the
// line shows the EOP (SE0, then J).
//
// The keyboard (LS = 1: low speed, endpoint 0 of 8 bytes, the keyboard as interface 0
// with endpoint 81h; LS = 0: full speed, endpoint 0 of MPS0 bytes, a boot mouse as
// interface 0 (endpoint 81h) and the keyboard as interface 1 (endpoint 82h), configuration
// value 2, SET_IDLE refused with a STALL): reset by SE0 (the PHY's high-speed terminations,
// Function Control 50h), then answering SETUP/IN/OUT as a device does, NAKing an IN now
// and then, and giving the reports queued with push_report, one per IN.
//
// It checks the host: the PHY set for the keyboard's speed while packets go (Function
// Control 46h or 45h, the pull-downs on), the CRCs, the address and endpoint of every
// token, the DATA0/1 of SETUP and status stages, an ACK for each data packet, a SOF (at
// low speed its PID alone, the keep-alive) at most 3 ms apart once frames have started,
// SET_PROTOCOL boot to the keyboard's interface, and no polling before the configuration.
// Each failure: a message and errors + 1.
`timescale 1ns/1ps
module ulpi_kbd_model #(
    parameter LS      = 1,
    parameter MPS0    = 64,                 // full speed's endpoint 0
    parameter NAK_PCT = 20,
    parameter SEED    = 1,
    parameter FRAME   = 60000               // the host's millisecond, in cycles
) (
    output reg        clk,
    output reg        dir,
    output reg        nxt,
    output reg  [7:0] dout,                 // what the PHY drives (with dir)
    input  wire [7:0] lin,                  // what the link drives (with its oe)
    input  wire       loe,
    input  wire       stp,
    input  wire       attached
);
    initial clk = 0;
    always #8.333 clk = ~clk;

    localparam integer CPB = LS ? 40 : 5;   // cycles of a bit
    localparam integer MP  = LS ? 8 : MPS0;

    integer errors = 0, resets = 0, enumerations = 0, sent = 0, nak_n = 0;
    integer seed = SEED;
    reg     configured = 0, boot = 0;

    // ---------------------------------------------------------------- registers
    reg [7:0] fc = 8'h41, otg = 8'h06, scratch = 8'h00;
    function [7:0] rreg(input [5:0] a);
        case (a)
        6'h00: rreg = 8'h24; 6'h01: rreg = 8'h04; 6'h02: rreg = 8'h06; 6'h03: rreg = 8'h00;
        6'h04, 6'h05, 6'h06: rreg = fc;
        6'h0A, 6'h0B, 6'h0C: rreg = otg;
        6'h16: rreg = scratch;
        default: rreg = 8'h00;
        endcase
    endfunction
    task wreg(input [5:0] a, input [7:0] d);
        case (a)
        6'h04: fc = d;  6'h05: fc = fc | d;  6'h06: fc = fc & ~d;
        6'h0A: otg = d; 6'h0B: otg = otg | d; 6'h0C: otg = otg & ~d;
        6'h16: scratch = d;
        default: ;
        endcase
    endtask

    // ---------------------------------------------------------------- the line
    wire       se0_forced = fc[1:0] == 2'b00 && !fc[2];     // HS terminations: SE0
    reg  [1:0] eop_ls;                      // the line during an EOP of ours (or 11: none)
    wire [1:0] line = !attached ? 2'b00 : se0_forced ? 2'b00 : eop_ls != 2'b11 ? eop_ls :
                      LS ? 2'b10 : 2'b01;
    reg  [1:0] line_told = 2'b00;           // what the last RX CMD said
    initial eop_ls = 2'b11;

    // the device's reset: SE0 forced for 2.5 us
    integer se0_cyc = 0;
    always @(posedge clk) begin
        if (!attached && configured) dev_reset;                     // (unplugged: no power)
        if (attached && se0_forced) begin
            se0_cyc = se0_cyc + 1;
            if (se0_cyc == 150) begin
                resets = resets + 1;
                dev_reset;
            end
        end else se0_cyc = 0;
    end

    // ---------------------------------------------------------------- the device
    reg  [6:0]  addr = 0, new_addr = 0;
    reg  [7:0]  setup [0:7];
    reg  [7:0]  din [0:127];                // a control read's data
    integer     din_len = 0, din_pos = 0, din_want = 0;
    reg         ctl_tog = 0;
    localparam  C_IDLE = 0, C_DIN = 1, C_SOUT = 2, C_SIN = 3, C_STALL = 4;
    integer     ctl = C_IDLE;
    integer     ctl_req = 0;                // 1 SET_ADDRESS, 2 SET_CONFIGURATION
    reg         k_tog = 0;
    reg  [63:0] rq [0:63];                  // the reports queued
    integer     rq_w = 0, rq_r = 0;
    reg  [7:0]  cfg_val;
    integer     kbd_if;
    reg  [3:0]  kbd_ep;
    integer     last_sof = -1, sof_seen = 0;   // (cycles)
    integer     cyc = 0;
    integer     n_last;
    always @(posedge clk) cyc = cyc + 1;

    task dev_reset;
        begin
            addr = 0; configured = 0; boot = 0; ctl = C_IDLE; k_tog = 0;
            last_sof = -1; sof_seen = 0;
        end
    endtask

    task push_report(input [63:0] r);
        begin rq[rq_w % 64] = r; rq_w = rq_w + 1; end
    endtask

    // the descriptors
    function [7:0] dev_desc(input integer i);
        case (i)
        0: dev_desc = 18; 1: dev_desc = 1; 2: dev_desc = 8'h10; 3: dev_desc = 1;
        4: dev_desc = 0; 5: dev_desc = 0; 6: dev_desc = 0; 7: dev_desc = MP;
        8: dev_desc = 8'h6D; 9: dev_desc = 8'h04; 10: dev_desc = 8'h1C; 11: dev_desc = 8'hC3;
        12: dev_desc = 1; 13: dev_desc = 1; 14: dev_desc = 1; 15: dev_desc = 2;
        16: dev_desc = 0; default: dev_desc = 1;
        endcase
    endfunction
    reg [7:0] cfg_ls [0:33];
    reg [7:0] cfg_fs [0:58];
    integer k;
    initial begin
        // LS: one interface, the keyboard, endpoint 81h
        {cfg_ls[0], cfg_ls[1], cfg_ls[2], cfg_ls[3], cfg_ls[4], cfg_ls[5], cfg_ls[6], cfg_ls[7],
         cfg_ls[8]} = {8'd9, 8'd2, 8'd34, 8'd0, 8'd1, 8'd1, 8'd0, 8'hA0, 8'd50};
        {cfg_ls[9], cfg_ls[10], cfg_ls[11], cfg_ls[12], cfg_ls[13], cfg_ls[14], cfg_ls[15],
         cfg_ls[16], cfg_ls[17]} = {8'd9, 8'd4, 8'd0, 8'd0, 8'd1, 8'd3, 8'd1, 8'd1, 8'd0};
        {cfg_ls[18], cfg_ls[19], cfg_ls[20], cfg_ls[21], cfg_ls[22], cfg_ls[23], cfg_ls[24],
         cfg_ls[25], cfg_ls[26]} = {8'd9, 8'h21, 8'h11, 8'h01, 8'd0, 8'd1, 8'h22, 8'h3F, 8'd0};
        {cfg_ls[27], cfg_ls[28], cfg_ls[29], cfg_ls[30], cfg_ls[31], cfg_ls[32], cfg_ls[33]} =
            {8'd7, 8'd5, 8'h81, 8'd3, 8'd8, 8'd0, 8'd10};
        // FS: a boot mouse (interface 0, 81h), then the keyboard (interface 1, 82h); value 2
        {cfg_fs[0], cfg_fs[1], cfg_fs[2], cfg_fs[3], cfg_fs[4], cfg_fs[5], cfg_fs[6], cfg_fs[7],
         cfg_fs[8]} = {8'd9, 8'd2, 8'd59, 8'd0, 8'd2, 8'd2, 8'd0, 8'hA0, 8'd50};
        {cfg_fs[9], cfg_fs[10], cfg_fs[11], cfg_fs[12], cfg_fs[13], cfg_fs[14], cfg_fs[15],
         cfg_fs[16], cfg_fs[17]} = {8'd9, 8'd4, 8'd0, 8'd0, 8'd1, 8'd3, 8'd1, 8'd2, 8'd0};
        {cfg_fs[18], cfg_fs[19], cfg_fs[20], cfg_fs[21], cfg_fs[22], cfg_fs[23], cfg_fs[24],
         cfg_fs[25], cfg_fs[26]} = {8'd9, 8'h21, 8'h11, 8'h01, 8'd0, 8'd1, 8'h22, 8'h32, 8'd0};
        {cfg_fs[27], cfg_fs[28], cfg_fs[29], cfg_fs[30], cfg_fs[31], cfg_fs[32], cfg_fs[33]} =
            {8'd7, 8'd5, 8'h81, 8'd3, 8'd4, 8'd0, 8'd10};
        {cfg_fs[34], cfg_fs[35], cfg_fs[36], cfg_fs[37], cfg_fs[38], cfg_fs[39], cfg_fs[40],
         cfg_fs[41], cfg_fs[42]} = {8'd9, 8'd4, 8'd1, 8'd0, 8'd1, 8'd3, 8'd1, 8'd1, 8'd0};
        {cfg_fs[43], cfg_fs[44], cfg_fs[45], cfg_fs[46], cfg_fs[47], cfg_fs[48], cfg_fs[49],
         cfg_fs[50], cfg_fs[51]} = {8'd9, 8'h21, 8'h11, 8'h01, 8'd0, 8'd1, 8'h22, 8'h3F, 8'd0};
        {cfg_fs[52], cfg_fs[53], cfg_fs[54], cfg_fs[55], cfg_fs[56], cfg_fs[57], cfg_fs[58]} =
            {8'd7, 8'd5, 8'h82, 8'd3, 8'd8, 8'd0, 8'd10};
        cfg_val = LS ? 8'd1 : 8'd2;
        kbd_if  = LS ? 0 : 1;
        kbd_ep  = LS ? 4'd1 : 4'd2;
    end

    // ---------------------------------------------------------------- CRCs
    function [15:0] crc16_byte(input [15:0] c, input [7:0] d);
        integer b;
        reg [15:0] x;
        begin
            x = c;
            for (b = 0; b < 8; b = b + 1) x = (x[0] ^ d[b]) ? ((x >> 1) ^ 16'hA001) : (x >> 1);
            crc16_byte = x;
        end
    endfunction
    function [4:0] crc5_of(input [10:0] v);
        integer b;
        reg [4:0] x;
        begin
            x = 5'h1F;
            for (b = 0; b < 11; b = b + 1) x = (x[0] ^ v[b]) ? ((x >> 1) ^ 5'h14) : (x >> 1);
            crc5_of = ~x;
        end
    endfunction

    task fail(input [8*64-1:0] what);
        begin
            $display("FAIL: model (%0s, t=%0t): %0s", LS ? "LS" : "FS", $time, what);
            errors = errors + 1;
        end
    endtask

    // ---------------------------------------------------------------- the PHY's side
    localparam M_IDLE = 0, M_ACC = 1, M_LTX = 2, M_WD = 3, M_WSTP = 4, M_RD1 = 5, M_RD2 = 6,
               M_RD3 = 7, M_RXC1 = 8, M_RXC2 = 9, M_RXC3 = 10, M_PK = 11, M_PKEND = 12,
               M_PKEND2 = 13;
    integer   ms = M_IDLE;
    reg [7:0] cmd;
    reg [7:0] hp [0:80];                    // the host's packet: PID, then its bytes
    integer   hp_n = 0;
    integer   pace = 0;                     // cycles to the next NXT of a transmit
    // what goes to the host
    reg [7:0] tp [0:80];
    integer   tp_n = 0, tp_i = 0, tp_wait = -1, tp_gap = 0;
    reg       await_ack = 0;                // a data packet of ours, waiting for its ACK
    integer   ack_deadline = 0;
    integer   ack_kind = 0;                 // 1 control data, 2 status (IN), 3 report
    reg       tx_pending_eop = 0;
    integer   eop_t = 0;
    integer   start_n = 200;                // the PHY's start-up: DIR high

    initial begin dir = 1; nxt = 0; dout = 8'h00; end

    function [7:0] rxcmd(input [1:0] l, input [1:0] ev);
        rxcmd = {2'b01, ev, 2'b10, l};      // ID high, VBUS valid
    endfunction

    always @(posedge clk) begin
        // the bus while the link drives
        if (dir && loe) fail("the link drives the bus while DIR is high");

        // a pending EOP after a transmit of the host's: SE0 for 2 bits, then J
        if (tx_pending_eop) begin
            if (cyc == eop_t) eop_ls <= 2'b00;
            if (cyc == eop_t + 2 * CPB) begin eop_ls <= 2'b11; tx_pending_eop <= 0; end
        end

        case (ms)
        M_IDLE:
            if (start_n > 0) begin
                start_n = start_n - 1;
                if (start_n == 0) begin dir <= #2 0; end
            end else if (!dir && loe && lin != 8'h00) begin     // a command
                if ($urandom(seed) % 16 == 0) begin
                    ms = M_RXC1; dir <= #2 1;                   // (the PHY first)
                end else begin
                    cmd = lin;
                    nxt <= #2 1;
                    ms = M_ACC;
                end
            end else if (!dir && line != line_told && !(loe && lin != 0)) begin
                ms = M_RXC1; dir <= #2 1;
            end else if (!dir && tp_wait == 0 && !(loe && lin != 0)) begin
                dir <= #2 1; nxt <= #2 1;                       // a packet, RxActive
                tp_i = 0; tp_gap = 1; ms = M_PK;
            end
        M_ACC: begin                                            // NXT was high: taken
            if (cmd[7:6] == 2'b10) begin
                if (cmd[5:0] == 6'h2F) fail("extended register write");
                ms = M_WD;                                      // NXT stays: the data
            end else if (cmd[7:6] == 2'b11) begin
                nxt <= #2 0; dir <= #2 1; ms = M_RD1;
            end else if (cmd[7:6] == 2'b01) begin
                hp[0] = {~cmd[3:0], cmd[3:0]}; hp_n = 1;
                nxt <= #2 0; pace = 8 * CPB - 1; ms = M_LTX;
                if (fc != (LS ? 8'h46 : 8'h45) || otg[2:1] != 2'b11)
                    fail("a packet with the PHY not set for the keyboard's speed");
            end else begin fail("unknown command"); nxt <= #2 0; ms = M_IDLE; end
        end
        M_WD: begin                                             // the register's data
            if (stp) fail("STP instead of a register's data");
            hp[0] = lin;
            ms = M_WSTP;                                        // (NXT stays: the STP cycle)
        end
        M_WSTP: begin
            if (!stp) fail("no STP after a register write");
            else wreg(cmd[5:0], hp[0]);
            nxt <= #2 0;
            ms = M_IDLE;
        end
        M_RD1: begin dout <= #2 rreg(cmd[5:0]); ms = M_RD2; end
        M_RD2: begin dir <= #2 0; ms = M_RD3; end
        M_RD3: ms = M_IDLE;
        M_LTX: begin                                            // a transmit's bytes
            if (nxt && stp) begin                               // the end: STP with NXT
                if (lin != 8'h00) fail("STP with data other than 00");
                nxt <= #2 0;
                ms = M_IDLE;
                host_packet;
                tx_pending_eop <= 1; eop_t = cyc + 4 * CPB;
            end else if (nxt) begin                             // a byte (an STP without NXT
                hp[hp_n] = lin; hp_n = hp_n + 1;                // was ignored: this may be 00)
                nxt <= #2 0; pace = 8 * CPB - 1;
                if (hp_n > 70) begin fail("a transmit that does not end"); hp_n = 1; end
            end else if (pace > 0) pace = pace - 1;
            else nxt <= #2 1;
        end
        M_RXC1: begin dout <= #2 rxcmd(line, 2'b00); line_told <= line; ms = M_RXC2; end
        M_RXC2: begin dir <= #2 0; ms = M_RXC3; end
        M_RXC3: ms = M_IDLE;
        M_PK: begin                                             // a packet to the host
            if (tp_gap > 0) begin
                tp_gap = tp_gap - 1;
                nxt <= #2 0;
                dout <= #2 rxcmd(line, 2'b01);
            end else begin
                dout <= #2 tp[tp_i]; nxt <= #2 1;
                tp_i = tp_i + 1;
                tp_gap = 1 + ($urandom(seed) % 6);
                if (tp_i == tp_n) ms = M_PKEND;
            end
        end
        M_PKEND: begin nxt <= #2 0; dout <= #2 rxcmd(line, 2'b00); ms = M_PKEND2; end
        M_PKEND2: begin
            dir <= #2 0; ms = M_RXC3; tp_wait = -1;
            line_told <= line;
            if (await_ack) ack_deadline = cyc + 20 * CPB + 400;
        end
        default: ms = M_IDLE;
        endcase

        if (tp_wait > 0) tp_wait = tp_wait - 1;
        if (await_ack && ack_deadline != 0 && cyc > ack_deadline) begin
            await_ack = 0; ack_deadline = 0;            // no ACK: the same again next time
        end

        // keep-alive / SOF
        if (last_sof >= 0 && configured && attached && cyc - last_sof > 3 * FRAME) begin
            fail("more than 3 ms without a SOF / keep-alive");
            last_sof = cyc;
        end
    end

    // ---------------------------------------------------------------- the host's packets
    task reply(input [7:0] pid, input integer n);   // tp[1..n] already set; tp[0] = pid
        begin
            tp[0] = pid; tp_n = n + 1;
            tp_wait = 7 * CPB + ($urandom(seed) % (3 * CPB));     // (after our EOP)
        end
    endtask
    task reply_data(input tog, input integer n);    // tp[1..n] the payload: CRC added
        reg [15:0] c;
        integer i;
        begin
            c = 16'hFFFF;
            for (i = 1; i <= n; i = i + 1) c = crc16_byte(c, tp[i]);
            tp[n + 1] = ~c[7:0]; tp[n + 2] = ~c[15:8];
            reply(tog ? 8'h4B : 8'hC3, n + 2);
            await_ack = 1; ack_deadline = 0;
        end
    endtask

    reg [3:0]  pid;
    reg [6:0]  t_addr;
    reg [3:0]  t_ep;
    reg [3:0]  last_tok;                    // the token before a data packet
    reg [3:0]  last_ep;
    reg [15:0] c16;
    integer    i, n, w;
    task host_packet;
        begin
            pid = hp[0][3:0];
            if (pid == 4'h5) begin                                  // SOF
                if (LS) begin
                    if (hp_n != 1) fail("low speed: a SOF with bytes (expected its PID alone)");
                end else begin
                    if (hp_n != 3) fail("a SOF of the wrong size");
                    else if (crc5_of({hp[2][2:0], hp[1]}) != hp[2][7:3]) fail("SOF CRC5");
                end
                last_sof = cyc; sof_seen = sof_seen + 1;
            end else if (pid == 4'h2) begin                         // ACK
                if (!await_ack) fail("an ACK for nothing");
                else begin
                    await_ack = 0; ack_deadline = 0;
                    if (ack_kind == 1) begin            // (a full last packet short of
                        din_pos = din_pos + n_last;     // what was asked: an empty one next)
                        ctl_tog = !ctl_tog;
                        if (n_last < MP || din_pos >= din_want) ctl = C_SOUT;
                    end else if (ack_kind == 2) begin
                        ctl = C_IDLE;
                        if (ctl_req == 1) addr = new_addr;
                        if (ctl_req == 2) begin configured = 1; enumerations = enumerations + 1; k_tog = 0; end
                    end else if (ack_kind == 3) begin
                        k_tog = !k_tog; rq_r = rq_r + 1; sent = sent + 1;
                    end
                end
            end else if (pid == 4'h1 || pid == 4'h9 || pid == 4'hD) begin   // OUT, IN, SETUP
                if (hp_n != 3) fail("a token of the wrong size");
                else if (crc5_of({hp[2][2:0], hp[1]}) != hp[2][7:3]) fail("token CRC5");
                t_addr = hp[1][6:0]; t_ep = {hp[2][2:0], hp[1][7]};
                last_tok = pid; last_ep = t_ep;
                if (!attached) ;
                else if (t_addr != addr) fail("a token to another address");
                else if (pid == 4'h9) in_token;
                else if (t_ep != 0) fail("SETUP/OUT to an endpoint other than 0");
            end else if (pid == 4'h3 || pid == 4'hB) begin          // DATA0/1
                c16 = 16'hFFFF;
                for (i = 1; i < hp_n; i = i + 1) c16 = crc16_byte(c16, hp[i]);
                if (c16 != 16'hB001) fail("data CRC16");
                else if (last_tok == 4'hD) begin
                    if (pid != 4'h3) fail("SETUP's data not DATA0");
                    if (hp_n != 11) fail("SETUP's data not 8 bytes");
                    for (i = 0; i < 8; i = i + 1) setup[i] = hp[i + 1];
                    reply(8'hD2, 0);                                // ACK
                    do_setup;
                end else if (last_tok == 4'h1) begin
                    if (ctl == C_SOUT) begin
                        if (pid != 4'hB || hp_n != 3) fail("the status OUT is not an empty DATA1");
                        reply(8'hD2, 0); ctl = C_IDLE;
                    end else if (ctl == C_STALL) reply(8'h1E, 0);
                    else fail("an OUT out of place");
                end else fail("data after no SETUP/OUT");
            end else fail("a packet the host should not send");
        end
    endtask

    task in_token;
        begin
            if (t_ep == 0) begin
                if (ctl == C_STALL) reply(8'h1E, 0);
                else if (($urandom(seed) % 100) < NAK_PCT) begin reply(8'h5A, 0); nak_n = nak_n + 1; end
                else if (ctl == C_DIN) begin
                    n = din_len - din_pos; if (n > MP) n = MP;
                    for (i = 0; i < n; i = i + 1) tp[i + 1] = din[din_pos + i];
                    n_last = n; ack_kind = 1;
                    reply_data(ctl_tog, n);
                end else if (ctl == C_SIN) begin
                    ack_kind = 2; reply_data(1'b1, 0);
                end else fail("an IN on endpoint 0 out of place");
            end else if (!configured) fail("polling before SET_CONFIGURATION");
            else if (t_ep != kbd_ep) begin fail("an IN to an endpoint other than the keyboard's"); reply(8'h1E, 0); end
            else if (!boot) fail("polling before SET_PROTOCOL boot");
            else if (rq_r == rq_w || ($urandom(seed) % 100) < NAK_PCT) begin reply(8'h5A, 0); nak_n = nak_n + 1; end
            else begin
                for (i = 0; i < 8; i = i + 1) tp[i + 1] = rq[rq_r % 64][8 * i +: 8];
                ack_kind = 3;
                reply_data(k_tog, 8);
            end
        end
    endtask

    task do_setup;
        begin
            w = {setup[7], setup[6]};
            ctl_tog = 1; ctl_req = 0; din_pos = 0;
            if (setup[0] == 8'h80 && setup[1] == 8'h06 && setup[3] == 8'h01) begin
                din_len = w < 18 ? w : 18;
                for (i = 0; i < din_len; i = i + 1) din[i] = dev_desc(i);
                din_want = w; ctl = C_DIN;
            end else if (setup[0] == 8'h80 && setup[1] == 8'h06 && setup[3] == 8'h02) begin
                n = LS ? 34 : 59;
                din_len = w < n ? w : n;
                for (i = 0; i < din_len; i = i + 1) din[i] = LS ? cfg_ls[i] : cfg_fs[i];
                din_want = w; ctl = C_DIN;
            end else if (setup[0] == 8'h00 && setup[1] == 8'h05) begin
                if (addr != 0) fail("SET_ADDRESS twice");
                new_addr = setup[2]; ctl_req = 1; ctl = C_SIN;
            end else if (setup[0] == 8'h00 && setup[1] == 8'h09) begin
                if (setup[2] != cfg_val) fail("SET_CONFIGURATION with the wrong value");
                if (addr == 0) fail("SET_CONFIGURATION at address 0");
                ctl_req = 2; ctl = C_SIN;
            end else if (setup[0] == 8'h21 && setup[1] == 8'h0B) begin
                if (setup[4] != kbd_if) fail("SET_PROTOCOL to the wrong interface");
                if (setup[2] != 0) fail("SET_PROTOCOL not boot");
                if (!configured) fail("SET_PROTOCOL before SET_CONFIGURATION");
                boot = 1; ctl = C_SIN;
            end else if (setup[0] == 8'h21 && setup[1] == 8'h0A) begin
                if (setup[4] != kbd_if) fail("SET_IDLE to the wrong interface");
                ctl = LS ? C_SIN : C_STALL;                         // (FS: refused)
            end else begin
                fail("an unexpected request");
                ctl = C_STALL;
            end
        end
    endtask
endmodule
