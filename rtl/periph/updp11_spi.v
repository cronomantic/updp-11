// updp11_spi.v - 8-bit SPI master, Wishbone slave
//
// Registers (8-byte window):
//   +0 CSR  bit 0      CPHA: 0 = sample on the first SCK edge, 1 on the second
//           bit 1      CPOL: SCK idle level
//           bit 2      LSB: least significant bit first (otherwise MSB first)
//           bit 6      IE: with IE, DONE requests an interrupt (also if it was
//                      already 1 when IE is set)
//           bit 7      DONE: ready (read only); 0 during a transfer
//           bits 11:8  CS: 1 = CSn line active (low). NCS lines (1 to 4); the
//                      extra bits read as 0
//   +2 DATA writing starts the transfer of the low byte (ignored while DONE
//           is 0); reading returns the last byte received
//   +4 DIV  SCK = clock / (2 (DIV + 1)); 8 bits, 255 after reset
//   +6      reads 0
// Software drives CS: it asserts it, transfers the bytes and deasserts it.

module updp11_spi #(
    parameter NCS = 1                   // chip-select lines (1 to 4)
) (
    input  wire           clk,
    input  wire           rst,

    input  wire           cyc_i,
    input  wire           stb_i,
    input  wire           we_i,
    input  wire [2:1]     adr_i,
    input  wire [1:0]     sel_i,
    input  wire [15:0]    dat_i,
    output reg  [15:0]    dat_o,
    output reg            ack_o,
    output wire           err_o,
    output wire           stall_o,

    output reg            irq,
    input  wire           irq_ack,

    output wire           sck,
    output wire           mosi,
    input  wire           miso,
    output wire [NCS-1:0] cs_n
);

    reg  [NCS-1:0] cs;
    reg            cpha, cpol, lsb, ie, done;
    reg  [7:0]     div, hc, sr;
    reg  [3:0]     ec;                  // SCK edges done (16 per byte)
    reg            sck_r, mosi_r;

    assign sck  = sck_r;
    assign mosi = mosi_r;
    assign cs_n = ~cs;
    wire [3:0] cs4 = cs;                // zero-extended

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;
    wire wlo = wr & sel_i[0];
    wire whi = wr & sel_i[1];

    wire start  = wlo && adr_i == 2'd1 && done;
    wire edge_t = !done && hc == 8'd0;              // SCK edge
    // Odd edges (1st, 3rd...) are the first edge of each bit
    wire first  = !ec[0];
    wire samp   = edge_t && (first ^ cpha);         // sample MISO
    wire chg    = edge_t && !(first ^ cpha);        // shift out the next bit
    wire finish    = edge_t && ec == 4'd15;

    wire ie_n   = (wlo && adr_i == 2'd0) ? dat_i[6] : ie;
    wire done_n = finish | (done & ~start);

    always @(posedge clk) begin
        if (rst) begin
            cs <= {NCS{1'b0}}; cpha <= 1'b0; cpol <= 1'b0; lsb <= 1'b0;
            ie <= 1'b0; done <= 1'b1; div <= 8'hFF; hc <= 8'd0; ec <= 4'd0;
            sck_r <= 1'b0; mosi_r <= 1'b0; irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {4'd0, cs4, done, ie, 3'd0, lsb, cpol, cpha};
            2'd1: dat_o <= {8'd0, sr};
            2'd2: dat_o <= {8'd0, div};
            default: dat_o <= 16'd0;
            endcase

            if (adr_i == 2'd0) begin
                if (wlo) begin
                    cpha <= dat_i[0]; cpol <= dat_i[1]; lsb <= dat_i[2];
                    if (done) sck_r <= dat_i[1];
                end
                if (whi) cs <= dat_i[8 +: NCS];
            end
            if (adr_i == 2'd2 && wlo) div <= dat_i[7:0];

            // Transfer
            if (start) begin
                sr     <= dat_i[7:0];
                mosi_r <= lsb ? dat_i[0] : dat_i[7];
                hc     <= div;
                ec     <= 4'd0;
            end else if (!done) begin
                hc <= (hc == 8'd0) ? div : hc - 8'd1;
                if (edge_t) begin
                    sck_r <= ~sck_r;
                    ec    <= ec + 4'd1;
                end
                if (samp) sr <= lsb ? {miso, sr[7:1]} : {sr[6:0], miso};
                if (chg && !finish) mosi_r <= lsb ? sr[0] : sr[7];
            end
            ie   <= ie_n;
            done <= done_n;

            // Request: on completion with IE, or when IE is set with DONE at
            // 1; withdrawn by the ack, by clearing IE or by starting another
            // transfer
            if ((finish && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)        irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
