/* stdlib.h - Utilities of cc11's C library (docs/cc11.md section 5) */
#ifndef STDLIB_H
#define STDLIB_H

#include <stddef.h>

#define RAND_MAX 077777
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1

void exit(int code) __attribute__((noreturn));      /* the files closed, back to libsys */
void abort(void) __attribute__((noreturn));         /* exit(-1) */
int abs(int x);
long labs(long x);
int atoi(const char *s);
long atol(const char *s);
long strtol(const char *s, char **end, int base);
unsigned long strtoul(const char *s, char **end, int base);
int rand(void);
void srand(unsigned seed);

void *malloc(size_t n);                 /* between the end of the program and the stack */
void *calloc(size_t n, size_t size);
void *realloc(void *p, size_t n);
void free(void *p);

#endif
