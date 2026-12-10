// stdarg.h - cc11 (docs/cc11.md section 3): every argument is on the stack,
// a word or more each, the first one lowest; va_list walks them.
#ifndef __STDARG_H
#define __STDARG_H

typedef char *va_list;

#define __va_size(ty) ((sizeof(ty) + 1) & ~1)

#define va_start(ap, last) ((ap) = (char *)&(last) + __va_size(last))
#define va_arg(ap, ty) (*(ty *)(((ap) += __va_size(ty)) - __va_size(ty)))
#define va_end(ap) ((void)(ap))
#define va_copy(dest, src) ((dest) = (src))

#define __GNUC_VA_LIST 1
typedef va_list __gnuc_va_list;

#endif
