/* fopen.c - cc11's C library: FILE on libsys's files (docs/cc11.md section 5)
 *
 * One file open at a time (file.c): one FILE for it.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static FILE f_file = {-1, 0};

FILE *fopen(const char *name, const char *mode)
{
    int flags;
    if (mode[0] == 'r' && mode[1] != '+')
        flags = O_RDONLY;
    else if (mode[0] == 'w' && mode[1] != '+')
        flags = O_WRONLY | O_CREAT | O_TRUNC;
    else {
        errno = EINVAL;                         /* (no "a", no "+") */
        return NULL;
    }
    int fd = open(name, flags);
    if (fd < 0)
        return NULL;
    f_file.fd = fd;
    f_file.flags = 0;
    return &f_file;
}

int fclose(FILE *f)
{
    int fd = f->fd;
    if (f == &f_file)
        f->fd = -1;
    return close(fd) < 0 ? EOF : 0;
}

int remove(const char *name) { return unlink(name); }

/* (exit: the file closed, so that a file written is there) */
void __stdio_exit(void)
{
    if (f_file.fd >= 0)
        fclose(&f_file);
}
