/* stdio.h - Input and output of cc11's C library (docs/cc11.md section 5)
 *
 * The console (stdin: lines edited as the BASIC's, with Enter; stdout and
 * stderr: the screen) and the files of libsys: [SD:|RAM:]NAME, read or
 * written whole, one file open at a time. printf has the conversions of
 * sw/c/lib/printf.c: %d %i %u %o %x %X %c %s %p %%, "l", width, "-", "0".
 */
#ifndef STDIO_H
#define STDIO_H

#include <stdarg.h>
#include <stddef.h>

#define EOF (-1)

typedef struct {
    int fd;                             /* -1: closed */
    int flags;                          /* the end, an error */
} FILE;

extern FILE *stdin, *stdout, *stderr;

FILE *fopen(const char *name, const char *mode);    /* "r", or "w" (a new file) */
int fclose(FILE *f);
int fgetc(FILE *f);
int getc(FILE *f);
int getchar(void);
char *fgets(char *s, int n, FILE *f);
int fputc(int c, FILE *f);
int putc(int c, FILE *f);
int putchar(int c);
int fputs(const char *s, FILE *f);
int puts(const char *s);                /* appends "\n" */
size_t fread(void *p, size_t size, size_t n, FILE *f);
size_t fwrite(const void *p, size_t size, size_t n, FILE *f);
int fflush(FILE *f);
int feof(FILE *f);
int ferror(FILE *f);
void clearerr(FILE *f);
int remove(const char *name);
void perror(const char *s);

int printf(const char *fmt, ...);
int fprintf(FILE *f, const char *fmt, ...);
int sprintf(char *buf, const char *fmt, ...);
int snprintf(char *buf, size_t n, const char *fmt, ...);
int vprintf(const char *fmt, va_list ap);
int vfprintf(FILE *f, const char *fmt, va_list ap);
int vsnprintf(char *buf, size_t n, const char *fmt, va_list ap);

#endif
