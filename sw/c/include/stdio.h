/* stdio.h - Minimal input and output for the uPDP-11 libc (on the DL11 console) */
#ifndef STDIO_H
#define STDIO_H

#include <stdarg.h>
#include <stddef.h>

#define EOF (-1)

int putchar(int c);                     /* "\n" goes out as CR LF */
int getchar(void);                      /* waits for a character; no echo */
int puts(const char *s);                /* appends "\n" */
int fputs_con(const char *s);           /* without "\n" */
char *gets_s(char *buf, size_t n);      /* line with echo and backspace, no "\n" */

int printf(const char *fmt, ...);
int vprintf(const char *fmt, va_list ap);
int sprintf(char *buf, const char *fmt, ...);
int snprintf(char *buf, size_t n, const char *fmt, ...);
int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap);

#endif
