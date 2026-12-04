// df_fix.c - libcc11: double to integers, toward 0 (fp.h); out of range,
// the nearest end (an unsigned one: 0 below)
#define DOUBLE
#include "fp.h"

int32_t __fixdfsi(double a) { return (int32_t)fp_to_int(to_rep(a), 32); }
uint32_t __fixunsdfsi(double a) { return (uint32_t)fp_to_unsigned(to_rep(a), 32); }
int64_t __fixdfdi(double a) { return fp_to_int(to_rep(a), 64); }
uint64_t __fixunsdfdi(double a) { return fp_to_unsigned(to_rep(a), 64); }
