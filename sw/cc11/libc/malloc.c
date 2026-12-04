/* malloc.c - cc11's C library: malloc on sbrk (docs/cc11.md section 5)
 *
 * The heap goes from the end of the program (__end, crtend.s) up, to 512
 * bytes below the stack. Blocks with a header (the next free one, the size in
 * headers); first fit, the free ones joined (as K&R's malloc).
 */
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern char __end[] __asm__("__end");
static char *brk = __end;

/* n more bytes (unsigned: past 32767 too), up to 512 below the stack */
static void *grow(unsigned n)
{
    char here;                                  /* (on the stack: its address is near SP) */
    char *p = brk;
    if ((unsigned long)(unsigned)p + n + 512 > (unsigned)&here) {
        errno = ENOMEM;
        return (void *)-1;
    }
    brk += n;
    return p;
}

void *sbrk(int n)
{
    if (n >= 0)
        return grow((unsigned)n);
    brk += n;
    return brk - n;
}

typedef struct header {
    struct header *next;
    unsigned size;                              /* in headers, this one included */
} Header;

static Header base;
static Header *freep;

void free(void *ap)
{
    if (!ap)
        return;
    Header *bp = (Header *)ap - 1, *p;
    for (p = freep; !(bp > p && bp < p->next); p = p->next)
        if (p >= p->next && (bp > p || bp < p->next))
            break;
    if (bp + bp->size == p->next) {
        bp->size += p->next->size;
        bp->next = p->next->next;
    } else {
        bp->next = p->next;
    }
    if (p + p->size == bp) {
        p->size += bp->size;
        p->next = bp->next;
    } else {
        p->next = bp;
    }
    freep = p;
}

static Header *more(unsigned nu)
{
    if (nu < 64)
        nu = 64;
    if (nu > 0xFFF0 / sizeof(Header))
        return NULL;
    char *cp = grow(nu * sizeof(Header));
    if (cp == (char *)-1)
        return NULL;
    Header *up = (Header *)cp;
    up->size = nu;
    free(up + 1);
    return freep;
}

void *malloc(size_t n)
{
    if (n == 0 || n > 0xFFF0) {
        errno = ENOMEM;
        return NULL;
    }
    unsigned nu = (n + sizeof(Header) - 1) / sizeof(Header) + 1;
    Header *prevp = freep;
    if (!prevp) {
        base.next = freep = prevp = &base;
        base.size = 0;
    }
    for (Header *p = prevp->next;; prevp = p, p = p->next) {
        if (p->size >= nu) {
            if (p->size == nu) {
                prevp->next = p->next;
            } else {
                p->size -= nu;
                p += p->size;
                p->size = nu;
            }
            freep = prevp;
            return p + 1;
        }
        if (p == freep && !(p = more(nu)))
            return NULL;
    }
}

void *calloc(size_t n, size_t size)
{
    unsigned long total = (unsigned long)n * size;
    if (total > 0xFFF0) {
        errno = ENOMEM;
        return NULL;
    }
    void *p = malloc((size_t)total);
    if (p)
        memset(p, 0, (size_t)total);
    return p;
}

void *realloc(void *ap, size_t n)
{
    if (!ap)
        return malloc(n);
    if (!n) {
        free(ap);
        return NULL;
    }
    Header *bp = (Header *)ap - 1;
    size_t have = (bp->size - 1) * sizeof(Header);
    if (have >= n)
        return ap;
    void *p = malloc(n);
    if (p) {
        memcpy(p, ap, have);
        free(ap);
    }
    return p;
}
