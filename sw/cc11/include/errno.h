/* errno.h - Error codes of cc11's C library (docs/cc11.md section 5)
 *
 * Those of libsys are its own codes (libsys.mac, docs/libsys.md section 1):
 * a libsys entry that fails sets errno to its code as it is.
 */
#ifndef ERRNO_H
#define ERRNO_H

extern int errno;

#define ENOMEM 2                /* ER_MEM: no room */
#define EINVAL 7                /* ER_VALUE: an argument out of range */
#define EFBIG 13                /* ER_LONG: a file over 65024 bytes */
#define ENODEV 15               /* ER_UNAVAIL: the machine lacks what it needs */
#define ENAMETOOLONG 16         /* ER_NAME: a bad file name */
#define EFAULT 17               /* ER_BUS: an odd address */
#define EIO 20                  /* ER_DEVICE: no card, or it does not answer */
#define ENOSPC 21               /* ER_FULL: no free slot or block */
#define ENOEXEC 22              /* ER_BADFILE: a bad sum, or not an executable */
#define ENOENT 30               /* no such file */
#define EMFILE 31               /* another file is open */
#define EBADF 32                /* not an open file, or not for that */
#define EDOM 33
#define ERANGE 34
#define ESPIPE 35               /* lseek: the files are read and written whole */

#endif
