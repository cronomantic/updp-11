#define ASSERT(x, y) assert(x, y, #y)

void assert(int expected, int actual, char *code);
int printf(char *fmt, ...);
int sprintf(char *buf, char *fmt, ...);
int vsprintf(char *buf, char *fmt, void *ap);
int strcmp(char *p, char *q);
int strncmp(char *p, char *q, unsigned n);   // (cc11: size_t is 16 bits)
int memcmp(char *p, char *q, unsigned n);
void exit(int n);
int vsprintf();
unsigned strlen(char *s);
void *memcpy(void *dest, void *src, unsigned n);
void *memset(void *s, int c, unsigned n);
