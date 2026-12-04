/* exit.c - cc11's C library: errno, strerror and exit (docs/cc11.md section 5) */
#include <errno.h>
#include <libsys.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int errno;

void __stdio_exit(void) __attribute__((weak));  /* fopen.c, if a program has it */

void exit(int code)
{
    if (__stdio_exit)
        __stdio_exit();
    sys_exit(code);
    for (;;)
        ;
}

void _exit(int code)
{
    sys_exit(code);
    for (;;)
        ;
}

char *strerror(int e)
{
    switch (e) {
    case 0: return "no error";
    case ENOMEM: return "out of memory";
    case EINVAL: return "illegal quantity";
    case EFBIG: return "file too long";
    case ENODEV: return "not available";
    case ENAMETOOLONG: return "bad file name";
    case EFAULT: return "bus error";
    case EIO: return "device error";
    case ENOSPC: return "disk full";
    case ENOEXEC: return "bad file";
    case ENOENT: return "file not found";
    case EMFILE: return "another file is open";
    case EBADF: return "not an open file";
    case EDOM: return "out of the domain";
    case ERANGE: return "out of range";
    case ESPIPE: return "no seek";
    }
    return "unknown error";
}
