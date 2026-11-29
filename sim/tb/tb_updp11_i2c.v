// tb_updp11_i2c.v - I2C master against an EEPROM-like slave (address 50,
// one-byte pointer) modelled separately, on an open-collector bus.
// Multi-byte write, read with restart (repeated START), NACK from an address
// that does not exist, number of STARTs and STOPs, SCL high time, the slave
// stretching the clock (STRETCH) and interrupt.
`timescale 1ns/1ps

module tb_updp11_i2c;
    parameter STRETCH = 0;              // ns the slave holds SCL low after each bit
    parameter DIV     = 3;

    reg clk = 0, rst = 1;
    always #16 clk = ~clk;

    reg         cyc = 0, stb = 0, we = 0;
    reg  [2:1]  adr = 0;
    reg  [1:0]  sel = 0;
    reg  [15:0] dat = 0;
    wire [15:0] q;
    wire        ack, err, stall, irq;
    reg         irq_ack = 0;
    wire        scl_oe, sda_oe;
    reg         s_scl_low = 0, s_sda_low = 0;
    wire        scl = !(scl_oe || s_scl_low);       // pull-up
    wire        sda = !(sda_oe || s_sda_low);

    updp11_i2c dut (
        .clk(clk), .rst(rst),
        .cyc_i(cyc), .stb_i(stb), .we_i(we), .adr_i(adr), .sel_i(sel), .dat_i(dat),
        .dat_o(q), .ack_o(ack), .err_o(err), .stall_o(stall),
        .irq(irq), .irq_ack(irq_ack),
        .scl_i(scl), .scl_oe(scl_oe), .sda_i(sda), .sda_oe(sda_oe)
    );

    integer errors = 0;
    task check(input c, input [255:0] what);
        if (!c) begin errors = errors + 1; $display("ERROR: %0s", what); end
    endtask

    task wr(input [2:1] a, input [1:0] s, input [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 1; adr = a; sel = s; dat = d;
            @(posedge clk) #1; stb = 0; we = 0;
            while (!ack) @(posedge clk) #1;
            cyc = 0;
        end
    endtask

    task rd(input [2:1] a, output [15:0] d);
        begin
            @(posedge clk) #1; cyc = 1; stb = 1; we = 0; adr = a; sel = 2'b11;
            @(posedge clk) #1; stb = 0;
            while (!ack) @(posedge clk) #1;
            d = q; cyc = 0;
        end
    endtask

    localparam [7:0] START = 8'o1, STOP = 8'o2, WRITE = 8'o4, READ = 8'o10, NAK = 8'o20,
                     RXNAK = 8'o40, IE = 8'o100, DONE = 8'o200;

    reg [15:0] csr;
    task cmd(input [7:0] c);
        begin
            wr(0, 2'b01, {8'd0, c});
            rd(0, csr);
            while (!csr[7]) rd(0, csr);
        end
    endtask

    task send(input [7:0] b, input [7:0] c);
        begin
            wr(1, 2'b01, {8'd0, b});
            cmd(WRITE | c);
        end
    endtask

    // ---- Slave: 256-byte EEPROM at address 50 (i2c_eeprom.v)
    wire s_scl_w, s_sda_w;
    i2c_eeprom #(.ADDR(7'h50), .STRETCH(STRETCH)) eep (
        .scl(scl), .sda(sda), .scl_low(s_scl_w), .sda_low(s_sda_w));
    always @* begin s_scl_low = s_scl_w; s_sda_low = s_sda_w; end

    // SCL high: at least two quarter periods
    integer cyc_n = 0, t_hi = 0, short_hi = 0;
    always @(posedge clk) cyc_n <= cyc_n + 1;
    always @(posedge scl) t_hi = cyc_n;
    always @(negedge scl) if (cyc_n - t_hi < 2 * (DIV + 1) && t_hi != 0) short_hi = short_hi + 1;

    integer i, ns0, np0;
    reg [15:0] d;
    reg [7:0]  b;

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk) rst = 0;

        rd(0, d); check(d == {8'd0, DONE}, "CSR after reset");
        rd(2, d); check(d == 16'h00FF, "DIV after reset");
        check(scl && sda, "bus free after reset");
        wr(2, 2'b01, DIV);

        // Write 5 bytes from address 20
        send(8'hA0, START);  check(!(csr & RXNAK), "ACK to the address");
        send(8'h20, 0);      check(!(csr & RXNAK), "ACK to the pointer");
        for (i = 0; i < 5; i = i + 1) begin
            send(8'h31 + i * 8'h11, (i == 4) ? STOP : 8'd0);
            check(!(csr & RXNAK), "ACK to a data byte");
        end
        check(scl && sda, "bus free after STOP");
        for (i = 0; i < 5; i = i + 1)
            check(eep.mem[8'h20 + i] == 8'h31 + i * 8'h11, "data written to the EEPROM");
        check(eep.mem[8'h25] == 8'hEE && eep.mem[8'h1F] == 8'hEE, "only those bytes");

        // Read 5 bytes from 20 (pointer and repeated START)
        for (i = 0; i < 5; i = i + 1) eep.mem[8'h20 + i] = 8'h80 ^ (i * 8'h35);
        ns0 = eep.nstart; np0 = eep.nstop;
        send(8'hA0, START);
        send(8'h20, 0);
        send(8'hA1, START);  check(!(csr & RXNAK), "ACK to the read address");
        for (i = 0; i < 5; i = i + 1) begin
            cmd((i == 4) ? (READ | NAK | STOP) : READ);
            rd(1, d);
            b = 8'h80 ^ (i * 8'h35);
            if (d[7:0] !== b) begin
                errors = errors + 1;
                $display("ERROR: read %h at %h, expected %h", d[7:0], 8'h20 + i, b);
            end
        end
        check(eep.nstart == ns0 + 2 && eep.nstop == np0 + 1, "one START, one restart, one STOP");
        check(scl && sda, "bus free after the read");

        // Address that does not exist: NACK
        send(8'hB0, START | STOP);
        check((csr & RXNAK) != 0, "NACK from a missing address");
        send(8'hA0, START | STOP);
        check(!(csr & RXNAK), "RXNAK updated on every WRITE");

        // DATA is not written with DONE at 0; START alone, and STOP alone
        wr(1, 2'b01, 16'h00A0);
        wr(0, 2'b01, {8'd0, START | WRITE});
        wr(1, 2'b01, 16'h0055);
        rd(0, csr); while (!csr[7]) rd(0, csr);
        rd(1, d); check(d[7:0] == 8'hA0, "DATA not written during a command");
        cmd(STOP);
        check(scl && sda, "STOP alone");

        check(short_hi == 0, "SCL high >= two quarter periods");

        // Interrupt
        wr(0, 2'b01, {8'd0, IE});
        @(posedge clk) #1; check(irq, "IE with DONE at 1 requests");
        @(posedge clk) #1 irq_ack = 1; @(posedge clk) #1 irq_ack = 0;
        @(posedge clk) #1; check(!irq, "ack withdraws the request");
        wr(1, 2'b01, 16'h00A0);
        wr(0, 2'b01, {8'd0, IE | START | WRITE | STOP});
        @(posedge clk) #1; check(!irq, "no request during the command");
        wait (irq);
        check(dut.done, "requests when finished");
        wr(0, 2'b01, 16'd0);
        @(posedge clk) #1; check(!irq, "clearing IE withdraws request");

        check(err == 0 && stall == 0, "err and stall at 0");
        if (errors == 0) $display("PASS: I2C DIV=%0d STRETCH=%0d", DIV, STRETCH);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
