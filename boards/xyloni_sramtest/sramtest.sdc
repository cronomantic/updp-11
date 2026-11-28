# Reloj del sistema: salida del PLL, 31,25 MHz (33,33 * 30 / 32)
create_clock -period 32.000 -name clk [get_ports {clk}]
