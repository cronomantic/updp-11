// sf_fix.c - libcc11: float to integers, toward 0 (fp.h); out of range,
// the nearest end (an unsigned one: 0 below)
#define SINGLE
#include "fp.h"

int32_t __fixsfsi(float a) { return (int32_t)fp_to_int(to_rep(a), 32); }
uint32_t __fixunssfsi(float a) { return (uint32_t)fp_to_unsigned(to_rep(a), 32); }
int64_t __fixsfdi(float a) { return fp_to_int(to_rep(a), 64); }
uint64_t __fixunssfdi(float a) { return fp_to_unsigned(to_rep(a), 64); }
