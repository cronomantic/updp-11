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
#define UPDP11_CLK_HZ 31250000UL   /* el de la descripción (CLK_HZ por defecto) */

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

/* Bits del GPIO */
#define GPIO_CHG       0200                   /* alguna entrada ha cambiado (escribir 0 lo borra) */
#define GPIO_IE        0100                   /* interrupción por cambio */

/* Bits del temporizador */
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

/* Bits del SPI */
#define SPI_CPHA       01                     /* muestrear en el segundo flanco */
#define SPI_CPOL       02                     /* SCK a 1 en reposo */
#define SPI_LSB        04                     /* primero el bit bajo */
#define SPI_IE         0100                   /* interrupción */
#define SPI_DONE       0200                   /* listo */
#define SPI_CS0        0400                   /* CS0 activa */
#define SPI_CS1        01000                  /* CS1 activa */
#define SPI_CS2        02000                  /* CS2 activa */
#define SPI_CS3        04000                  /* CS3 activa */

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
