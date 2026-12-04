/* fcntl.h - open() of cc11's C library (docs/cc11.md section 5)
 *
 * A file of libsys ([SD:|RAM:]NAME) is read from the start, or written anew
 * (O_WRONLY: it replaces the file of that name when it is closed); one at a
 * time. 0, 1 and 2 are the console.
 */
#ifndef FCNTL_H
#define FCNTL_H

#define O_RDONLY 0
#define O_WRONLY 1
#define O_RDWR 2                        /* (not for these files) */
#define O_CREAT 0100
#define O_TRUNC 01000

int open(const char *name, int flags, ...);

#endif
