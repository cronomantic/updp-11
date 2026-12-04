/* console.c - cc11's C library: the console and the file descriptors
 * (docs/cc11.md section 5)
 *
 * picolibc's stdio (posix-console) reads and writes through these. 0, 1 and
 * 2 are the console: 0 lines edited on the screen as the BASIC's (libsys's
 * edline), each with its "\n"; 1 and 2 the screen (p_putc). Another
 * descriptor is libsys's file (file.c), only referred to weakly here: a
 * program that does not open one does not take it.
 */
#include <errno.h>
#include <libsys.h>
#include <unistd.h>

ssize_t __file_read(int fd, void *buf, size_t n) __attribute__((weak));
ssize_t __file_write(int fd, const void *buf, size_t n) __attribute__((weak));
int __file_close(int fd) __attribute__((weak));
off_t __file_lseek(int fd, off_t off, int whence) __attribute__((weak));

static char line[82];
static int line_len, line_pos;

ssize_t read(int fd, void *buf, size_t n)
{
    if (fd == 0) {
        if (line_pos >= line_len) {
            int len = p_edline(line);
            if (len < 0)
                return -1;
            p_putc('\n');
            line[len] = '\n';
            line_len = len + 1;
            line_pos = 0;
        }
        char *p = buf;
        size_t k = 0;
        while (k < n && line_pos < line_len) {
            char c = line[line_pos++];
            p[k++] = c;
            if (c == '\n')
                break;
        }
        return (ssize_t)k;
    }
    if (fd > 2 && __file_read)
        return __file_read(fd, buf, n);
    errno = EBADF;
    return -1;
}

ssize_t write(int fd, const void *buf, size_t n)
{
    if (fd == 1 || fd == 2) {
        const unsigned char *p = buf;
        for (size_t k = 0; k < n; k++)
            p_putc(p[k]);
        return (ssize_t)n;
    }
    if (fd > 2 && __file_write)
        return __file_write(fd, buf, n);
    errno = EBADF;
    return -1;
}

int close(int fd)
{
    if (fd >= 0 && fd <= 2)
        return 0;
    if (__file_close)
        return __file_close(fd);
    errno = EBADF;
    return -1;
}

off_t lseek(int fd, off_t off, int whence)
{
    if (fd > 2 && __file_lseek)
        return __file_lseek(fd, off, whence);
    errno = fd >= 0 && fd <= 2 ? ESPIPE : EBADF;
    return -1;
}

int isatty(int fd)
{
    if (fd >= 0 && fd <= 2)
        return 1;
    errno = ENOTTY;
    return 0;
}
