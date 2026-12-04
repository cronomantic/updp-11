/* syscalls.c - cc11's C library: what picolibc asks of the system
 * (docs/cc11.md section 5)
 *
 * _exit (libsys's sys_exit, the file left open closed first, as on Unix),
 * sbrk (the heap from the end of the program, __end of crtend.s, up to 512
 * bytes below the stack) and the environment, which this machine has not:
 * getenv finds nothing, setenv and putenv cannot add (picolibc's are left
 * out, sw/cc11/picolibc/NOTICE.md).
 */
#include <errno.h>
#include <libsys.h>
#include <stdlib.h>
#include <unistd.h>

int __file_close(int fd) __attribute__((weak));        /* file.c, if a program has it */

void _exit(int code)
{
    if (__file_close)
        __file_close(3);                                /* (an error if none is open: no matter) */
    sys_exit(code);
    for (;;)
        ;
}

extern char __end[] __asm__("__end");
static char *brk = __end;

/* n more bytes (unsigned: past 32767 too), up to 512 below the stack */
static void *grow(unsigned n)
{
    char here;                                          /* (on the stack: its address is near SP) */
    char *p = brk;
    if ((unsigned long)(unsigned)p + n + 512 > (unsigned)&here) {
        errno = ENOMEM;
        return (void *)-1;
    }
    brk += n;
    return p;
}

void *sbrk(ptrdiff_t n)
{
    if (n >= 0)
        return grow((unsigned)n);
    brk += n;
    return brk - n;
}

char *getenv(const char *name)
{
    (void)name;
    return NULL;
}

int setenv(const char *name, const char *value, int overwrite)
{
    (void)name;
    (void)value;
    (void)overwrite;
    errno = ENOMEM;
    return -1;
}

int unsetenv(const char *name)
{
    (void)name;
    return 0;
}

int putenv(char *string)
{
    (void)string;
    errno = ENOMEM;
    return -1;
}
