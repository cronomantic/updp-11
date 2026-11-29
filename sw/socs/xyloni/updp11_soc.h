/* updp11_soc.h - Registros y vectores del SoC updp11_soc_xyloni
 *
 * GENERADO por tools/socgen.py desde socs/xyloni.toml: no editar a mano.
 * Lo incluye updp11.h; direcciones en octal, como en DEC.
 */
#ifndef UPDP11_SOC_H
#define UPDP11_SOC_H

#include <stdint.h>

#ifndef UPDP11_REG
#define UPDP11_REG(a) (*(volatile uint16_t *)(a))
#endif

#define UPDP11_SOC "updp11_soc_xyloni"
#define UPDP11_CLK_HZ 25000000UL   /* el de la descripción (CLK_HZ por defecto) */

/* consola DL11 «con» en 177560 (FF70) */
#define RCSR           UPDP11_REG(0177560)    /* 7 DONE, 6 IE */
#define RBUF           UPDP11_REG(0177562)    /* 7-0 carácter; leerlo borra DONE */
#define XCSR           UPDP11_REG(0177564)    /* 7 READY, 6 IE */
#define XBUF           UPDP11_REG(0177566)    /* escribir envía el carácter */
#define VEC_RX         060                    /* vector, BR4 */
#define VEC_TX         064                    /* vector, BR4 */

/* reloj de línea KW11-L «lclk» en 177546 (FF66) */
#define LKS            UPDP11_REG(0177546)    /* 7 MONITOR (escribir 0 lo borra), 6 IE */
#define VEC_CLOCK      0100                   /* vector, BR6 */

/* interruptores / visualización de la consola «swr» en 177570 (FF78) */
#define SWR            UPDP11_REG(0177570)    /* interruptores (al leer) */
#define DISP           UPDP11_REG(0177570)    /* visualización (al escribir) */

/* GPIO «gpio0» en 176000 (FC00) */
#define GPIO0_CSR      UPDP11_REG(0176000)    /* 7 CHG, 6 IE */
#define GPIO0_DIR      UPDP11_REG(0176002)    /* 1 = salida */
#define GPIO0_OUT      UPDP11_REG(0176004)    /* salidas */
#define GPIO0_IN       UPDP11_REG(0176006)    /* pines (solo lectura) */
#define VEC_GPIO0      0300                   /* vector, BR4 */

/* temporizador «tim0» en 176010 (FC08) */
#define TIM0_CSR       UPDP11_REG(0176010)    /* 0 RUN, 1 REP, 3-2 prescaler, 5 OUT, 6 IE, 7 DONE, 15 OVF */
#define TIM0_CSB       UPDP11_REG(0176012)    /* recarga */
#define TIM0_CTR       UPDP11_REG(0176014)    /* cuenta (solo lectura) */
#define VEC_TIM0       0304                   /* vector, BR6 */

/* SPI «spi0» en 176020 (FC10) */
#define SPI0_CSR       UPDP11_REG(0176020)    /* 0 CPHA, 1 CPOL, 2 LSB, 6 IE, 7 DONE, 11-8 CS */
#define SPI0_DATA      UPDP11_REG(0176022)    /* escribir envía; leer da lo recibido */
#define SPI0_DIV       UPDP11_REG(0176024)    /* SCK = reloj / (2 (DIV + 1)) */
#define VEC_SPI0       0310                   /* vector, BR4 */

/* pantalla de texto VGA «vga» en 176030 (FC18) */
#define VGA_CSR        UPDP11_REG(0176030)    /* 7 VBL (escribir 0 lo borra), 6 IE, 0 UCH */
#define VGA_FRM        UPDP11_REG(0176032)    /* cuadros desde el reset (solo lectura) */
#define VGA_UADR       UPDP11_REG(0176034)    /* caracteres de usuario: (código - C0) x 8 + fila; avanza con UDAT */
#define VGA_UDAT       UPDP11_REG(0176036)    /* fila de UADR (8 bits) */
#define VGA_PANT       UPDP11_REG(0160000)    /* pantalla: fila x 40 + columna; byte bajo carácter, alto color */
#define VEC_VGA        0314                   /* vector, BR4 */

/* teclado PS/2 «teclado» en 176040 (FC20) */
#define TECLADO_CSR    UPDP11_REG(0176040)    /* 7 DONE (leer BUF lo borra), 6 IE */
#define TECLADO_BUF    UPDP11_REG(0176042)    /* 7-0 byte del teclado; 15 ERROR, 14 OVERRUN, 13 FRAMING */
#define VEC_TECLADO    0320                   /* vector, BR4 */

/* sonido «sonido» en 176050 (FC28) */
#define SONIDO_FRQ     UPDP11_REG(0176050)    /* nota: f = reloj / (16 x (FRQ + 1)) */
#define SONIDO_VOL     UPDP11_REG(0176052)    /* volumen: 0 (silencio) a 15 */

/* Bits y valores: GPIO */
#define GPIO_CHG       0200                   /* alguna entrada ha cambiado (escribir 0 lo borra) */
#define GPIO_IE        0100                   /* interrupción por cambio */

/* Bits y valores: temporizador */
#define TIM_RUN        01                     /* contando */
#define TIM_REP        02                     /* repetir */
#define TIM_PS1        0                      /* prescaler 1 */
#define TIM_PS8        04                     /* prescaler 8 */
#define TIM_PS64       010                    /* prescaler 64 */
#define TIM_PS1024     014                    /* prescaler 1024 */
#define TIM_OUT        040                    /* nivel de la salida de onda */
#define TIM_IE         0100                   /* interrupción */
#define TIM_DONE       0200                   /* fin de cuenta (escribir 0 lo borra) */
#define TIM_OVF        0100000                /* fin de cuenta con DONE a 1 */

/* Bits y valores: SPI */
#define SPI_CPHA       01                     /* muestrear en el segundo flanco */
#define SPI_CPOL       02                     /* SCK a 1 en reposo */
#define SPI_LSB        04                     /* primero el bit bajo */
#define SPI_IE         0100                   /* interrupción */
#define SPI_DONE       0200                   /* listo */
#define SPI_CS0        0400                   /* CS0 activa */
#define SPI_CS1        01000                  /* CS1 activa */
#define SPI_CS2        02000                  /* CS2 activa */
#define SPI_CS3        04000                  /* CS3 activa */

/* Bits y valores: pantalla de texto VGA */
#define VGA_VBL        0200                   /* empezó el retrazo vertical (60 por segundo) */
#define VGA_IE         0100                   /* interrupción en cada retrazo */
#define VGA_UCH        01                     /* códigos C0-FF de los caracteres de usuario */
#define VGA_USUARIO    0300                   /* primer código de los caracteres de usuario */
#define VGA_COLUMNAS   050                    /* caracteres por fila */
#define VGA_FILAS      036                    /* filas */
#define COLOR_NEGRO    0                      /* color 0 */
#define COLOR_AZUL     01                     /* color 1 */
#define COLOR_VERDE    02                     /* color 2 */
#define COLOR_CIAN     03                     /* color 3 */
#define COLOR_ROJO     04                     /* color 4 */
#define COLOR_MAGENTA  05                     /* color 5 */
#define COLOR_MARRON   06                     /* color 6 */
#define COLOR_GRIS_CLARO 07                     /* color 7 */
#define COLOR_GRIS_OSCURO 010                    /* color 8 */
#define COLOR_AZUL_CLARO 011                    /* color 9 */
#define COLOR_VERDE_CLARO 012                    /* color 10 */
#define COLOR_CIAN_CLARO 013                    /* color 11 */
#define COLOR_ROJO_CLARO 014                    /* color 12 */
#define COLOR_MAGENTA_CLARO 015                    /* color 13 */
#define COLOR_AMARILLO 016                    /* color 14 */
#define COLOR_BLANCO   017                    /* color 15 */

/* Bits y valores: teclado PS/2 */
#define PS2_DONE       0200                   /* hay un byte en BUF */
#define PS2_IE         0100                   /* interrupción */
#define PS2_ERROR      0100000                /* OVERRUN o FRAMING */
#define PS2_OVERRUN    040000                 /* se perdió el byte anterior */
#define PS2_FRAMING    020000                 /* trama mal (inicio, paridad o parada) */

/* registros de mapeo en 172340 (F4E0) y 177572 (FF7A) */
#define KISAR0         UPDP11_REG(0172340)    /* página 0 (000000): marco de 8 KB en los bits 11-7 */
#define KISAR1         UPDP11_REG(0172342)    /* página 1 (020000): marco de 8 KB en los bits 11-7 */
#define KISAR2         UPDP11_REG(0172344)    /* página 2 (040000): marco de 8 KB en los bits 11-7 */
#define KISAR3         UPDP11_REG(0172346)    /* página 3 (060000): marco de 8 KB en los bits 11-7 */
#define KISAR4         UPDP11_REG(0172350)    /* página 4 (100000): marco de 8 KB en los bits 11-7 */
#define KISAR5         UPDP11_REG(0172352)    /* página 5 (120000): marco de 8 KB en los bits 11-7 */
#define KISAR6         UPDP11_REG(0172354)    /* página 6 (140000): marco de 8 KB en los bits 11-7 */
#define KISAR7         UPDP11_REG(0172356)    /* página 7 (160000): marco de 8 KB en los bits 11-7 */
#define SR0            UPDP11_REG(0177572)    /* bit 0: habilitar el mapeo */

/* Bits y valores del mapeo */
#define MAP_EN         01                     /* SR0: mapeo habilitado */
#define MAP_IO         07600                  /* KISAR de la página de E/S (760000) */

#endif
