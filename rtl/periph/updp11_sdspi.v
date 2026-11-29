// updp11_sdspi.v - SD card in SPI mode: initialisation and 512-byte blocks
//
// See docs/soc.md section 8 (not in the SoC yet). After reset it waits
// PWR_CYC cycles, gives 80 clock cycles with CS at 1 and initialises the card
// at slow SCK (SLOW_HALF): CMD0, CMD8 (if not recognised, it is an SD v1),
// CMD55 + ACMD41 until it is no longer busy, CMD58 (CCS: SDHC/SDXC, block
// addressing) and, on an SDSC card, CMD16 (512). Then it switches to fast SCK
// (FAST_HALF) and raises ready; if anything fails, init_err.
//
// One operation: start (with ready and not busy) with lba (512-byte block,
// 23 bits: up to 4 GB) and we. Read (CMD17): each byte comes out on rd_data
// with rd_valid, which is held until rd_ready accepts it; the next byte is
// not requested from the card until then. Write (CMD24): the byte is taken in
// the cycle where wr_ready (combinational) and wr_valid are both 1; the writer
// holds wr_valid and the data until then. When finished, done (one cycle),
// with err if the card rejected the command or did not answer in time.
//
// Mode 0: SCK idles low, MOSI changes on the falling edge of SCK, MISO is
// sampled on the rising edge.

module updp11_sdspi #(
    parameter SLOW_HALF = 40,           // cycles per half period during initialisation (31.25 MHz: 390 kHz)
    parameter FAST_HALF = 2,            // afterwards (31.25 MHz: 7.8 MHz)
    parameter PWR_CYC   = 31250         // initial wait (1 ms)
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

    // ---------------------------------------------------------- SPI byte
    reg         slow;                   // slow SCK (initialisation)
    reg         x_go, x_busy, x_ph;
    reg  [7:0]  x_out, x_in, x_cnt;
    reg  [2:0]  x_bit;
    reg         miso_q;
    wire [7:0]  half_m1 = slow ? SLOW_HALF - 1 : FAST_HALF - 1;

    // ----------------------------------------------------------- sequence
    localparam
        S_PWR = 5'd0, S_CLK = 5'd1, S_CMD = 5'd2, S_GAP = 5'd3,
        S_I0 = 5'd4, S_I8 = 5'd5, S_I55 = 5'd6, S_I41 = 5'd7, S_I58 = 5'd8, S_I16 = 5'd9,
        S_IEND = 5'd10, S_FAIL = 5'd11, S_IDLE = 5'd12,
        S_RCMD = 5'd13, S_RTOK = 5'd14, S_RDATA = 5'd15, S_RHAND = 5'd16, S_RCRC = 5'd17,
        S_WCMD = 5'd18, S_WTOK = 5'd19, S_WDATA = 5'd20, S_WCRC = 5'd21, S_WRESP = 5'd22,
        S_WBUSY = 5'd23;

    reg  [4:0]  st, ret;                // state; return state from S_CMD / S_GAP
    reg  [23:0] cnt;                    // waits, retries and timeouts
    reg  [9:0]  n;                      // bytes
    reg         v2;                     // SD v2 (answered CMD8)
    reg         op, op_err;
    reg  [22:0] blk;
    // A single incrementer per counter (otherwise synthesis builds one per state)
    wire [23:0] cnt_1 = cnt + 24'd1;
    wire [9:0]  n_1   = n + 10'd1;

    // Command: S_CMD sends 0xFF, the 6 bytes and waits for R1 (and 4 more bytes
    // if c_long). The bytes are built from the command number.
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

    task finish(input e);               // CS to 1, one byte of clocks and go to S_IDLE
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
            // ---- byte engine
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

            // ---- sequence (advances when the engine is free)
            if (x_free) case (st)
            S_PWR: begin
                cnt <= cnt_1;
                if (cnt == PWR_CYC) begin cnt <= 24'd0; n <= 10'd0; st <= S_CLK; end
            end
            S_CLK: begin                                        // 80 cycles with CS at 1
                if (n == 10'd10) cmd(6'd0, 1'b0, S_I0);
                else begin n <= n_1; xfer(8'hFF); end
            end

            // ---- generic command
            S_CMD: begin
                if (c_i != 3'd7) begin
                    xfer(c_byte);
                    c_i <= c_i + 3'd1;
                    n   <= 10'd0;
                end else if (!c_resp) begin
                    // R1: the first byte with bit 7 at 0 (up to 16 tries)
                    if (n != 10'd0 && !x_in[7]) begin
                        r1 <= x_in; c_resp <= 1'b1; n <= 10'd0;
                        if (!c_long) st <= ret;
                        else xfer(8'hFF);
                    end else if (n == 10'd17) begin r1 <= 8'hFF; st <= ret; end
                    else begin n <= n_1; xfer(8'hFF); end
                end else begin
                    r32 <= {r32[23:0], x_in};                    // R3/R7: 4 more bytes
                    n   <= n + 10'd1;
                    if (n == 10'd3) st <= ret;
                    else xfer(8'hFF);
                end
            end
            S_GAP: begin                                        // CS to 1 and one byte of clocks
                if (!cs_n) begin cs_n <= 1'b1; xfer(8'hFF); end
                else begin
                    st <= ret;
                    if (op && ret == S_IDLE) begin done <= 1'b1; err <= op_err; op <= 1'b0; end
                end
            end

            // ---- initialisation
            S_I0: begin                                         // CMD0 done
                cs_n <= 1'b1;
                if (r1 == 8'h01) begin cnt <= 24'd0; cmd(6'd8, 1'b1, S_I8); end
                else if (cnt == 24'd100) st <= S_FAIL;
                else begin cnt <= cnt_1; cmd(6'd0, 1'b0, S_I0); end
            end
            S_I8: begin                                         // CMD8: v2 if it answers 1AA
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
            S_FAIL: begin init_err <= 1'b1; cs_n <= 1'b1; end            // stays here

            // ---- operations
            S_IDLE: if (!ready) ready <= 1'b1;                  // initialisation finished
            else if (start) begin
                op <= 1'b1; op_err <= 1'b0; blk <= lba;
                if (we) cmd(6'd24, 1'b0, S_WCMD);
                else    cmd(6'd17, 1'b0, S_RCMD);
            end

            // Read: FE token, 512 bytes, 2 CRC bytes
            S_RCMD: begin
                if (r1 != 8'h00) finish(1'b1);
                else begin cnt <= 24'd0; st <= S_RTOK; xfer(8'hFF); end
            end
            S_RTOK: begin
                if (x_in == 8'hFE) begin n <= 10'd0; st <= S_RDATA; xfer(8'hFF); end
                else if (x_in != 8'hFF || cnt == 24'd200000) finish(1'b1);  // error or > 100 ms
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

            // Write: FF, FE token, 512 bytes, 2 CRC bytes, response and busy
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
            S_WRESP: begin                                      // xxx0 0101: accepted
                if (x_in[4:0] == 5'b00101) begin cnt <= 24'd0; st <= S_WBUSY; xfer(8'hFF); end
                else if (x_in != 8'hFF || cnt == 24'd16) finish(1'b1);
                else begin cnt <= cnt_1; xfer(8'hFF); end
            end
            S_WBUSY: begin                                      // 00 while busy
                if (x_in != 8'h00) finish(1'b0);
                else if (cnt == 24'd1000000) finish(1'b1);       // > 500 ms
                else begin cnt <= cnt_1; xfer(8'hFF); end
            end
            default: st <= S_FAIL;
            endcase
        end
    end

endmodule
