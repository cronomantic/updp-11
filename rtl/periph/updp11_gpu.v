// updp11_gpu.v - 2D GPU: the bitmap picture from the VRAM, with the text layer
// of updp11_vga over it, and the blitter that draws into the VRAM (updp11_blit)
//
// See docs/gpu.md. The VRAM is the top of the SDRAM (from word address VBASE),
// a two-dimensional space of 2048 x 1024 bytes, one byte a pixel: pixel (x, y)
// is byte y x 2048 + x. The screen shows 320 x 240 of it, each pixel doubled
// both ways in the 640 x 480 of the VGA timing, from (DISPX, DISPY), the
// values those registers had at the last vertical retrace (so the change
// takes effect from the next frame: double buffering and scroll). Each
// byte goes through a palette of 256 colours of 15 bits (5-5-5); the text of
// updp11_vga goes over it, its background colour TCOL being transparent when
// TRN is set.
//
// Registers (16 bytes):
//   +0  CSR    bit 15 BUSY (the blitter works, or has commands waiting), bit 14
//              EMPTY (the command FIFO is empty), bit 7 FDONE: a FENCE command was
//              reached (cleared by writing 0), bit 6 IE: interrupt with FDONE
//              (also if FDONE is already set when IE is)
//   +2  CMD    write: a word to the blitter's command FIFO (1024 words; when it
//              is full, the write waits for room: the bus is held, nothing is
//              lost); read: the words free
//   +4  DCTL   bit 0 BMP: the bitmap shows; bit 1 TXT: the text shows; bit 2 TRN:
//              text cells whose background is TCOL are transparent (the bitmap
//              shows through); bits 7-4 TCOL. After a reset, TXT and TRN (6)
//   +6  DISPX  x of the screen's top left corner in the VRAM (0-2047)
//   +10 DISPY  y (0-1023); both from the next vertical retrace
//   +12 PALIDX palette entry (0-255); goes on by one after each PALDAT access
//   +14 PALDAT the entry: bit 15 unused, red 14-10, green 9-5, blue 4-0 (each
//              becomes 8 bits repeating its top bits: 31 is 255)
//   +16 FENCE  the label of the last FENCE command
// The palette starts as the 16 colours of the text, a 6 x 6 x 6 cube (16-231)
// and 24 greys (232-255).
//
// Fetching: two output lines per bitmap line; while lines 2n and 2n + 1 show
// bitmap line n from one half of the line buffer, line n + 1 is read into the
// other half through the SDRAM controller's video port (81 words, the first
// one holding DISPX: a start that is not a multiple of 4 is fine), asked for
// at the start of line 2n (3200 cycles of 50.4 MHz ahead); line 0 at the start
// of the last line of the frame. The request crosses to clk by a toggle; the
// line number it goes with stays still for two lines.

module updp11_gpu #(
    parameter [20:0] VBASE = 21'h180000     // word address of the VRAM in the SDRAM (6 MB)
) (
    input  wire        clk,
    input  wire        rst,                 // the registers (the bus INIT too)

    // Registers
    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire        we_i,
    input  wire [3:1]  adr_i,
    input  wire [1:0]  sel_i,
    input  wire [15:0] dat_i,
    output reg  [15:0] dat_o,
    output reg         ack_o,
    output wire        err_o,
    output wire        stall_o,
    output reg         irq,
    input  wire        irq_ack,

    // The SDRAM controller's video port (clk)
    output reg         v_req,
    output reg  [20:0] v_addr,
    output wire [9:0]  v_len,
    input  wire        v_busy,
    input  wire [31:0] v_rdata,
    input  wire        v_rvalid,

    // The SDRAM controller's blitter port (clk)
    output wire        b_req,
    output wire        b_we,
    output wire [20:0] b_addr,
    output wire [9:0]  b_len,
    input  wire        b_busy,
    output wire [31:0] b_wdata,
    output wire [3:0]  b_wmask,
    input  wire        b_wnext,
    input  wire [31:0] b_rdata,
    input  wire        b_rvalid,

    // The DMA (DMAIN, DMAOUT): a Wishbone master into the CPU's memory, physical
    // addresses (the SoC puts it before the cache: what it reads and writes is
    // always up to date)
    output wire        dma_cyc,
    output wire        dma_stb,
    output wire        dma_we,
    output wire [22:1] dma_adr,
    output wire [1:0]  dma_sel,
    output wire [15:0] dma_dat_o,
    input  wire [15:0] dma_dat_i,
    input  wire        dma_ack,
    input  wire        dma_err,
    input  wire        dma_stall,

    // The text layer from updp11_vga (pclk)
    input  wire        pclk,
    input  wire [9:0]  pix_x,
    input  wire [9:0]  pix_y,
    input  wire [3:0]  t_idx,
    input  wire        t_ink,
    input  wire        t_vis,
    input  wire        hs_i,
    input  wire        vs_i,

    // The picture (pclk), in step with the VGA's
    output wire [7:0]  r,
    output wire [7:0]  g,
    output wire [7:0]  b,
    output wire        hs,
    output wire        vs
);

    assign err_o = 1'b0, stall_o = 1'b0;
    assign v_len = 10'd81;

    // -------------------------------------------------------------- Registers
    reg  [7:0]  dctl;
    reg  [10:0] dispx, dispx_a;             // as written, and the frame's
    reg  [9:0]  dispy, dispy_a;
    reg  [7:0]  palidx;
    reg         fence_f, ie;
    reg  [15:0] fence_l;

    // The palette: side A the CPU (clk), side B the picture (pclk)
    reg  [15:0] pal [0:255];
    reg  [15:0] pal_a;
    integer     i;
    function [15:0] c555(input [7:0] r8, input [7:0] g8, input [7:0] b8);
        c555 = {1'b0, r8[7:3], g8[7:3], b8[7:3]};
    endfunction
    function [7:0] lvl6(input integer n);   // 0, 51, 102, 153, 204, 255
        lvl6 = n * 51;
    endfunction
    initial begin
        // the text's 16 colours (2 bits a component: 0, 85, 170, 255)
        pal[0]  = c555(0, 0, 0);       pal[1]  = c555(0, 0, 170);
        pal[2]  = c555(0, 170, 0);     pal[3]  = c555(0, 170, 170);
        pal[4]  = c555(170, 0, 0);     pal[5]  = c555(170, 0, 170);
        pal[6]  = c555(170, 85, 0);    pal[7]  = c555(170, 170, 170);
        pal[8]  = c555(85, 85, 85);    pal[9]  = c555(85, 85, 255);
        pal[10] = c555(85, 255, 85);   pal[11] = c555(85, 255, 255);
        pal[12] = c555(255, 85, 85);   pal[13] = c555(255, 85, 255);
        pal[14] = c555(255, 255, 85);  pal[15] = c555(255, 255, 255);
        for (i = 16; i < 232; i = i + 1)
            pal[i] = c555(lvl6((i - 16) / 36), lvl6(((i - 16) / 6) % 6), lvl6((i - 16) % 6));
        for (i = 232; i < 256; i = i + 1)
            pal[i] = c555(8 + (i - 232) * 10, 8 + (i - 232) * 10, 8 + (i - 232) * 10);
    end

    wire acc = cyc_i & stb_i;
    wire wr  = acc & we_i;
    wire pal_acc = acc & (adr_i == 3'd6);
    always @(posedge clk)                   // (the CPU reads what pal_a had: its
        if (pal_acc & we_i)                 // accesses are cycles apart)
            pal[palidx] <= dat_i;
        else
            pal_a <= pal[palidx];

    // The vertical retrace, from the frame-start request below (vt_go with fl_first)
    wire        frame_go;

    // ---- The blitter, and CMD: a write waits while the FIFO is full (the request
    // is kept; the decoder treats this slave as one of variable latency)
    wire [10:0] bl_free;
    wire        bl_empty, bl_busy, bl_show, bl_fence;
    wire [10:0] bl_sx;
    wire [9:0]  bl_sy;
    wire [15:0] bl_fl;
    reg         cmd_p;                      // a CMD write waiting for room
    reg  [15:0] cmd_d;
    wire        cmd_w = wr & (adr_i == 3'd1);
    wire        room  = (bl_free != 11'd0);
    wire        push  = cmd_p ? room : (cmd_w & room);
    updp11_blit #(.VBASE(VBASE)) blit (
        .clk(clk), .rst(rst),
        .push(push), .push_d(cmd_p ? cmd_d : dat_i), .free(bl_free), .empty(bl_empty),
        .busy(bl_busy), .frame_go(frame_go),
        .show(bl_show), .show_x(bl_sx), .show_y(bl_sy), .fence(bl_fence), .fence_l(bl_fl),
        .b_req(b_req), .b_we(b_we), .b_addr(b_addr), .b_len(b_len), .b_busy(b_busy),
        .b_wdata(b_wdata), .b_wmask(b_wmask), .b_wnext(b_wnext), .b_rdata(b_rdata),
        .b_rvalid(b_rvalid),
        .dma_cyc(dma_cyc), .dma_stb(dma_stb), .dma_we(dma_we), .dma_adr(dma_adr),
        .dma_sel(dma_sel), .dma_dat_o(dma_dat_o), .dma_dat_i(dma_dat_i), .dma_ack(dma_ack),
        .dma_err(dma_err), .dma_stall(dma_stall)
    );

    // CSR's flag and the request (as updp11_vga's VBL)
    wire wcsr    = wr & (adr_i == 3'd0) & sel_i[0];
    wire ie_n    = wcsr ? dat_i[6] : ie;
    wire fdone_n = bl_fence | (wcsr ? (fence_f & dat_i[7]) : fence_f);

    always @(posedge clk) begin
        ack_o <= (acc & !(cmd_w & !room)) | (cmd_p & room);
        if (rst)
            cmd_p <= 1'b0;
        else if (cmd_w & !room) begin
            cmd_p <= 1'b1;
            cmd_d <= dat_i;
        end else if (cmd_p & room)
            cmd_p <= 1'b0;
        case (adr_i)
        3'd0:    dat_o <= {bl_busy, bl_empty, 6'd0, fence_f, ie, 6'd0};
        3'd1:    dat_o <= {5'd0, bl_free};
        3'd7:    dat_o <= fence_l;
        3'd2:    dat_o <= {8'd0, dctl};
        3'd3:    dat_o <= {5'd0, dispx};
        3'd4:    dat_o <= {6'd0, dispy};
        3'd5:    dat_o <= {8'd0, palidx};
        3'd6:    dat_o <= pal_a;
        default: dat_o <= 16'd0;
        endcase
        if (rst) begin
            dctl <= 8'h06; dispx <= 11'd0; dispy <= 10'd0; palidx <= 8'd0;
            dispx_a <= 11'd0; dispy_a <= 10'd0;
            fence_f <= 1'b0; ie <= 1'b0; irq <= 1'b0; fence_l <= 16'd0;
        end else begin
            ie      <= ie_n;
            fence_f <= fdone_n;
            if (bl_fence)
                fence_l <= bl_fl;
            if ((bl_fence && ie_n) || (ie_n && !ie && fence_f)) irq <= 1'b1;
            else if (irq_ack || !ie_n || !fdone_n)               irq <= 1'b0;
            if (wr) case (adr_i)
            3'd2: if (sel_i[0]) dctl <= dat_i[7:0];
            3'd3: begin
                    if (sel_i[0]) dispx[7:0]  <= dat_i[7:0];
                    if (sel_i[1]) dispx[10:8] <= dat_i[10:8];
                end
            3'd4: begin
                    if (sel_i[0]) dispy[7:0] <= dat_i[7:0];
                    if (sel_i[1]) dispy[9:8] <= dat_i[9:8];
                end
            3'd5: if (sel_i[0]) palidx <= dat_i[7:0];
            default: ;
            endcase
            if (pal_acc)
                palidx <= palidx + 8'd1;
            if (bl_show) begin              // SHOW: as a write of DISPX and DISPY
                dispx <= bl_sx;
                dispy <= bl_sy;
            end
            if (frame_go) begin
                dispx_a <= dispx;
                dispy_a <= dispy;
            end
        end
    end

    // ------------------------------------------------- Fetching (asked on pclk)
    // At the start of output line 2n (n < 239): bitmap line n + 1; at the start
    // of the frame's last line (524): line 0, and the frame's DISPX and DISPY
    reg        vt = 1'b0;                   // toggle (pclk)
    reg  [7:0] fl_line;                     // the bitmap line to read (still for two lines)
    reg        fl_first;
    always @(posedge pclk)
        if (pix_x == 10'd0 && ((!pix_y[0] && pix_y < 10'd478) || pix_y == 10'd524)) begin
            vt       <= ~vt;
            fl_line  <= (pix_y == 10'd524) ? 8'd0 : pix_y[8:1] + 8'd1;
            fl_first <= (pix_y == 10'd524);
        end
    reg  [2:0] vt_s = 3'b000;
    always @(posedge clk) vt_s <= {vt_s[1:0], vt};
    wire       vt_go = vt_s[2] ^ vt_s[1];
    assign frame_go = vt_go & fl_first;

    reg        f_wait;                      // the request is waiting for the frame's DISP
    reg  [7:0] f_line;
    reg  [6:0] f_k;                         // words in
    always @(posedge clk) begin
        v_req <= 1'b0;
        if (rst) begin
            f_wait <= 1'b0;
        end else begin
            if (vt_go && dctl[0]) begin     // (the line number is still on pclk's side)
                f_wait <= 1'b1;
                f_line <= fl_line;
            end
            // one cycle later (dispx_a, dispy_a taken at frame_go): ask
            if (f_wait && !v_busy) begin
                f_wait <= 1'b0;
                v_req  <= 1'b1;
                v_addr <= VBASE + {((dispy_a + {2'b00, f_line}) & 10'h3FF), 9'd0}
                          + {10'd0, dispx_a[10:2]};
                f_k    <= 7'd0;
            end
            if (v_rvalid)
                f_k <= f_k + 7'd1;
        end
    end

    // The line buffer: two halves of 128 words; written on clk, read on pclk
    reg  [31:0] lb [0:255];
    always @(posedge clk)
        if (v_rvalid)
            lb[{f_line[0], f_k}] <= v_rdata;

    // ---------------------------------------------- The picture (pclk), 3 stages
    // the frame's start byte inside its word, and DCTL, brought to pclk (both
    // still while it matters: they change at the frame's end, or rarely)
    reg  [1:0] off_p, off_s;
    reg  [7:0] dctl_p, dctl_s;
    always @(posedge pclk) begin
        off_s <= dispx_a[1:0]; off_p <= off_s;
        dctl_s <= dctl;        dctl_p <= dctl_s;
    end
    // stage 0 -> 1: the word
    wire [8:0] px = {7'd0, off_p} + pix_x[9:1];             // byte in the line
    reg  [31:0] lw;
    reg  [1:0]  lby;
    always @(posedge pclk) begin
        lw  <= lb[{pix_y[1], px[8:2]}];
        lby <= px[1:0];
    end
    // stage 1 -> 2: the palette; 2 -> 3: in step with the VGA's output
    wire [7:0] pix8 = lw[{lby, 3'b000} +: 8];
    reg  [15:0] pc2, pc3;
    always @(posedge pclk) begin
        pc2 <= pal[pix8];
        pc3 <= pc2;
    end

    // The mix (combinational: the HDMI output registers it, as it did the VGA's)
    function [23:0] cga(input [3:0] c);     // the text's colours, as updp11_vga
        reg [5:0] p;
        begin
            case (c)
            4'd0:  p = 6'b00_00_00;  4'd1:  p = 6'b00_00_10;
            4'd2:  p = 6'b00_10_00;  4'd3:  p = 6'b00_10_10;
            4'd4:  p = 6'b10_00_00;  4'd5:  p = 6'b10_00_10;
            4'd6:  p = 6'b10_01_00;  4'd7:  p = 6'b10_10_10;
            4'd8:  p = 6'b01_01_01;  4'd9:  p = 6'b01_01_11;
            4'd10: p = 6'b01_11_01;  4'd11: p = 6'b01_11_11;
            4'd12: p = 6'b11_01_01;  4'd13: p = 6'b11_01_11;
            4'd14: p = 6'b11_11_01;  default: p = 6'b11_11_11;
            endcase
            cga = {{4{p[5:4]}}, {4{p[3:2]}}, {4{p[1:0]}}};
        end
    endfunction
    wire [23:0] bmp  = {pc3[14:10], pc3[14:12], pc3[9:5], pc3[9:7], pc3[4:0], pc3[4:2]};
    wire        clear = dctl_p[2] && !t_ink && t_idx == dctl_p[7:4];  // transparent text
    wire [23:0] rgb  = !t_vis                    ? 24'd0 :
                       (dctl_p[1] && !clear)     ? cga(t_idx) :
                       dctl_p[0]                 ? bmp : 24'd0;
    assign {r, g, b} = rgb;
    assign hs = hs_i;
    assign vs = vs_i;

endmodule
