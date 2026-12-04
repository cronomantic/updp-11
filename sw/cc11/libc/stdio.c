/* stdio.c - cc11's C library: the console and FILE (docs/cc11.md section 5)
 *
 * stdin: lines edited on the screen as the BASIC's (libsys's edline), each
 * with its "\n"; stdout and stderr: the screen (p_putc). A FILE is a file
 * descriptor, without a buffer (libsys's stream has its own). printf
 * (sw/c/lib/printf.c) writes through putchar: fprintf points putchar at its
 * FILE for the time of the call. The files (fopen.c, file.c) are only
 * referred to weakly: a program that does not open one does not take them.
 */
#include <errno.h>
#include <fcntl.h>
#include <libsys.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define F_EOF 1
#define F_ERR 2

static FILE f_in = {0, 0}, f_out = {1, 0}, f_err = {2, 0};
FILE *stdin = &f_in, *stdout = &f_out, *stderr = &f_err;

int __con_read(char *buf, size_t n);
int __con_write(const char *buf, size_t n);
ssize_t read(int fd, void *buf, size_t n) __attribute__((weak));
ssize_t write(int fd, const void *buf, size_t n) __attribute__((weak));

/* a FILE's bytes: the console's, or a file's */
static int f_read(FILE *f, void *buf, size_t n)
{
    if (f->fd == 0)
        return __con_read(buf, n);
    if (f->fd < 3 || !read) {
        errno = EBADF;
        return -1;
    }
    return read(f->fd, buf, n);
}

static int f_write(FILE *f, const void *buf, size_t n)
{
    if (f->fd == 1 || f->fd == 2)
        return __con_write(buf, n);
    if (f->fd < 3 || !write) {
        errno = EBADF;
        return -1;
    }
    return write(f->fd, buf, n);
}
static FILE *out = &f_out;                      /* where putchar goes */

/* the console */
static char line[82];
static int line_len, line_pos;

int __con_read(char *buf, size_t n)
{
    if (line_pos >= line_len) {
        int len = p_edline(line);
        if (len < 0)
            return -1;
        p_putc('\n');
        line[len] = '\n';
        line_len = len + 1;
        line_pos = 0;
    }
    size_t k = 0;
    while (k < n && line_pos < line_len) {
        char c = line[line_pos++];
        buf[k++] = c;
        if (c == '\n')
            break;
    }
    return (int)k;
}

int __con_write(const char *buf, size_t n)
{
    for (size_t k = 0; k < n; k++)
        p_putc((unsigned char)buf[k]);
    return (int)n;
}

/* FILE */
int fgetc(FILE *f)
{
    unsigned char c;
    int n = f_read(f, &c, 1);
    if (n == 1)
        return c;
    f->flags |= n < 0 ? F_ERR : F_EOF;
    return EOF;
}

int getc(FILE *f) { return fgetc(f); }
int getchar(void) { return fgetc(stdin); }

char *fgets(char *s, int n, FILE *f)
{
    int k = 0;
    while (k < n - 1) {
        int c = fgetc(f);
        if (c == EOF)
            break;
        s[k++] = (char)c;
        if (c == '\n')
            break;
    }
    if (k == 0)
        return NULL;
    s[k] = 0;
    return s;
}

int fputc(int c, FILE *f)
{
    unsigned char ch = (unsigned char)c;
    if (f_write(f, &ch, 1) != 1) {
        f->flags |= F_ERR;
        return EOF;
    }
    return ch;
}

int putc(int c, FILE *f) { return fputc(c, f); }
int putchar(int c) { return fputc(c, out); }

int fputs(const char *s, FILE *f)
{
    size_t n = strlen(s);
    if ((size_t)f_write(f, s, n) != n) {
        f->flags |= F_ERR;
        return EOF;
    }
    return (int)n;
}

int puts(const char *s)
{
    if (fputs(s, stdout) == EOF || fputc('\n', stdout) == EOF)
        return EOF;
    return 0;
}

size_t fread(void *p, size_t size, size_t n, FILE *f)
{
    if (!size || !n)
        return 0;
    int k = f_read(f, p, size * n);
    if (k < 0) {
        f->flags |= F_ERR;
        return 0;
    }
    if ((size_t)k < size * n)
        f->flags |= F_EOF;
    return (size_t)k / size;
}

size_t fwrite(const void *p, size_t size, size_t n, FILE *f)
{
    if (!size || !n)
        return 0;
    int k = f_write(f, p, size * n);
    if (k < 0) {
        f->flags |= F_ERR;
        return 0;
    }
    return (size_t)k / size;
}

int fflush(FILE *f) { return 0; }               /* (nothing buffered) */
int feof(FILE *f) { return (f->flags & F_EOF) != 0; }
int ferror(FILE *f) { return (f->flags & F_ERR) != 0; }
void clearerr(FILE *f) { f->flags = 0; }

void perror(const char *s)
{
    if (s && *s) {
        fputs(s, stderr);
        fputs(": ", stderr);
    }
    fputs(strerror(errno), stderr);
    fputc('\n', stderr);
}

int vfprintf(FILE *f, const char *fmt, va_list ap)
{
    FILE *old = out;
    out = f;
    int n = vprintf(fmt, ap);
    out = old;
    return n;
}

int fprintf(FILE *f, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = vfprintf(f, fmt, ap);
    va_end(ap);
    return n;
}
