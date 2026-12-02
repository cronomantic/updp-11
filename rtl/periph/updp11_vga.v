// updp11_vga.v - 40x30 character VGA text display, Wishbone slave
//
// See docs/soc.md section 8. 640x480 at 60 Hz, with square pixels. The timing
// and the picture run on pclk, the pixel clock: it must run at 25 MHz (25.175
// nominal). It may be the system clock (clk) itself, or, with OWN_PCLK, one
// of its own: the RAMs have a side on each clock, VBL crosses to clk by a
// toggle and UCH to pclk by two flip-flops (it is static while it matters).
// 8x8-dot
// characters drawn at double size (16x16 pixels), from the FONT font (2 KB:
// tools/font.py), and 2-bit colour per component.
//
// Screen (4 KB window): one word per character, left to right and top to
// bottom (row x 40 + column; 1,200 used, the rest is plain memory):
//   bits 7-0   character code
//   bits 11-8  ink, bits 15-12 background: 16 colours (fixed CGA-style
//              palette: 0 black, 1 blue, 2 green, 3 cyan, 4 red, 5 magenta,
//              6 brown, 7 light grey, 8 dark grey, 9-15 the light versions,
//              15 white)
// The CPU reads and writes at any time; a MOVB to the even address changes
// the character and to the odd address, the colour.
//
// The RAM is true dual-port (EFX_DPRAM_5K, Gowin's DPB): the CPU reads and
// writes on one side (clk) and the VGA reads on the other (pclk), with no
// waiting.
//
// Registers (8-byte window):
//   +0 CSR  bit 7 VBL: vertical retrace has started (60 times a second);
//           cleared by writing 0. bit 6 IE: with IE, VBL requests an
//           interrupt (also if it was already 1 when IE is set).
//           bit 0 UCH: codes C0-FF come from the 64 user characters (RAM)
//           instead of the fixed font (ROM), as on the VIC-20 or the C64
//   +2 FRM  frames since reset (read only)
//   +4 UADR address in the user characters: (code - C0) x 8 + row (9 bits);
//           advances by itself after each UDAT access
//   +6 UDAT row (8 bits, the leftmost dot is bit 7) at UADR: read or write,
//           and UADR advances. At power-up, all 64 are 0

module updp11_vga #(
    parameter FONT = "font.hex",
    parameter OWN_PCLK = 0              // 1: pclk is not clk (the crossings above)
) (
    input  wire        clk,             // system clock: the bus and the registers
    input  wire        rst,             // the registers (the bus INIT too)
    input  wire        pclk,            // pixel clock: 25 MHz (it may be clk)
    input  wire        rst_t,           // the timing, on pclk: the board's reset only, so
                                        // that a RESET instruction does not cut the picture
                                        // (and an HDMI output stays in step: updp11_hdmi_out)

    // Screen: 4 KB
    input  wire        cyc_i,
    input  wire        scr_stb,
    input  wire        we_i,
    input  wire [11:1] adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output wire [15:0] scr_dat_o,
    output reg         scr_ack,
    // Registers: 8 bytes (adr_i[2:1])
    input  wire        reg_stb,
    output reg  [15:0] reg_dat_o,
    output reg         reg_ack,

    output reg         irq,
    input  wire        irq_ack,

    // VGA
    output reg  [1:0]  vga_r,
    output reg  [1:0]  vga_g,
    output reg  [1:0]  vga_b,
    output reg         vga_hs,          // active low
    output reg         vga_vs,          // active low

    // The text as a layer, for a GPU that puts it over its picture (updp11_gpu),
    // on pclk: the pixel counters (the position whose colour comes out three
    // cycles later) and, in step with vga_r/g/b, the pixel's colour number, ink
    // or background, and whether it is in the visible area
    output wire [9:0]  pix_x,
    output wire [9:0]  pix_y,
    output reg  [3:0]  t_idx,
    output reg         t_ink,
    output reg         t_vis
);

    // -------------------------------------------------------------- Timing
    // 640x480 at 60 Hz: 800-pixel line (640 + 16 + 96 + 48), 525-line frame
    // (480 + 10 + 2 + 33); both syncs active low
    reg  [9:0] hc, vc;
    always @(posedge pclk) begin
        if (rst_t) begin
            hc <= 10'd0; vc <= 10'd0;
        end else if (hc == 10'd799) begin
            hc <= 10'd0;
            vc <= (vc == 10'd524) ? 10'd0 : vc + 10'd1;
        end else
            hc <= hc + 10'd1;
    end

    assign pix_x = hc;
    assign pix_y = vc;

    // ---------------------------------------------------------------- RAM
    // Two 2,048-entry byte lanes: side A, the CPU (read and write, clk);
    // side B, the VGA (read, pclk). On a write, side A does not read (what a write
    // gives back is not used): the "normal" mode of the dual-port block RAMs,
    // the only ones the Gowin GW1N-9 has besides write-through
    reg  [7:0] ram_ch [0:2047];
    reg  [7:0] ram_co [0:2047];
    reg  [7:0] qa_ch, qa_co;
    wire       acc = cyc_i & scr_stb;

    always @(posedge clk) begin
        if (acc & we_i & sel_i[0]) ram_ch[adr_i] <= dat_i[7:0];
        else                       qa_ch <= ram_ch[adr_i];
    end
    always @(posedge clk) begin
        if (acc & we_i & sel_i[1]) ram_co[adr_i] <= dat_i[15:8];
        else                       qa_co <= ram_co[adr_i];
    end
    assign scr_dat_o = {qa_co, qa_ch};

    reg  [7:0] font [0:2047];
    initial $readmemh(FONT, font);

    // User characters: 64 x 8 rows. Side A, the CPU (through UADR and UDAT,
    // clk); side B, the VGA (pclk)
    reg  [7:0] uram [0:511];
    reg        uch;                     // CSR bit 0
    reg  [8:0] uadr;
    reg  [7:0] udat;                    // uram[uadr], always ready to be read
    integer    k;
    initial for (k = 0; k < 512; k = k + 1) uram[k] = 8'h00;
    wire       wudat = cyc_i & reg_stb & we_i & sel_i[0] & (adr_i[2:1] == 2'd3);
    always @(posedge clk) begin
        if (wudat) uram[uadr] <= dat_i[7:0];
        else       udat <= uram[uadr];          // (UADR moves on after the write)
    end

    // Stage 0: character address (row x 40 + column)
    wire [4:0]  row  = vc[8:4];
    wire [5:0]  col  = hc[9:4];
    wire [10:0] addr = {row, 5'd0} + {2'b00, row, 3'd0} + {5'd0, col};
    reg  [7:0]  qb_ch, qb_co;
    always @(posedge pclk) begin
        qb_ch <= ram_ch[addr];
        qb_co <= ram_co[addr];
    end
    // Stages 1 and 2: font row and colour; then the dot
    reg  [7:0] f_q, u_q, co_2;
    reg        use_u;                   // the character comes from the user RAM
    reg  [2:0] x_1, x_2, y_1;
    reg  [1:0] vis, hs_d, vs_d;         // 2-cycle delays (plus the output register)
    reg  [1:0] uch_p;                   // UCH, brought to pclk
    wire       uch_v = OWN_PCLK ? uch_p[1] : uch;
    always @(posedge pclk) begin
        uch_p <= {uch_p[0], uch};
        y_1  <= vc[3:1];
        x_1  <= hc[3:1];
        f_q  <= font[{qb_ch, y_1}];
        u_q  <= uram[{qb_ch[5:0], y_1}];
        use_u <= uch_v && qb_ch[7:6] == 2'b11;
        co_2 <= qb_co;
        x_2  <= x_1;
        vis  <= {vis[0], hc < 10'd640 && vc < 10'd480};
        hs_d <= {hs_d[0], !(hc >= 10'd656 && hc < 10'd752)};
        vs_d <= {vs_d[0], !(vc >= 10'd490 && vc < 10'd492)};
    end

    // CGA-style palette, RGB with 2 bits per component
    function [5:0] pal(input [3:0] c);
        case (c)
        4'd0:  pal = 6'b00_00_00;  4'd1:  pal = 6'b00_00_10;
        4'd2:  pal = 6'b00_10_00;  4'd3:  pal = 6'b00_10_10;
        4'd4:  pal = 6'b10_00_00;  4'd5:  pal = 6'b10_00_10;
        4'd6:  pal = 6'b10_01_00;  4'd7:  pal = 6'b10_10_10;
        4'd8:  pal = 6'b01_01_01;  4'd9:  pal = 6'b01_01_11;
        4'd10: pal = 6'b01_11_01;  4'd11: pal = 6'b01_11_11;
        4'd12: pal = 6'b11_01_01;  4'd13: pal = 6'b11_01_11;
        4'd14: pal = 6'b11_11_01;  default: pal = 6'b11_11_11;
        endcase
    endfunction

    wire [7:0] f_r = use_u ? u_q : f_q;
    wire       dot = f_r[3'd7 - x_2];
    wire [5:0] rgb = pal(dot ? co_2[3:0] : co_2[7:4]);
    always @(posedge pclk) begin
        {vga_r, vga_g, vga_b} <= vis[1] ? rgb : 6'd0;
        t_idx <= dot ? co_2[3:0] : co_2[7:4];
        t_ink <= dot;
        t_vis <= vis[1];
        vga_hs <= hs_d[1];
        vga_vs <= vs_d[1];
    end

    // Vertical retrace starts at hc = 0, vc = 480. With a pclk of its own: a
    // toggle on pclk, its change seen on clk two flip-flops later (a frame
    // between two)
    reg        vt = 1'b0;
    always @(posedge pclk)
        if (hc == 10'd0 && vc == 10'd480) vt <= ~vt;
    reg  [2:0] vt_s = 3'b000;
    always @(posedge clk) vt_s <= {vt_s[1:0], vt};
    wire       vstart = OWN_PCLK ? (vt_s[2] ^ vt_s[1]) : (hc == 10'd0 && vc == 10'd480);

    // ----------------------------------------------------------- Registers
    reg        vbl;                     // vertical retrace starts
    reg        flag, ie;
    reg [15:0] frames;
    wire       racc = cyc_i & reg_stb;
    wire       wcsr = racc & we_i & sel_i[0] & (adr_i[2:1] == 2'd0);
    wire       ie_n   = wcsr ? dat_i[6] : ie;
    wire       flag_n = vbl | (wcsr ? (flag & dat_i[7]) : flag);

    always @(posedge clk) begin
        scr_ack <= acc;
        reg_ack <= racc;
        vbl     <= !rst && vstart;
        case (adr_i[2:1])
        2'd0:    reg_dat_o <= {8'd0, flag, ie, 5'd0, uch};
        2'd1:    reg_dat_o <= frames;
        2'd2:    reg_dat_o <= {7'd0, uadr};
        default: reg_dat_o <= {8'd0, udat};
        endcase
        if (rst) begin
            flag <= 1'b0; ie <= 1'b0; irq <= 1'b0; frames <= 16'd0;
            uch <= 1'b0; uadr <= 9'd0;
        end else begin
            ie   <= ie_n;
            if (wcsr) uch <= dat_i[0];
            if (racc && adr_i[2:1] == 2'd2 && we_i) begin
                if (sel_i[0]) uadr[7:0] <= dat_i[7:0];
                if (sel_i[1]) uadr[8]   <= dat_i[8];
            end else if (racc && adr_i[2:1] == 2'd3)
                uadr <= uadr + 9'd1;
            flag <= flag_n;
            if (vbl) frames <= frames + 16'd1;
            // Request: on every VBL with IE, or when IE is set with VBL at 1;
            // withdrawn by the ack, by clearing IE or by clearing VBL
            if ((vbl && ie_n) || (ie_n && !ie && flag))  irq <= 1'b1;
            else if (irq_ack || !ie_n || !flag_n)        irq <= 1'b0;
        end
    end

endmodule
