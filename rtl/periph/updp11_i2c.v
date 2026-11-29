// updp11_i2c.v - Byte-level I2C master, Wishbone slave
//
// Single master; supports the slave holding the clock (clock stretching).
// Registers (8-byte window):
//   +0 CSR  bit 0  START: start condition (repeated start if we already own the bus)
//           bit 1  STOP: stop condition at the end
//           bit 2  WRITE: send DATA and read the slave's ACK
//           bit 3  READ: receive a byte into DATA and answer with ACK
//           bit 4  NAK: with READ, answer NACK (last byte of a read)
//           bit 5  RXNAK: the slave did not ACK the last WRITE (read only)
//           bit 6  IE: with IE, DONE requests an interrupt (also if it was
//                  already 1 when IE is set)
//           bit 7  DONE: ready (read only); 0 while the command runs
//   +2 DATA byte to send / last byte received
//   +4 DIV  SCL quarter period = DIV + 1 cycles (SCL = clock / (4 (DIV + 1)));
//           8 bits, 255 after reset
//   +6      reads 0
// A CSR write with some command bit (0 to 3) and DONE at 1 starts it; the
// command bits run in the order START, WRITE or READ, STOP, and read as 0.
// With DONE at 0, only IE changes.
//
// Open-drain pins: scl_oe / sda_oe = 1 pulls the line low; otherwise it is
// released (external pull-up). The inputs are synchronised.

module updp11_i2c (
    input  wire        clk,
    input  wire        rst,

    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [2:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,

    output reg         irq,
    input  wire        irq_ack,

    input  wire        scl_i,
    output wire        scl_oe,
    input  wire        sda_i,
    output wire        sda_oe
);

    localparam P_IDLE = 2'd0, P_START = 2'd1, P_BIT = 2'd2, P_STOP = 2'd3;

    reg  [1:0] ph, q;
    reg  [3:0] bn;                      // bit within the byte (8 = ACK)
    reg  [7:0] sr, div, cnt;
    reg        p_rw, p_rd, p_stop, nak, rxnak, ie, done;
    reg        scl_r, sda_r;            // 1 = released
    reg  [1:0] scl_s, sda_s;

    assign scl_oe = ~scl_r;
    assign sda_oe = ~sda_r;

    always @(posedge clk) begin
        scl_s <= {scl_s[0], scl_i};
        sda_s <= {sda_s[0], sda_i};
    end
    wire scl_in = scl_s[1], sda_in = sda_s[1];

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;
    wire wlo = wr & sel_i[0];

    wire wcsr  = wlo && adr_i == 2'd0;
    wire go    = wcsr && done && (dat_i[3:0] != 4'd0);
    // The quarter period does not advance while the slave holds SCL low
    wire tick  = (ph != P_IDLE) && cnt == 8'd0 && !(scl_r && !scl_in);
    // Last quarter of the phase: what comes next
    wire last  = tick && q == 2'd3;
    wire bdone = last && ph == P_BIT && bn == 4'd8;
    wire finish   = last && ((ph == P_STOP) ||
                          (ph == P_START && !p_rw && !p_stop) ||
                          (ph == P_BIT && bn == 4'd8 && !p_stop));
    wire bitv  = (bn == 4'd8) ? (p_rd ? nak : 1'b1) : (p_rd ? 1'b1 : sr[7]);

    wire ie_n   = wcsr ? dat_i[6] : ie;
    wire done_n = finish | (done & ~go);

    always @(posedge clk) begin
        if (rst) begin
            ph <= P_IDLE; q <= 2'd0; bn <= 4'd0; div <= 8'hFF; cnt <= 8'd0;
            p_rw <= 1'b0; p_rd <= 1'b0; p_stop <= 1'b0; nak <= 1'b0; rxnak <= 1'b0;
            ie <= 1'b0; done <= 1'b1; scl_r <= 1'b1; sda_r <= 1'b1;
            irq <= 1'b0; ack_o <= 1'b0;
        end else begin
            ack_o <= acc;
            case (adr_i)
            2'd0: dat_o <= {8'd0, done, ie, rxnak, nak, 4'd0};
            2'd1: dat_o <= {8'd0, sr};
            2'd2: dat_o <= {8'd0, div};
            default: dat_o <= 16'd0;
            endcase

            if (wlo && adr_i == 2'd1 && done) sr  <= dat_i[7:0];
            if (wlo && adr_i == 2'd2)         div <= dat_i[7:0];

            if (go) begin
                p_rw   <= dat_i[2] | dat_i[3];
                p_rd   <= dat_i[3];
                p_stop <= dat_i[1];
                nak    <= dat_i[4];
                q      <= 2'd0;
                bn     <= 4'd0;
                cnt    <= div;
                ph     <= dat_i[0] ? P_START : (dat_i[2] | dat_i[3]) ? P_BIT : P_STOP;
            end else if (ph != P_IDLE) begin
                if (!(scl_r && !scl_in))
                    cnt <= (cnt == 8'd0) ? div : cnt - 8'd1;
                if (tick) begin
                    q <= q + 2'd1;
                    case (ph)
                    P_START: case (q)               // SDA to 1, SCL to 1, SDA to 0, SCL to 0
                        2'd0: sda_r <= 1'b1;
                        2'd1: scl_r <= 1'b1;
                        2'd2: sda_r <= 1'b0;
                        default: scl_r <= 1'b0;
                        endcase
                    P_BIT: case (q)                 // bit, SCL to 1, sample, SCL to 0
                        2'd0: sda_r <= bitv;
                        2'd1: scl_r <= 1'b1;
                        2'd2: if (bn == 4'd8) begin
                                  if (!p_rd) rxnak <= sda_in;
                              end else
                                  sr <= {sr[6:0], sda_in};
                        default: begin scl_r <= 1'b0; bn <= bn + 4'd1; end
                        endcase
                    default: case (q)               // STOP: SDA to 0, SCL to 1, SDA to 1
                        2'd0: sda_r <= 1'b0;
                        2'd1: scl_r <= 1'b1;
                        2'd2: sda_r <= 1'b1;
                        default: ;
                        endcase
                    endcase
                    if (last) begin
                        if (ph == P_START && p_rw)   begin ph <= P_BIT; bn <= 4'd0; end
                        else if ((ph == P_START || bdone) && p_stop) ph <= P_STOP;
                        else if (ph != P_BIT || bdone) ph <= P_IDLE;
                    end
                end
            end
            ie   <= ie_n;
            done <= done_n;

            // Request: on completion with IE, or when IE is set with DONE at
            // 1; withdrawn by the ack, by clearing IE or by starting another
            // command
            if ((finish && ie_n) || (ie_n && !ie && done))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !done_n)        irq <= 1'b0;
        end
    end

    assign err_o   = 1'b0;
    assign stall_o = 1'b0;

endmodule
