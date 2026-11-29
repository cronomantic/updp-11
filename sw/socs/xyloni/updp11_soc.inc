/ updp11_soc.inc - Registros y vectores del SoC updp11_soc_xyloni (GNU as)
/
/ GENERADO por tools/socgen.py desde socs/xyloni.toml: no editar a mano.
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

/ GPIO «gpio0» en 176000 (FC00)
GPIO0_CSR = 0176000             / 7 CHG, 6 IE
GPIO0_DIR = 0176002             / 1 = salida
GPIO0_OUT = 0176004             / salidas
GPIO0_IN = 0176006              / pines (solo lectura)
VEC_GPIO0 = 0300                / vector, BR4

/ temporizador «tim0» en 176010 (FC08)
TIM0_CSR = 0176010              / 0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF
TIM0_CSB = 0176012              / recarga
TIM0_CTR = 0176014              / cuenta (solo lectura)
VEC_TIM0 = 0304                 / vector, BR6

/ SPI «spi0» en 176020 (FC10)
SPI0_CSR = 0176020              / 0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS
SPI0_DATA = 0176022             / escribir envía; leer da lo recibido
SPI0_DIV = 0176024              / SCK = reloj / (2 (DIV + 1))
VEC_SPI0 = 0310                 / vector, BR4

/ pantalla de texto VGA «vga» en 176030 (FC18)
VGA_CSR = 0176030               / 7 VBL (escribir 0 lo borra), 6 IE, 0 UCH
VGA_FRM = 0176032               / cuadros desde el reset (solo lectura)
VGA_UADR = 0176034              / caracteres de usuario: (código - C0) x 8 + fila; avanza con UDAT
VGA_UDAT = 0176036              / fila de UADR (8 bits)
VGA_PANT = 0160000              / pantalla: fila x 40 + columna; byte bajo carácter, alto color
VEC_VGA = 0314                  / vector, BR4

/ teclado PS/2 «teclado» en 176040 (FC20)
TECLADO_CSR = 0176040           / 7 DONE (leer BUF lo borra), 6 IE
TECLADO_BUF = 0176042           / 7-0 byte del teclado; 15 ERROR, 14 OVERRUN, 13 FRAMING
VEC_TECLADO = 0320              / vector, BR4

/ sonido «sonido» en 176050 (FC28)
SONIDO_FRQ = 0176050            / nota: f = reloj / (16 x (FRQ + 1))
SONIDO_VOL = 0176052            / volumen: 0 (silencio) a 15

/ Bits y valores: GPIO
GPIO_CHG = 0200                 / alguna entrada ha cambiado (escribir 0 lo borra)
GPIO_IE = 0100                  / interrupción por cambio

/ Bits y valores: temporizador
TIM_RUN = 01                    / contando
TIM_REP = 02                    / repetir
TIM_PS1 = 00                    / prescaler 1
TIM_PS8 = 04                    / prescaler 8
TIM_PS64 = 010                  / prescaler 64
TIM_PS1024 = 014                / prescaler 1024
TIM_OUT = 040                   / nivel de la salida de onda
TIM_IE = 0100                   / interrupción
TIM_DONE = 0200                 / fin de cuenta (escribir 0 lo borra)
TIM_OVF = 0100000               / fin de cuenta con DONE a 1

/ Bits y valores: SPI
SPI_CPHA = 01                   / muestrear en el segundo flanco
SPI_CPOL = 02                   / SCK a 1 en reposo
SPI_LSB = 04                    / primero el bit bajo
SPI_IE = 0100                   / interrupción
SPI_DONE = 0200                 / listo
SPI_CS0 = 0400                  / CS0 activa
SPI_CS1 = 01000                 / CS1 activa
SPI_CS2 = 02000                 / CS2 activa
SPI_CS3 = 04000                 / CS3 activa

/ Bits y valores: pantalla de texto VGA
VGA_VBL = 0200                  / empezó el retrazo vertical (60 por segundo)
VGA_IE = 0100                   / interrupción en cada retrazo
VGA_UCH = 01                    / códigos C0-FF de los caracteres de usuario
VGA_USUARIO = 0300              / primer código de los caracteres de usuario
VGA_COLUMNAS = 050              / caracteres por fila
VGA_FILAS = 036                 / filas
COLOR_NEGRO = 00                / color 0
COLOR_AZUL = 01                 / color 1
COLOR_VERDE = 02                / color 2
COLOR_CIAN = 03                 / color 3
COLOR_ROJO = 04                 / color 4
COLOR_MAGENTA = 05              / color 5
COLOR_MARRON = 06               / color 6
COLOR_GRIS_CLARO = 07           / color 7
COLOR_GRIS_OSCURO = 010         / color 8
COLOR_AZUL_CLARO = 011          / color 9
COLOR_VERDE_CLARO = 012         / color 10
COLOR_CIAN_CLARO = 013          / color 11
COLOR_ROJO_CLARO = 014          / color 12
COLOR_MAGENTA_CLARO = 015       / color 13
COLOR_AMARILLO = 016            / color 14
COLOR_BLANCO = 017              / color 15

/ Bits y valores: teclado PS/2
PS2_DONE = 0200                 / hay un byte en BUF
PS2_IE = 0100                   / interrupción
PS2_ERROR = 0100000             / OVERRUN o FRAMING
PS2_OVERRUN = 040000            / se perdió el byte anterior
PS2_FRAMING = 020000            / trama mal (inicio, paridad o parada)

/ registros de mapeo en 172340 (F4E0) y 177572 (FF7A)
KISAR0 = 0172340                / página 0 (000000): marco de 8 KB en los bits 11-7
KISAR1 = 0172342                / página 1 (020000): marco de 8 KB en los bits 11-7
KISAR2 = 0172344                / página 2 (040000): marco de 8 KB en los bits 11-7
KISAR3 = 0172346                / página 3 (060000): marco de 8 KB en los bits 11-7
KISAR4 = 0172350                / página 4 (100000): marco de 8 KB en los bits 11-7
KISAR5 = 0172352                / página 5 (120000): marco de 8 KB en los bits 11-7
KISAR6 = 0172354                / página 6 (140000): marco de 8 KB en los bits 11-7
KISAR7 = 0172356                / página 7 (160000): marco de 8 KB en los bits 11-7
SR0 = 0177572                   / bit 0: habilitar el mapeo

/ Bits y valores del mapeo
MAP_EN = 01                     / SR0: mapeo habilitado
MAP_IO = 07600                  / KISAR de la página de E/S (760000)

