/* term.h - Host terminal (raw keys, no echo) and wall clock */
#ifndef UPDP11_TERM_H
#define UPDP11_TERM_H

#include <stdint.h>

int  term_is_tty(void);         /* stdin is an interactive terminal */
void term_raw(int on);          /* raw mode: no echo, no line editing */
int  term_key(void);            /* a key if there is one, or -1 (does not wait) */
uint64_t term_us(void);         /* microseconds since some fixed moment */
void term_sleep_us(uint64_t us);

#endif
