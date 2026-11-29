# System clock and VGA pixel clock: PLL output, 25 MHz (33.33 * 24 / 32)
create_clock -period 40.000 -name clk [get_ports {clk}]
