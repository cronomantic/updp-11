/* updp11.h - Periféricos del SoC uPDP-11 (perfil PDP-11) para programas en C
 *
 * Ver docs/programar.md §2 y docs/c.md. Direcciones en octal, como en DEC.
 */
#ifndef UPDP11_H
#define UPDP11_H

#include <stdint.h>

#define UPDP11_REG(a) (*(volatile uint16_t *)(a))

/* Consola DL11 */
#define RCSR UPDP11_REG(0177560)        /* 7 DONE, 6 IE */
#define RBUF UPDP11_REG(0177562)        /* 7-0 carácter; leerlo borra DONE */
#define XCSR UPDP11_REG(0177564)        /* 7 READY, 6 IE */
#define XBUF UPDP11_REG(0177566)        /* escribir envía el carácter */

/* Reloj de línea KW11-L: 50 tics por segundo */
#define LKS UPDP11_REG(0177546)         /* 7 MONITOR (escribir 0 lo borra), 6 IE */

/* Interruptores (al leer) y visualización (al escribir) de la consola */
#define SWR  UPDP11_REG(0177570)
#define DISP UPDP11_REG(0177570)

/* PSW mapeado: prioridad en los bits 7-5, NZVC en 3-0 */
#define PSW UPDP11_REG(0177776)

#define CSR_DONE  0200
#define CSR_READY 0200
#define CSR_IE    0100

/* Vectores */
#define VEC_RX    060
#define VEC_TX    064
#define VEC_CLOCK 0100

/* Pone un vector de interrupción o de trap: manejador y PSW (prioridad 7: 0340) */
static inline void set_vector(uint16_t vec, void (*handler)(void), uint16_t psw)
{
    ((volatile uint16_t *)0)[vec / 2] = (uint16_t)handler;
    ((volatile uint16_t *)0)[vec / 2 + 1] = psw;
}

/* Prioridad de la CPU (0-7) */
static inline void spl(unsigned p)
{
    PSW = (PSW & ~0340) | ((p & 7) << 5);
}

static inline void cpu_wait(void) { __asm__ volatile ("wait"); }
static inline void cpu_halt(void) { __asm__ volatile ("halt"); }

/* Manejadores de interrupción en C. GCC no tiene atributo "interrupt" para el
 * PDP-11: INTERRUPCION(nombre, funcion) crea en ensamblador la entrada "nombre",
 * que guarda R0 y R1 (las funciones de C conservan R2-R5), llama a la función
 * de C "funcion" (void funcion(void); no static, o con __attribute__((used)),
 * porque solo la llama el ensamblador) y vuelve con RTI. Uso:
 *
 *     void tic(void) { ticks++; }
 *     INTERRUPCION(reloj, tic)
 *     ...  set_vector(VEC_CLOCK, reloj, 0340); LKS = CSR_IE; spl(0);
 */
#define INTERRUPCION(nombre, funcion)                                        \
    void nombre(void);                                                       \
    __asm__(".text\n.even\n.globl _" #nombre "\n_" #nombre ":\n"             \
            "mov r0,-(sp)\nmov r1,-(sp)\njsr pc,_" #funcion "\n"             \
            "mov (sp)+,r1\nmov (sp)+,r0\nrti\n");

#endif
