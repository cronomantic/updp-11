/* stdlib.h - Utilidades de la libc del uPDP-11 */
#ifndef STDLIB_H
#define STDLIB_H

#include <stddef.h>

#define RAND_MAX 077777

void exit(int code) __attribute__((noreturn));      /* R0 = code y HALT */
void abort(void) __attribute__((noreturn));          /* R0 = 177777 y HALT */
int abs(int x);
long labs(long x);
int atoi(const char *s);
long atol(const char *s);
long strtol(const char *s, char **end, int base);
unsigned long strtoul(const char *s, char **end, int base);
int rand(void);
void srand(unsigned seed);

#endif
