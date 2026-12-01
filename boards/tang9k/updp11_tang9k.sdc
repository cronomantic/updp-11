// updp11_tang9k.sdc - Clocks of the Tang Nano 9K (boards/tang9k/updp11_tang9k.v)
//
// The 27 MHz oscillator; the rPLL makes 126 MHz (the HDMI serializers) and
// CLKDIV divides it by 5: 25.2 MHz, the system and pixel clock.

create_clock -name clk27 -period 37.037 [get_ports {clk27}]
create_generated_clock -name clk_x5 -source [get_ports {clk27}] -master_clock clk27 -divide_by 3 -multiply_by 14 [get_pins {pll/CLKOUT}]
create_generated_clock -name clk -source [get_pins {pll/CLKOUT}] -master_clock clk_x5 -divide_by 5 [get_pins {div5/CLKOUT}]

// The 48 kHz audio clock of updp11_hdmi_out (a divider of clk): the hdmi module
// passes its samples over with a synchronizer
create_clock -name clk_audio -period 20833.333 [get_pins {hdmi/clk_audio_s1/Q}]
set_clock_groups -asynchronous -group [get_clocks {clk}] -group [get_clocks {clk_audio}]

// The reset of the HDMI serializers (OSER10, asynchronous): released once,
// after the PLL has locked
set_false_path -from [get_pins {rst_s0/Q}] -to [get_pins {hdmi/hdmi_0/serializer/gwSer*/RESET}]

// The PSRAM's (the second rPLL): 63 MHz, and the same 90 degrees later for CK.
// Its controller meets the system through toggles and registers that stay still
// while they cross (updp11_psram): the two sides are not related.
create_generated_clock -name clkp -source [get_ports {clk27}] -master_clock clk27 -divide_by 3 -multiply_by 7 [get_pins {pllp/CLKOUT}]
create_generated_clock -name clkp90 -source [get_ports {clk27}] -master_clock clk27 -divide_by 3 -multiply_by 7 -phase 90 [get_pins {pllp/CLKOUTP}]
set_clock_groups -asynchronous -group [get_clocks {clk clk_x5}] -group [get_clocks {clkp clkp90}]
