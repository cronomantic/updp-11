/* stdio.h - Entrada y salida mínimas de la libc del uPDP-11 (por la consola DL11) */
#ifndef STDIO_H
#define STDIO_H

#include <stdarg.h>
#include <stddef.h>

#define EOF (-1)

int putchar(int c);                     /* "\n" sale como CR LF */
int getchar(void);                      /* espera un carácter; con eco no */
int puts(const char *s);                /* añade "\n" */
int fputs_con(const char *s);           /* sin "\n" */
char *gets_s(char *buf, size_t n);      /* línea con eco y retroceso, sin "\n" */

int printf(const char *fmt, ...);
int vprintf(const char *fmt, va_list ap);
int sprintf(char *buf, const char *fmt, ...);
int snprintf(char *buf, size_t n, const char *fmt, ...);
int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap);

#endif
