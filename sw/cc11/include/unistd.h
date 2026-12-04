/* unistd.h - The system layer of cc11's C library (docs/cc11.md section 5) */
#ifndef UNISTD_H
#define UNISTD_H

#include <stddef.h>

typedef int ssize_t;
typedef long off_t;

#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2

ssize_t read(int fd, void *buf, size_t n);
ssize_t write(int fd, const void *buf, size_t n);
int close(int fd);
off_t lseek(int fd, off_t off, int whence);     /* only where it is: SEEK_CUR 0 */
int unlink(const char *name);
void *sbrk(int n);
void _exit(int code) __attribute__((noreturn));

#endif
