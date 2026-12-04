// stddef.h - cc11 (16 bits). As GCC's: with __need_size_t, __need_ptrdiff_t,
// __need_wchar_t, __need_wint_t or __need_NULL defined, only those (the
// libraries' headers ask for them so); without any, the whole header.
#if !defined(__need_size_t) && !defined(__need_ptrdiff_t) && !defined(__need_wchar_t) && \
    !defined(__need_wint_t) && !defined(__need_NULL)
#define __need_size_t
#define __need_ptrdiff_t
#define __need_wchar_t
#define __need_NULL
#ifndef __STDDEF_H
#define __STDDEF_H
typedef long max_align_t;
#define offsetof(type, member) ((size_t)&(((type *)0)->member))
#endif
#endif

#if defined(__need_size_t) && !defined(__SIZE_T_DEFINED)
#define __SIZE_T_DEFINED
typedef __SIZE_TYPE__ size_t;
#endif
#undef __need_size_t

#if defined(__need_ptrdiff_t) && !defined(__PTRDIFF_T_DEFINED)
#define __PTRDIFF_T_DEFINED
typedef __PTRDIFF_TYPE__ ptrdiff_t;
#endif
#undef __need_ptrdiff_t

#if defined(__need_wchar_t) && !defined(__WCHAR_T_DEFINED)
#define __WCHAR_T_DEFINED
typedef __WCHAR_TYPE__ wchar_t;
#endif
#undef __need_wchar_t

#if defined(__need_wint_t) && !defined(__WINT_T_DEFINED)
#define __WINT_T_DEFINED
typedef __WINT_TYPE__ wint_t;
#endif
#undef __need_wint_t

#if defined(__need_NULL)
#undef NULL
#define NULL ((void *)0)
#endif
#undef __need_NULL
