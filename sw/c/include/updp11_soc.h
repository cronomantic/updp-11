/* updp11_soc.h - Registros y vectores del SoC updp11_soc_pdp11
 *
 * GENERADO por tools/socgen.py desde socs/pdp11_classic.toml: no editar a mano.
 * Lo incluye updp11.h; direcciones en octal, como en DEC.
 */
#ifndef UPDP11_SOC_H
#define UPDP11_SOC_H

#include <stdint.h>

#ifndef UPDP11_REG
#define UPDP11_REG(a) (*(volatile uint16_t *)(a))
#endif

#define UPDP11_SOC "updp11_soc_pdp11"
#define UPDP11_CLK_HZ 33333333UL   /* el de la descripción (CLK_HZ por defecto) */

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

#endif
