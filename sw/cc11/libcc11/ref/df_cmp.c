// df_cmp.c - libcc11: double comparisons, as libgcc's (fp.h): __eq and __ne
// are 0 when equal; __lt and __le <0, 0 or >0 (1 if unordered); __gt and __ge
// the same (-1 if unordered); __unord not 0 if a NaN is in it
#define DOUBLE
#include "fp.h"

int __eqdf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __nedf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __ltdf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __ledf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __gtdf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), -1); }
int __gedf2(double a, double b) { return fp_cmp(to_rep(a), to_rep(b), -1); }
int __unorddf2(double a, double b) {
  return (to_rep(a) & ABS_MASK) > INF || (to_rep(b) & ABS_MASK) > INF;
}
