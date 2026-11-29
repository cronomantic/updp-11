/ updp11_soc.inc - Registros y vectores del SoC updp11_soc_pdp11 (GNU as)
/
/ GENERADO por tools/socgen.py desde socs/pdp11_clasico.toml: no editar a mano.
/ Uso: .include "updp11_soc.inc". Con 0 delante, en octal.

/ consola DL11 «con» en 177560 (FF70)
RCSR = 0177560                  / 7 DONE, 6 IE
RBUF = 0177562                  / 7-0 carácter; leerlo borra DONE
XCSR = 0177564                  / 7 READY, 6 IE
XBUF = 0177566                  / escribir envía el carácter
VEC_RX = 060                    / vector, BR4
VEC_TX = 064                    / vector, BR4

/ reloj de línea KW11-L «lclk» en 177546 (FF66)
LKS = 0177546                   / 7 MONITOR (escribir 0 lo borra), 6 IE
VEC_CLOCK = 0100                / vector, BR6

/ interruptores / visualización de la consola «swr» en 177570 (FF78)
SWR = 0177570                   / interruptores (al leer)
DISP = 0177570                  / visualización (al escribir)

