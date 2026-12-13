/* file.c - cc11's C library: the system layer on libsys's files
 * (docs/cc11.md section 5)
 *
 * libsys has one stream (stcore): one file open at a time, read from its
 * start or written anew, as the BASIC's LOAD and SAVE (sw/basic/storage.s).
 * 0, 1 and 2 are the console (console.c, which hands the others here); 3 is the
 * file. _exit closes it (syscalls.c): a file left open is kept, as on Unix.
 */
#include <errno.h>
#include <fcntl.h>
#include <libsys.h>
#include <unistd.h>

#define FD_FILE 3

static int mode;                                /* 0 closed, 1 reading, 2 writing */
static unsigned sum;                            /* the header's (reading) */
static unsigned long pos;                       /* the bytes read or written */
static unsigned long len;                       /* the file's (reading) */

int open(const char *name, int flags, ...)
{
    if (mode) {
        errno = EMFILE;
        return -1;
    }
    if ((flags & O_ACCMODE) == O_RDWR || (flags & O_APPEND)) {
        errno = EINVAL;
        return -1;
    }
    if (st_name(name) < 0 || st_ready() < 0)
        return -1;
    if ((flags & O_ACCMODE) == O_RDONLY) {
        errno = 0;
        int slot = st_find();
        if (slot < 0) {
            if (!errno)
                errno = ENOENT;
            return -1;
        }
        st_slot = slot;
        st_setlen();                            /* (st_len, st_lenh: 32 bits) */
        len = st_len | (unsigned long)st_lenh << 16;
        sum = hdbuf[22] | hdbuf[23] << 8;
        if (st_ropen() < 0)
            return -1;
        mode = 1;
    } else {
        if (st_create() < 0)                    /* (st_slot: the same name's, or a free one) */
            return -1;
        st_wtype = 1;                           /* data */
        st_aux1 = 0;
        st_aux2 = 0;
        if (st_wopen() < 0)
            return -1;
        mode = 2;
    }
    pos = 0;
    return FD_FILE;
}

ssize_t __file_read(int fd, void *buf, size_t n)
{
    if (fd != FD_FILE || mode != 1) {
        errno = EBADF;
        return -1;
    }
    unsigned char *p = buf;
    size_t k = 0;
    while (k < n) {
        errno = 0;
        int c = st_getc();
        if (c < 0) {
            if (errno) {
                mode = 0;
                return -1;
            }
            break;                              /* the end */
        }
        p[k++] = (unsigned char)c;
    }
    pos += k;
    return (ssize_t)k;
}

ssize_t __file_write(int fd, const void *buf, size_t n)
{
    if (fd != FD_FILE || mode != 2) {
        errno = EBADF;
        return -1;
    }
    const unsigned char *p = buf;
    for (size_t k = 0; k < n; k++)
        if (st_putc(p[k]) < 0) {
            mode = 0;                           /* (left unwritten: no header) */
            return -1;
        }
    pos += n;
    return (ssize_t)n;
}

int __file_close(int fd)
{
    if (fd != FD_FILE || !mode) {
        errno = EBADF;
        return -1;
    }
    int m = mode;
    mode = 0;
    if (m == 2)
        return st_wclose() < 0 ? -1 : 0;
    if (st_rclose() < 0)
        return -1;
    if (pos == len && st_sum != sum) {          /* read whole, and the sum is wrong */
        errno = ENOEXEC;
        return -1;
    }
    return 0;
}

off_t __file_lseek(int fd, off_t off, int whence)
{
    if (fd == FD_FILE && mode && whence == SEEK_CUR && off == 0)
        return pos;
    errno = ESPIPE;
    return -1;
}

int unlink(const char *name)
{
    if (mode) {
        errno = EMFILE;
        return -1;
    }
    if (st_name(name) < 0 || st_ready() < 0)
        return -1;
    errno = 0;
    int slot = st_find();
    if (slot < 0) {
        if (!errno)
            errno = ENOENT;
        return -1;
    }
    return st_kill(slot) < 0 ? -1 : 0;
}
