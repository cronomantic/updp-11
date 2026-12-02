// updp11_tang20k.sdc - Clocks of the Tang Nano 20K (boards/tang20k/updp11_tang20k.v)
//
// The 27 MHz oscillator; the rPLL makes 252 MHz and 126 MHz (CLKOUTD, the
// HDMI serializers); two CLKDIV divide them by 5: clk, 50.4 MHz, the system
// clock (the SDRAM's too: its CLK is clk inverted), and pclk, 25.2 MHz, the
// pixel clock. The two are separate domains: what crosses between them goes
// through synchronizers (updp11_vga, the board's sound and pixel reset).

create_clock -name clk27 -period 37.037 [get_ports {clk27}]
create_generated_clock -name clk_x2 -source [get_ports {clk27}] -master_clock clk27 -divide_by 3 -multiply_by 28 [get_pins {pll/CLKOUT}]
create_generated_clock -name clk_x5 -source [get_ports {clk27}] -master_clock clk27 -divide_by 3 -multiply_by 14 [get_pins {pll/CLKOUTD}]
create_generated_clock -name clk -source [get_pins {pll/CLKOUT}] -master_clock clk_x2 -divide_by 5 [get_pins {div5/CLKOUT}]
create_generated_clock -name pclk -source [get_pins {pll/CLKOUTD}] -master_clock clk_x5 -divide_by 5 [get_pins {div5p/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {clk clk_x2}] -group [get_clocks {pclk clk_x5}]

// The reset of the HDMI serializers (OSER10, asynchronous): released once,
// after the PLL has locked
set_false_path -from [get_pins {prst_s_1_s1/Q}] -to [get_pins {hdmi/ser*/RESET}]
