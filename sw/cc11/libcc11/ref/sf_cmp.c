// sf_cmp.c - libcc11: float comparisons, as libgcc's (fp.h): __eq and __ne
// are 0 when equal; __lt and __le <0, 0 or >0 (1 if unordered); __gt and __ge
// the same (-1 if unordered); __unord not 0 if a NaN is in it
#define SINGLE
#include "fp.h"

int __eqsf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __nesf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __ltsf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __lesf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), 1); }
int __gtsf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), -1); }
int __gesf2(float a, float b) { return fp_cmp(to_rep(a), to_rep(b), -1); }
int __unordsf2(float a, float b) {
  return (to_rep(a) & ABS_MASK) > INF || (to_rep(b) & ABS_MASK) > INF;
}
