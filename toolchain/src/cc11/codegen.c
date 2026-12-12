// codegen.c - The code generator for the PDP-11 (docs/cc11.md section 4).
//
// Written for cc11 in place of chibicc's x86-64 one, keeping its shape (a
// stack machine: gen_expr leaves a value in registers, gen_addr an address
// in R0; the intermediate values go on the stack) and the names of its
// functions. The output is as11 assembler (object mode: .text, .data, .bss,
// .globl).
//
// A value in registers: a char, short, int or pointer in R0 (a char extended
// to the word); a long in R0:R1, a long long in R0-R3 (the highest word in
// R0, as in memory); a structure or an array by its address in R0. On the
// stack, a value has the order of memory (the highest word lowest).
// A float is in R0:R1 and a double in R0-R3, as their bits (IEEE 754, the
// high word first); their arithmetic and conversions call libcc11's routines
// (sw/cc11/libcc11/fp.s, libgcc's names, with this convention). alloca and
// the variable-length arrays (calls of alloca, parse.c) take SP down: such a
// function always has a frame, and its epilogue takes SP from R5.
//
// The calling convention (docs/cc11.md section 3): arguments on the stack,
// the last pushed first (each a word or more); the caller removes them. The
// result in R0, R0:R1 or R0-R3; a structure through a hidden pointer, pushed
// after the arguments (so it is the first one), its address back in R0. R0
// and R1 are free, R2-R5 kept (but R2 and R3 by a function returning a long
// long, which has its result there). A function that needs R2-R4 (a long, a
// long long, a routine of libcc11) saves them below its locals. The frame:
//
//      (args)    4(r5) up (6(r5) up with a hidden pointer at 4(r5))
//      return    2(r5)
//      old r5    0(r5)
//      locals    below r5, then R2, R3, R4 if saved
//
// A C name x is the symbol _x; the labels of the generator are "L.cN",
// those of the parser "L.N".
#include "chibicc.h"

static FILE *output_file;
static int depth;
static bool sp_params;               // the parameters from SP: no frame
static Obj *current_fn;
static int ret_label;
static bool wide;                   // the function needs R2-R4
static bool ret_deep;               // a return with words on the stack
static bool alloca_used;            // alloca or a VLA: SP moved, a frame needed
static bool own_alloca;             // the function calls alloca itself (not for a VLA)

static void gen_expr(Node *node);
static void gen_stmt(Node *node);
static void set_bool(char *br);
static void println(char *fmt, ...);

// The routines of libcc11 this file calls: their .globl at its end
static char *used_lib[128];
static int nused_lib;

static void use_lib(char *name) {
  int i = 0;
  while (i < nused_lib && strcmp(used_lib[i], name))
    i++;
  if (i == nused_lib && nused_lib < 128)
    used_lib[nused_lib++] = name;
}

static void call_lib(char *name) {
  use_lib(name);
  println("\tjsr\tpc,%s", name);
}

__attribute__((format(printf, 1, 2)))
static void println(char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vfprintf(output_file, fmt, ap);
  va_end(ap);
  fprintf(output_file, "\n");
}

static int count(void) {
  static int i = 1;
  return i++;
}

// Round up `n` to the nearest multiple of `align`. For instance,
// align_to(5, 8) returns 8 and align_to(11, 8) returns 16.
int align_to(int n, int align) {
  return (n + align - 1) / align * align;
}

// A 16-bit value as a decimal number for as11 (a "." after it)
static char *num(int64_t v) {
  return format("%d.", (int)(int16_t)v);
}

// The symbol of a global name: _x (a byte past ASCII, of a UTF-8 name, as
// $ and two hexadecimal digits: as11's symbols are ASCII). The names of the
// parser, L.N (string literals, labels), stay as they are.
static char *sym(char *name) {
  if (!strncmp(name, "L.", 2))
    return name;
  if (name[0] == '\1')                  // ([GNU] an assembler name)
    return name + 1;
  char *buf = calloc(1, strlen(name) * 3 + 2), *p = buf;
  *p++ = '_';
  for (unsigned char *s = (unsigned char *)name; *s; s++)
    p += *s < 0x80 ? sprintf(p, "%c", *s) : sprintf(p, "$%02x", *s);
  return buf;
}

static bool is_aggregate(Type *ty) {
  return ty->kind == TY_STRUCT || ty->kind == TY_UNION;
}

// The words of a value in registers (and on the stack): 1, 2 or 4 (an
// integer by its size; a pointer, an array, a function or a structure: its
// address, a word)
static int words(Type *ty, Token *tok) {
  if (!is_integer(ty) && !is_flonum(ty))
    return 1;
  return ty->size == 8 ? 4 : ty->size == 4 ? 2 : 1;
}

// "sf" for a float, "df" for a double (and a long double, the same)
static char *fp_suffix(Type *ty) {
  return ty->kind == TY_FLOAT ? "sf" : "df";
}

static void push_word(void) {
  println("\tmov\tr0,-(sp)");
  depth++;
}

static void pop(char *reg) {
  println("\tmov\t(sp)+,%s", reg);
  depth--;
}

// The value of R0... (n words) on the stack, as in memory
static void push_words(int n) {
  if (n == 4) {
    wide = true;
    println("\tmov\tr3,-(sp)");
    println("\tmov\tr2,-(sp)");
  }
  if (n >= 2)
    println("\tmov\tr1,-(sp)");
  println("\tmov\tr0,-(sp)");
  depth += n;
}

static void push(Type *ty, Token *tok) {
  push_words(words(ty, tok));
}

// The bits of a constant (a float or a double as IEEE 754)
static uint64_t const_bits(Node *node) {
  uint64_t v = node->val;
  if (node->ty->kind == TY_FLOAT) {
    float f = node->fval;
    uint32_t u;
    memcpy(&u, &f, 4);
    v = u;
  } else if (is_flonum(node->ty)) {
    double d = node->fval;
    memcpy(&v, &d, 8);
  }
  return v;
}

// A constant (a number, and casts of it) as a number of the cast's type, or
// NULL if the node is not one
static Node *fold_const(Node *node) {
  if (node->kind == ND_NUM)
    return node;
  if (node->kind != ND_CAST)
    return NULL;
  Node *x = fold_const(node->lhs);
  Type *t = node->ty;
  if (!x || !(is_integer(t) || is_flonum(t) || t->kind == TY_PTR) ||
      !(is_integer(x->ty) || is_flonum(x->ty) || x->ty->kind == TY_PTR))
    return NULL;
  Node *n = calloc(1, sizeof(Node));
  *n = *x;
  n->ty = t;
  n->tok = node->tok;
  if (is_flonum(t)) {
    long double v = is_flonum(x->ty) ? x->fval
                    : x->ty->is_unsigned ? (long double)(uint64_t)x->val : (long double)x->val;
    n->fval = t->kind == TY_FLOAT ? (float)v : (double)v;
    return n;
  }
  int64_t v = is_flonum(x->ty) ? (int64_t)x->fval : x->val;
  if (t->kind == TY_BOOL)
    v = v != 0;
  else if (t->size < 8) {                   // (to its width, its sign extended)
    uint64_t m = ((uint64_t)1 << (t->size * 8)) - 1;
    v &= m;
    if (!t->is_unsigned && t->kind != TY_PTR && ((uint64_t)v >> (t->size * 8 - 1)) & 1)
      v |= ~m;
  }
  n->val = v;
  return n;
}

// A constant on the stack, as in memory
static void push_const(Node *node) {
  int n = words(node->ty, node->tok);
  uint64_t v = const_bits(node);
  for (int i = n - 1; i >= 0; i--) {
    int16_t w = (int16_t)(v >> (16 * (n - 1 - i)));
    if (w == 0)
      println("\tclr\t-(sp)");
    else
      println("\tmov\t#%s,-(sp)", num(w));
  }
  depth += n;
}

// Remove n words from the stack
static void drop(int n) {
  if (n == 1)
    println("\ttst\t(sp)+");
  else if (n == 2)
    println("\tcmp\t(sp)+,(sp)+");
  else if (n)
    println("\tadd\t#%s,sp", num(2 * n));
  depth -= n;
}

// R0 = R5 + offset
static void frame_addr(int offset) {
  println("\tmov\tr5,r0");
  if (offset)
    println("\tadd\t#%s,r0", num(offset));
}

// Copy `size` bytes from (R0) to (R1), with R0 kept: words when both may be
// even (align 2 and an even size), else bytes
static void copy_mem(Type *ty) {
  int size = ty->size;
  if (size == 0)
    return;
  bool w = ty->align >= 2 && size % 2 == 0;
  int n = w ? size / 2 : size;
  char *insn = w ? "mov" : "movb";
  if (n <= 4) {
    for (int i = 0; i < n; i++)
      println("\t%s\t(r0)+,(r1)+", insn);
  } else {
    int c = count();
    println("\tmov\t#%s,-(sp)", num(n));
    println("L.c%d:", c);
    println("\t%s\t(r0)+,(r1)+", insn);
    println("\tdec\t(sp)");
    println("\tjne\tL.c%d", c);
    println("\ttst\t(sp)+");
  }
  println("\tsub\t#%s,r0", num(size));
}

// ---- The optimizer, stage 1 (docs/cc11.md section 4): the PDP-11's operands.
// Without -O0, a value that needs no code (a constant, a variable, what a
// pointer variable points to) is an operand of the instruction that uses it,
// conditions jump with CMP/TST, and memory is changed in place (INC, ADD,
// BIS...).

static void gen_cond(Node *node, bool t, char *label);
static void gen_void(Node *node);
static void gen_addr(Node *node);
static void load(Type *ty, Token *tok);
static void cmp_zero(Type *ty, Token *tok);
static char *auto_op(Node *n);
static bool is_long(Type *ty);
static bool lop(Node *n, char **hi, char **lo);
static bool is_zero_op(char *o);

// A word: an integer of two bytes or a pointer; a byte: an integer of one
static bool is_word(Type *ty) {
  return (is_integer(ty) && ty->size == 2) || ty->kind == TY_PTR;
}

static bool is_byte(Type *ty) {
  return is_integer(ty) && ty->size == 1;
}

// v as a value of type ty (its width, its sign; a bool 0 or 1)
static int64_t wrap(Type *ty, int64_t v) {
  if (ty->kind == TY_BOOL)
    return v != 0;
  bool u = ty->is_unsigned || ty->kind == TY_PTR;
  switch (ty->size) {
  case 1: return u ? (int64_t)(uint8_t)v : (int64_t)(int8_t)v;
  case 2: return u ? (int64_t)(uint16_t)v : (int64_t)(int16_t)v;
  case 4: return u ? (int64_t)(uint32_t)v : (int64_t)(int32_t)v;
  }
  return v;
}

// The value of a constant integer expression (numbers, casts, arithmetic),
// as the machine computes it; false if it is not one
static bool cfold(Node *n, int64_t *v) {
  if (!opt_optimize || !n->ty || !(is_integer(n->ty) || n->ty->kind == TY_PTR))
    return false;
  int64_t a, b;
  bool ua;
  switch (n->kind) {
  case ND_NUM:
    *v = n->val;
    break;
  case ND_CAST:
    if (!cfold(n->lhs, &a))
      return false;
    *v = a;
    break;
  case ND_NEG:
  case ND_BITNOT:
  case ND_NOT:
    if (!cfold(n->lhs, &a))
      return false;
    *v = n->kind == ND_NEG ? -a : n->kind == ND_BITNOT ? ~a : !a;
    break;
  case ND_ADD: case ND_SUB: case ND_MUL: case ND_DIV: case ND_MOD:
  case ND_BITAND: case ND_BITOR: case ND_BITXOR: case ND_SHL: case ND_SHR:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE:
    if (!cfold(n->lhs, &a) || !cfold(n->rhs, &b))
      return false;
    ua = n->lhs->ty->is_unsigned || n->lhs->ty->kind == TY_PTR;
    switch (n->kind) {
    case ND_ADD: *v = a + b; break;
    case ND_SUB: *v = a - b; break;
    case ND_MUL: *v = (int64_t)((uint64_t)a * (uint64_t)b); break;
    case ND_DIV:
    case ND_MOD:
      if (b == 0 || (b == -1 && a == INT64_MIN))
        return false;
      if (n->ty->is_unsigned)
        *v = n->kind == ND_DIV ? (int64_t)((uint64_t)a / (uint64_t)b) : (int64_t)((uint64_t)a % (uint64_t)b);
      else
        *v = n->kind == ND_DIV ? a / b : a % b;
      break;
    case ND_BITAND: *v = a & b; break;
    case ND_BITOR: *v = a | b; break;
    case ND_BITXOR: *v = a ^ b; break;
    case ND_SHL:
    case ND_SHR:
      if (b < 0 || b > 63)
        return false;
      *v = n->kind == ND_SHL ? (int64_t)((uint64_t)a << b)
           : ua ? (int64_t)((uint64_t)a >> b) : a >> b;
      break;
    case ND_EQ: *v = a == b; break;
    case ND_NE: *v = a != b; break;
    case ND_LT: *v = ua ? (uint64_t)a < (uint64_t)b : a < b; break;
    default: *v = ua ? (uint64_t)a <= (uint64_t)b : a <= b; break;
    }
    break;
  default:
    return false;
  }
  *v = wrap(n->ty, *v);
  return true;
}

// A memory operand: base "r0", "r5" (or another register) or a symbol, and an offset
static char *at(char *base, int off) {
  if ((base[0] == 'r' && isdigit((unsigned char)base[1]) && !base[2]) || !strcmp(base, "sp"))
    return off ? format("%s(%s)", num(off), base) : format("(%s)", base);
  return off ? format("%s+%s", base, num(off)) : base;
}

// A pointer plus or minus a constant (p + k, p - k): the bytes added, as a
// word (the parser casts the constant to the pointer's type: the usual
// conversions)
static bool ptr_const(Node *e, int64_t *k) {
  if (!((e->kind == ND_ADD || e->kind == ND_SUB) && e->ty && e->ty->kind == TY_PTR && e->rhs->ty &&
        (is_integer(e->rhs->ty) || e->rhs->ty->kind == TY_PTR) && cfold(e->rhs, k)))
    return false;
  *k = (int16_t)(e->kind == ND_SUB ? -*k : *k);
  return true;
}

// An lvalue without code as a base and offset: a variable or a member of
// one (a local from R5, a global from its symbol)
static bool mem_base(Node *n, char **base, int *off) {
  if (!opt_optimize)
    return false;
  switch (n->kind) {
  case ND_VAR:
    if (n->var->ty->kind == TY_VLA || n->var->reg)
      return false;
    if (n->var->is_local && sp_params) {
      // (no frame: a parameter from SP, past what the code has pushed)
      *base = "sp";
      *off = n->var->offset - 2 + 2 * depth;
      return true;
    }
    *base = n->var->is_local ? "r5" : sym(n->var->name);
    *off = n->var->is_local ? n->var->offset : 0;
    return true;
  case ND_MEMBER:
    if (!mem_base(n->lhs, base, off))
      return false;
    *off += n->member->offset;
    return true;
  case ND_DEREF: {
    // what a pointer in a register points to, maybe plus a constant: k(rN)
    Node *e = n->lhs;
    int64_t k = 0;
    if (ptr_const(e, &k))
      e = e->lhs;
    if (e->kind == ND_CAST && is_word(e->ty) && is_word(e->lhs->ty))
      e = e->lhs;
    if (e->kind == ND_VAR && e->var->reg && k >= -32768 && k <= 32767) {
      *base = e->var->reg;
      *off = (int)k;
      return true;
    }
    // an element of an array without code, at a constant index: a[2] is
    // -4(r5) or _a+4, a[1][2], s.a[2] too (the array decays to its address)
    Node *a = n->lhs;
    int64_t ka = 0;
    if (ptr_const(a, &ka))
      a = a->lhs;
    while (a->kind == ND_CAST && a->ty->kind == TY_PTR)
      a = a->lhs;
    if (a->ty && a->ty->kind == TY_ARRAY && mem_base(a, base, off)) {
      *off += (int)ka;
      return true;
    }
    return false;
  }
  }
  return false;
}

// The operand of a scalar lvalue that needs no code (not a bitfield): a
// variable or a member of one, or what a pointer variable points to (@)
static char *lv_op(Node *n) {
  char *base;
  int off;
  if (!opt_optimize || (n->kind == ND_MEMBER && n->member->is_bitfield))
    return NULL;
  if (n->kind == ND_VAR && n->var->reg)
    return n->var->reg;
  if (mem_base(n, &base, &off))
    return at(base, off);
  if (n->kind == ND_DEREF && n->lhs->kind == ND_VAR && n->lhs->var->ty->kind == TY_PTR &&
      mem_base(n->lhs, &base, &off))
    return format("@%s", at(base, off));
  return NULL;
}

// The operand of a word value that needs no code: #constant, #address of
// a global (an array, a function, &x), or a word lvalue (lv_op); or NULL
static char *val_op(Node *n) {
  int64_t v;
  char *base;
  int off;
  if (!opt_optimize)
    return NULL;
  if (n->kind == ND_VAR && !n->var->is_local &&
      (n->ty->kind == TY_ARRAY || n->ty->kind == TY_FUNC))
    return format("#%s", sym(n->var->name));
  if (!is_word(n->ty))
    return NULL;
  if (cfold(n, &v))
    return format("#%s", num(v));
  switch (n->kind) {
  case ND_VAR:
  case ND_MEMBER:
  case ND_DEREF:
    return lv_op(n);
  case ND_CAST:
    return is_word(n->lhs->ty) || n->lhs->ty->kind == TY_ARRAY || n->lhs->ty->kind == TY_FUNC
           ? val_op(n->lhs) : NULL;
  case ND_ADDR:
    if (mem_base(n->lhs, &base, &off) && base[0] != 'r' && strcmp(base, "sp"))
      return format("#%s", at(base, off));
    return NULL;
  }
  return NULL;
}

// mov src,r0 (clr r0 for #0)
static void load_op(char *src) {
  if (!strcmp(src, "#0."))
    println("\tclr\tr0");
  else
    println("\tmov\t%s,r0", src);
}

// The address of an lvalue as R0 plus the offset returned, maybe plus a
// symbol (*sym, not NULL: a global array indexed, _a(r0)), both of which
// go into the instruction that uses it: 4(r0), _a+4(r0)

// R0 = a + b, two words (the indices of an array of arrays)
static void gen_sum(Node *a, Node *b) {
  char *o = val_op(b);
  if (o) {
    gen_expr(a);
    println("\tadd\t%s,r0", o);
  } else if ((o = val_op(a))) {
    gen_expr(b);
    println("\tadd\t%s,r0", o);
  } else {
    gen_expr(b);
    push_word();
    gen_expr(a);
    println("\tadd\t(sp)+,r0");
    depth--;
  }
}

// The symbol of a global's address (#_a, #_x+4.), or NULL
static char *sym_of(Node *n) {
  char *o = val_op(n);
  if (o && o[0] == '#' && (o[1] == '_' || isalpha((unsigned char)o[1])))
    return o + 1;
  return NULL;
}

// (*sym: each call its own; the index computed may take another address,
// a[b[i]] or p[i][j] with p an array of pointers, in a call of its own)
static int addr_off_any(Node *n, char **sym) {
  if (opt_optimize) {
    int64_t k;
    char *sy;
    switch (n->kind) {
    case ND_MEMBER:
      return addr_off_any(n->lhs, sym) + n->member->offset;
    case ND_DEREF: {
      Node *e = n->lhs;
      if (ptr_const(e, &k)) {
        gen_expr(e->lhs);
        return (int)k;
      }
      if (e->kind == ND_ADD && e->ty->kind == TY_PTR) {
        // a global array and an index: _a(r0)
        if ((sy = sym_of(e->lhs))) {
          gen_expr(e->rhs);
          *sym = sy;
          return 0;
        }
        // an array of arrays and two indices: _a(r0), r0 their sum
        // (a[i][j]: the row a[i] is an array, its address the pointer added)
        Node *l = e->lhs;
        while (l->kind == ND_CAST && l->ty->kind == TY_PTR &&
               (l->lhs->ty->kind == TY_PTR || l->lhs->ty->kind == TY_ARRAY))
          l = l->lhs;
        if (l->kind == ND_DEREF && l->ty->kind == TY_ARRAY)
          l = l->lhs;
        if (l->kind == ND_ADD && l->ty && l->ty->kind == TY_PTR && (sy = sym_of(l->lhs))) {
          gen_sum(l->rhs, e->rhs);
          *sym = sy;
          return 0;
        }
      }
      gen_expr(e);
      return 0;
    }
    }
  }
  gen_addr(n);
  return 0;
}

// The operand at R0 + off (+ sym)
static char *at_sym(char *sym, int off) {
  if (!sym)
    return at("r0", off);
  if (!off)
    return format("%s(r0)", sym);
  return format("%s%s%s(r0)", sym, off < 0 ? "-" : "+", num(off < 0 ? -off : off));
}

// The operand of an lvalue at a computed address: its address into R0
static char *addr_op(Node *n) {
  char *sym = NULL;
  int off = addr_off_any(n, &sym);
  return at_sym(sym, off);
}

// The address in R0 (the symbol, if any, added) and the offset
static int addr_off(Node *n) {
  char *sym = NULL;
  int off = addr_off_any(n, &sym);
  if (sym)
    println("\tadd\t#%s,r0", sym);
  return off;
}

// Load a value of type ty from base + off (R0 is loaded last: it may be the base)
static void load_at(Type *ty, char *base, int off) {
  switch (ty->kind) {
  case TY_ARRAY: case TY_STRUCT: case TY_UNION: case TY_FUNC: case TY_VLA:
    if ((base[0] != 'r' || base[2]) && strcmp(base, "sp"))
      println("\tmov\t#%s,r0", at(base, off));
    else {
      if (strcmp(base, "r0"))
        println("\tmov\t%s,r0", base);
      if (off)
        println("\tadd\t#%s,r0", num(off));
    }
    return;
  }
  switch (words(ty, NULL)) {
  case 4:
    wide = true;
    println("\tmov\t%s,r3", at(base, off + 6));
    println("\tmov\t%s,r2", at(base, off + 4));
    // fallthrough
  case 2:
    println("\tmov\t%s,r1", at(base, off + 2));
    println("\tmov\t%s,r0", at(base, off));
    return;
  }
  if (ty->size == 1) {
    char *o = at(base, off);
    bool uns = ty->is_unsigned || ty->kind == TY_BOOL;
    if (uns && opt_optimize && !strstr(o, "r0")) {
      println("\tclr\tr0");                 // (a word less than MOVB and BIC)
      println("\tbisb\t%s,r0", o);
      return;
    }
    println("\tmovb\t%s,r0", o);
    if (uns)
      println("\tbic\t#177400,r0");
  } else {
    println("\tmov\t%s,r0", at(base, off));
  }
}

// Store R0... (of type ty) at the operand dst (a word or a byte) or at
// base + off (wider)
static void store_at(Type *ty, char *base, int off) {
  switch (words(ty, NULL)) {
  case 4:
    println("\tmov\tr3,%s", at(base, off + 6));
    println("\tmov\tr2,%s", at(base, off + 4));
    // fallthrough
  case 2:
    println("\tmov\tr1,%s", at(base, off + 2));
    println("\tmov\tr0,%s", at(base, off));
    return;
  }
  println("\tmov%s\tr0,%s", ty->size == 1 ? "b" : "", at(base, off));
}

// The same lvalue (to change it in place): the same variable, member, or
// what the same pointer variable points to
static Node *strip_casts(Node *n) {
  while (n->kind == ND_CAST && (is_word(n->ty) || is_byte(n->ty)) &&
         (is_word(n->lhs->ty) || is_byte(n->lhs->ty)))
    n = n->lhs;
  return n;
}

static bool same_lv(Node *a, Node *b) {
  if (a == b)
    return true;
  if (a->kind != b->kind)
    return false;
  switch (a->kind) {
  case ND_VAR:
    return a->var == b->var;
  case ND_MEMBER:
    return a->member == b->member && same_lv(a->lhs, b->lhs);
  case ND_DEREF:
    return a->lhs->kind == ND_VAR && b->lhs->kind == ND_VAR && a->lhs->var == b->lhs->var;
  }
  return false;
}

// A word or a byte lvalue at a computed address (through a pointer that is
// not a variable in a register, a member of one): its address is computed
// into R0 and its operand k(r0) is the instruction's (R0 must not be needed
// by the other operand: those of val_op and lv_op never use it)
// (through the casts that keep the bits: a word to a word, a byte to a byte)
static Node *same_bits(Node *n) {
  while (n->kind == ND_CAST && n->ty->kind != TY_BOOL && n->lhs->ty->kind != TY_BOOL &&
         ((is_word(n->ty) && is_word(n->lhs->ty)) || (is_byte(n->ty) && is_byte(n->lhs->ty))))
    n = n->lhs;
  return n;
}

static bool at_r0(Node *n) {
  n = same_bits(n);
  return opt_optimize && n->ty && (is_word(n->ty) || is_byte(n->ty)) &&
         (n->kind == ND_DEREF || (n->kind == ND_MEMBER && !n->member->is_bitfield));
}

static char *r0_op(Node *n) {
  return addr_op(same_bits(n));
}

// The source operand of a word: val_op, or k(r0) (its address computed), or
// R0 with the value computed
static char *word_src(Node *n) {
  char *s = val_op(n);
  if (s)
    return s;
  if (is_word(n->ty) && is_word(same_bits(n)->ty) && (s = auto_op(same_bits(n))))
    return s;                               // (*p++: (rN)+, once)
  if (is_word(n->ty) && at_r0(n))
    return r0_op(n);
  gen_expr(n);
  return "r0";
}

// `x = x op y` changing x in place at the operand d (a word or a byte lvalue
// without code): INC, DEC, ADD, SUB, BIS, BIC, XOR. False if it is not such a form.
static bool gen_rmw(Node *node, char *d) {
  Node *lhs = node->lhs;
  bool byte = is_byte(lhs->ty);
  Node *r = node->rhs;
  if (r->kind == ND_CAST)
    r = r->lhs;
  int64_t sk;
  // x = -x, x = ~x: NEG, COM; x = x << 1 or 2, x = x >> 1 or 2: ASL, ASR
  // (unsigned: CLC and ROR, once). A byte's bits come from its own sign:
  // the promoted value is extended from it.
  if ((r->kind == ND_NEG || r->kind == ND_BITNOT || r->kind == ND_SHL || r->kind == ND_SHR) &&
      (is_word(r->ty) || is_byte(r->ty)) && lhs->ty->kind != TY_BOOL) {
    Node *x = strip_casts(r->lhs);
    if (!same_lv(x, lhs) || (!byte && !is_word(x->ty)))
      return false;
    char *bb = byte ? "b" : "";
    if (r->kind == ND_NEG || r->kind == ND_BITNOT) {
      println("\t%s%s\t%s", r->kind == ND_NEG ? "neg" : "com", bb, d);
      return true;
    }
    if (!cfold(r->rhs, &sk) || sk < 1 || sk > 2)
      return false;
    bool uns = byte ? (x->ty->is_unsigned) : (r->lhs->ty->is_unsigned || r->lhs->ty->kind == TY_PTR);
    if (r->kind == ND_SHR && uns) {
      if (sk != 1)
        return false;
      println("\tclc");
      println("\tror%s\t%s", bb, d);
      return true;
    }
    for (int i = 0; i < sk; i++)
      println("\t%s%s\t%s", r->kind == ND_SHL ? "asl" : "asr", bb, d);
    return true;
  }
  if (!(r->kind == ND_ADD || r->kind == ND_SUB || r->kind == ND_BITOR || r->kind == ND_BITAND ||
        r->kind == ND_BITXOR) || !(is_word(r->ty) || is_byte(r->ty)) || !same_lv(strip_casts(r->lhs), lhs))
    return false;
  if (!byte && !is_word(strip_casts(r->lhs)->ty))
    return false;
  int64_t k;
  bool c = cfold(r->rhs, &k);
  char *b = byte ? "b" : "";
  switch (r->kind) {
  case ND_ADD:
  case ND_SUB:
    if (c) {
      k = (int16_t)(r->kind == ND_SUB ? -k : k);
      if (k == 1 || k == -1)
        println("\t%s%s\t%s", k == 1 ? "inc" : "dec", b, d);
      else if (k && !byte)
        println("\tadd\t#%s,%s", num(k), d);
      else if (k)
        return false;                   // (no ADDB)
      return true;
    }
    if (byte)
      return false;
    println("\t%s\t%s,%s", r->kind == ND_ADD ? "add" : "sub", word_src(r->rhs), d);
    return true;
  case ND_BITOR:
    if (c) {
      if (k)
        println("\tbis%s\t#%s,%s", b, num(k), d);
      return true;
    }
    if (byte)
      return false;
    println("\tbis\t%s,%s", word_src(r->rhs), d);
    return true;
  case ND_BITAND:
    if (c) {
      if (~k & (byte ? 0xFF : 0xFFFF))
        println("\tbic%s\t#%s,%s", b, num(~k), d);
      return true;
    }
    if (byte)
      return false;
    gen_expr(r->rhs);
    println("\tcom\tr0");
    println("\tbic\tr0,%s", d);
    return true;
  default:                              // ND_BITXOR: from a register
    if (byte)
      return false;
    {
      char *s = val_op(r->rhs);
      if (s)
        load_op(s);
      else
        gen_expr(r->rhs);
    }
    println("\txor\tr0,%s", d);
    return true;
  }
}

// ---- Longs with operands (stage 5): a long that needs no code is the two
// operands of the instructions that use it, and R2-R4 stay free for the
// locals of the function.

static bool is_long(Type *ty) {
  return is_integer(ty) && ty->size == 4;
}

static bool is_zero_op(char *o) {
  return !strcmp(o, "#0.");
}

// mov src,dst (clr dst for #0)
static void mov_word(char *src, char *dst) {
  if (is_zero_op(src))
    println("\tclr\t%s", dst);
  else
    println("\tmov\t%s,%s", src, dst);
}

// The operands of the high and the low word of a long value that needs no
// code: a constant, a variable or a member of one (what a pointer in a
// register points to), or an unsigned word made a long
static bool lop(Node *n, char **hi, char **lo) {
  int64_t v;
  char *base;
  int off;
  if (!opt_optimize || !n->ty || !is_long(n->ty))
    return false;
  while (n->kind == ND_CAST && n->lhs->ty && is_long(n->lhs->ty))
    n = n->lhs;                           // (the usual conversions: long to long)
  if (cfold(n, &v)) {
    *hi = format("#%s", num((int16_t)(v >> 16)));
    *lo = format("#%s", num((int16_t)v));
    return true;
  }
  switch (n->kind) {
  case ND_VAR:
  case ND_MEMBER:
  case ND_DEREF:
    if (n->kind == ND_MEMBER && n->member->is_bitfield)
      return false;
    if (!mem_base(n, &base, &off))
      return false;
    *hi = at(base, off);
    *lo = at(base, off + 2);
    return true;
  case ND_CAST: {
    Type *f = n->lhs->ty;
    char *o;
    if (is_word(f) && (f->is_unsigned || f->kind == TY_PTR) && (o = val_op(n->lhs))) {
      *hi = "#0.";
      *lo = o;
      return true;
    }
    return false;
  }
  }
  return false;
}

// `x = x op y` for a long x at base + off, in place: ADD/ADC, SUB/SBC, BIS,
// BIC (a constant). y goes through R0:R1 unless it is a constant (it may be
// x itself, or share its memory). False if it is not such a form.
static bool gen_rmw_long(Node *node, char *base, int off) {
  Node *r = node->rhs;
  while (r->kind == ND_CAST && r->lhs->ty && is_long(r->lhs->ty))
    r = r->lhs;
  Node *x = r->lhs;
  while (x && x->kind == ND_CAST && x->lhs->ty && is_long(x->lhs->ty))
    x = x->lhs;
  if (!(r->kind == ND_ADD || r->kind == ND_SUB || r->kind == ND_BITOR || r->kind == ND_BITAND) ||
      !is_long(r->ty) || !same_lv(x, node->lhs) || !r->rhs->ty || !is_long(r->rhs->ty))
    return false;
  char *dh = at(base, off), *dl = at(base, off + 2);
  bool add = r->kind == ND_ADD;
  int64_t k;
  if (cfold(r->rhs, &k)) {
    int h = (int16_t)(k >> 16), l = (int16_t)k;
    switch (r->kind) {
    case ND_ADD:
    case ND_SUB:
      if (l) {
        println("\t%s\t#%s,%s", add ? "add" : "sub", num(l), dl);
        println("\t%s\t%s", add ? "adc" : "sbc", dh);
      }
      if (h)
        println("\t%s\t#%s,%s", add ? "add" : "sub", num(h), dh);
      return true;
    case ND_BITOR:
      if (h)
        println("\tbis\t#%s,%s", num(h), dh);
      if (l)
        println("\tbis\t#%s,%s", num(l), dl);
      return true;
    default:
      if (!h)
        println("\tclr\t%s", dh);
      else if (h != -1)
        println("\tbic\t#%s,%s", num((int16_t)~h), dh);
      if (!l)
        println("\tclr\t%s", dl);
      else if (l != -1)
        println("\tbic\t#%s,%s", num((int16_t)~l), dl);
      return true;
    }
  }
  if (r->kind == ND_BITAND)
    return false;
  gen_expr(r->rhs);
  if (r->kind == ND_BITOR) {
    println("\tbis\tr0,%s", dh);
    println("\tbis\tr1,%s", dl);
    return true;
  }
  println("\t%s\tr1,%s", add ? "add" : "sub", dl);
  println("\t%s\t%s", add ? "adc" : "sbc", dh);
  println("\t%s\tr0,%s", add ? "add" : "sub", dh);
  return true;
}

// ---- Long longs with operands (stage 7): as longs (stage 5), with four
// words: a long long that needs no code is the four operands of the
// instructions that use it, and the shifts by a constant move words.

static bool is_llong(Type *ty) {
  return is_integer(ty) && ty->size == 8;
}

// The operands of the four words of a long long value that needs no code,
// the highest first: a constant, a variable or a member of one, an unsigned
// word or long made a long long
static bool lop64(Node *n, char **o) {
  int64_t v;
  char *base, *hi, *lo, *x;
  int off;
  if (!opt_optimize || !n->ty || !is_llong(n->ty))
    return false;
  while (n->kind == ND_CAST && n->lhs->ty && is_llong(n->lhs->ty))
    n = n->lhs;
  if (cfold(n, &v)) {
    for (int i = 0; i < 4; i++)
      o[i] = format("#%s", num((int16_t)(v >> (16 * (3 - i)))));
    return true;
  }
  switch (n->kind) {
  case ND_VAR:
  case ND_MEMBER:
  case ND_DEREF:
    if (n->kind == ND_MEMBER && n->member->is_bitfield)
      return false;
    if (!mem_base(n, &base, &off))
      return false;
    for (int i = 0; i < 4; i++)
      o[i] = at(base, off + 2 * i);
    return true;
  case ND_CAST: {
    Type *f = n->lhs->ty;
    if (is_word(f) && (f->is_unsigned || f->kind == TY_PTR) && (x = val_op(n->lhs))) {
      o[0] = o[1] = o[2] = "#0.";
      o[3] = x;
      return true;
    }
    if (is_long(f) && f->is_unsigned && lop(n->lhs, &hi, &lo)) {
      o[0] = o[1] = "#0.";
      o[2] = hi;
      o[3] = lo;
      return true;
    }
    return false;
  }
  }
  return false;
}

// R0-R3 shifted by a constant k (0 to 63): the whole words moved, then the
// bits left, unrolled up to 2, else a loop with R4
static void shift64(bool left, bool uns, int k) {
  int q = k / 16, b = k % 16;
  wide = true;
  if (left && q) {
    for (int i = 0; i < 4; i++) {
      if (i + q < 4)
        println("\tmov\tr%d,r%d", i + q, i);
      else
        println("\tclr\tr%d", i);
    }
  } else if (q) {
    for (int i = 3; i >= q; i--)
      println("\tmov\tr%d,r%d", i - q, i);
    if (uns) {
      for (int i = 0; i < q; i++)
        println("\tclr\tr%d", i);
    } else {
      println("\ttst\tr%d", q);           // (the sign: SXT leaves N)
      for (int i = 0; i < q; i++)
        println("\tsxt\tr%d", i);
    }
  }
  if (!b)
    return;
  int c = count();
  if (b > 2) {
    println("\tmov\t#%d.,r4", b);
    println("L.c%d:", c);
  }
  for (int n = 0; n < (b > 2 ? 1 : b); n++) {
    if (left) {                           // (the words that are not all 0)
      println("\tasl\tr%d", 3 - q);
      for (int i = 2 - q; i >= 0; i--)
        println("\trol\tr%d", i);
    } else {
      if (uns) {
        println("\tclc");
        println("\tror\tr%d", q);
      } else {
        println("\tasr\tr%d", q);
      }
      for (int i = q + 1; i < 4; i++)
        println("\tror\tr%d", i);
    }
  }
  if (b > 2)
    println("\tsob\tr4,L.c%d", c);
}

// `x = x op y` for a long long x at base + off, in place: ADD/ADC, SUB/SBC,
// BIS, BIC, XOR. y from its operands if it is a constant, else in R0-R3 (it
// may share x's memory). False if it is not such a form.
static bool gen_rmw64(Node *node, char *base, int off) {
  Node *r = node->rhs;
  while (r->kind == ND_CAST && r->lhs->ty && is_llong(r->lhs->ty))
    r = r->lhs;
  Node *x = r->lhs;
  while (x && x->kind == ND_CAST && x->lhs->ty && is_llong(x->lhs->ty))
    x = x->lhs;
  if (!(r->kind == ND_ADD || r->kind == ND_SUB || r->kind == ND_BITOR || r->kind == ND_BITAND ||
        r->kind == ND_BITXOR) || !is_llong(r->ty) || !same_lv(x, node->lhs) || !r->rhs->ty ||
      !is_llong(r->rhs->ty))
    return false;
  char *d[4], *o[4];
  for (int i = 0; i < 4; i++)
    d[i] = at(base, off + 2 * i);
  int64_t k;
  bool c = cfold(r->rhs, &k);
  if (c) {
    for (int i = 0; i < 4; i++)
      o[i] = format("#%s", num((int16_t)(k >> (16 * (3 - i)))));
  } else {
    gen_expr(r->rhs);
    wide = true;
    for (int i = 0; i < 4; i++)
      o[i] = format("r%d", i);
  }
  bool add = r->kind == ND_ADD;
  switch (r->kind) {
  case ND_ADD:
  case ND_SUB:
    for (int w = 3; w >= 0; w--) {
      if (is_zero_op(o[w]))
        continue;
      println("\t%s\t%s,%s", add ? "add" : "sub", o[w], d[w]);
      for (int i = w - 1; i >= 0; i--)
        println("\t%s\t%s", add ? "adc" : "sbc", d[i]);
    }
    return true;
  case ND_BITOR:
    for (int i = 0; i < 4; i++)
      if (!is_zero_op(o[i]))
        println("\tbis\t%s,%s", o[i], d[i]);
    return true;
  case ND_BITXOR:
    for (int i = 0; i < 4; i++) {
      if (is_zero_op(o[i]))
        continue;
      if (c) {
        println("\tmov\t%s,r0", o[i]);
        println("\txor\tr0,%s", d[i]);
      } else {
        println("\txor\t%s,%s", o[i], d[i]);
      }
    }
    return true;
  default:                                // ND_BITAND
    for (int i = 0; i < 4; i++) {
      if (c) {
        int m = (int16_t)(k >> (16 * (3 - i)));
        if (!m)
          println("\tclr\t%s", d[i]);
        else if (m != -1)
          println("\tbic\t#%s,%s", num((int16_t)~m), d[i]);
      } else {
        println("\tcom\t%s", o[i]);
        println("\tbic\t%s,%s", o[i], d[i]);
      }
    }
    return true;
  }
}

// An assignment (not of a structure nor a bitfield): its value left in
// R0... only if `keep`
static void gen_assign(Node *node, bool keep) {
  Node *lhs = node->lhs, *rhs = node->rhs;
  Type *ty = node->ty;
  int n = words(ty, node->tok);
  char *base;
  int off;

  if (n == 1) {
    char *b = ty->size == 1 ? "b" : "";
    char *d = lv_op(lhs);
    // the source of a store: a byte takes the low byte of a word or a byte;
    // a word, a word
    Node *src = rhs;
    while (src->kind == ND_CAST && ty->kind != TY_BOOL &&
           (ty->size == 1 ? is_word(src->lhs->ty) || (is_byte(src->lhs->ty) && src->lhs->ty->kind != TY_BOOL)
                          : is_word(src->lhs->ty)))
      src = src->lhs;
    char *s = is_word(src->ty) || ty->size == 1 ? val_op(src) : NULL;
    if (!s && is_byte(src->ty) && ty->size == 1 && src->ty->kind != TY_BOOL)
      s = lv_op(src);
    // (*p++ as the source or the destination: once)
    char *sa = !s && (is_word(src->ty) || (ty->size == 1 && is_byte(src->ty))) ? auto_op(src) : NULL;
    char *da = d ? NULL : auto_op(lhs);
    if (da) {
      if ((s || sa) && !keep) {
        if (s && !strcmp(s, "#0."))
          println("\tclr%s\t%s", b, da);
        else
          println("\tmov%s\t%s,%s", b, s ? s : sa, da);
        return;
      }
      gen_expr(rhs);
      println("\tmov%s\tr0,%s", b, da);
      return;
    }
    if (sa && !keep && d) {
      println("\tmov%s\t%s,%s", b, sa, d);
      return;
    }
    if (d) {
      if (gen_rmw(node, d)) {
        if (keep && d[0] == 'r' && isdigit((unsigned char)d[1]) && !d[2])
          println("\tmov\t%s,r0", d);       // (a variable in a register: the value itself)
        else if (keep)
          load_at(ty, d, 0);                // (memory: at() keeps the operand as it is)
        return;
      }
      if (s && !keep) {
        if (!strcmp(s, "#0."))
          println("\tclr%s\t%s", b, d);
        else
          println("\tmov%s\t%s,%s", b, s, d);
        return;
      }
      // (from memory at a computed address: a word from a word, a byte from
      // a word's low byte or a byte)
      if (!keep && ty->kind != TY_BOOL && src->ty->kind != TY_BOOL && at_r0(src) &&
          (ty->size == 1 || is_word(src->ty))) {
        println("\tmov%s\t%s,%s", b, r0_op(src), d);
        return;
      }
      gen_expr(rhs);
      println("\tmov%s\tr0,%s", b, d);
      return;
    }
    if (s && !keep) {
      char *a = addr_op(lhs);
      if (!strcmp(s, "#0."))
        println("\tclr%s\t%s", b, a);
      else
        println("\tmov%s\t%s,%s", b, s, a);
      return;
    }
    off = addr_off(lhs);
    push_word();
    gen_expr(rhs);
    pop("r1");
    println("\tmov%s\tr0,%s", b, at("r1", off));
    return;
  }

  // a long (or a float: two words) without R2: changed in place, its words
  // moved from their operands, or through the stack to an address in R0
  // (the rhs first)
  if (n == 2) {
    char *hi, *lo;
    bool m = mem_base(lhs, &base, &off);
    if (m && is_long(ty) && gen_rmw_long(node, base, off)) {
      if (keep)
        load_at(ty, base, off);
      return;
    }
    if (!keep && lop(rhs, &hi, &lo)) {
      if (!m) {
        off = addr_off(lhs);
        base = "r0";
      }
      mov_word(hi, at(base, off));
      mov_word(lo, at(base, off + 2));
      return;
    }
    if (!m) {
      gen_expr(rhs);
      push_words(2);
      off = addr_off(lhs);
      println("\tmov\t(sp)+,%s", at("r0", off));
      println("\tmov\t(sp)+,%s", at("r0", off + 2));
      depth -= 2;
      if (keep)
        load_at(ty, "r0", off);
      return;
    }
  }

  // a long long: changed in place, or its words moved from their operands
  if (n == 4 && is_llong(ty)) {
    char *o[4];
    bool m = mem_base(lhs, &base, &off);
    if (m && gen_rmw64(node, base, off)) {
      if (keep)
        load_at(ty, base, off);
      return;
    }
    if (!keep && lop64(rhs, o)) {
      if (!m) {
        off = addr_off(lhs);
        base = "r0";
      }
      for (int i = 0; i < 4; i++)
        mov_word(o[i], at(base, off + 2 * i));
      return;
    }
  }

  // wider: R0-R1 or R0-R3 (to a variable straight; through an address in
  // R2 or R4, which the function then saves)
  if (mem_base(lhs, &base, &off)) {
    gen_expr(rhs);
    store_at(ty, base, off);
    return;
  }
  wide = true;
  off = addr_off(lhs);
  push_word();
  gen_expr(rhs);
  char *reg = n == 4 ? "r4" : "r2";
  pop(reg);
  store_at(ty, reg, off);
}

// The byte under a promotion to a word (a char lvalue), or NULL
static Node *byte_of(Node *n) {
  if (n->kind == ND_CAST && is_word(n->ty) && is_byte(n->lhs->ty))
    return n->lhs;
  return NULL;
}

// ++x or --x as the parser writes them (x = x + s, a word x): x and the step
static bool match_preinc(Node *as, Node **lv, int64_t *step) {
  int64_t k;
  if (!opt_optimize || as->kind != ND_ASSIGN || !is_word(as->lhs->ty))
    return false;
  Node *r = as->rhs;
  if (r->kind == ND_CAST)
    r = r->lhs;
  if ((r->kind != ND_ADD && r->kind != ND_SUB) || !same_lv(strip_casts(r->lhs), as->lhs) ||
      !cfold(r->rhs, &k))
    return false;
  *step = (int16_t)(r->kind == ND_ADD ? k : -k);
  *lv = as->lhs;
  return *step != 0;
}

// x++ or x-- ((x = x + s) - s; the usual conversions may wrap the assignment)
static bool match_postinc(Node *node, Node **lv, int64_t *step) {
  int64_t k;
  if (!opt_optimize || (node->kind != ND_ADD && node->kind != ND_SUB) || !is_word(node->ty) ||
      !cfold(node->rhs, &k))
    return false;
  Node *as = node->lhs;
  if (as->kind == ND_CAST && is_word(as->ty) && is_word(as->lhs->ty))
    as = as->lhs;
  if (!match_preinc(as, lv, step))
    return false;
  return *step == (int16_t)-(node->kind == ND_ADD ? k : -k);
}

// *p++ or *--p, p a pointer in a register stepping by the size of what it
// points to: (rN)+ or -(rN). An operand with a side effect: it must be
// emitted once (an operand of one instruction), never evaluated twice.
static char *auto_op(Node *n) {
  Node *lv;
  int64_t step;
  if (!opt_optimize || n->kind != ND_DEREF || !(is_word(n->ty) || is_byte(n->ty)))
    return NULL;
  Node *e = n->lhs;
  if (e->kind == ND_CAST && e->ty->kind == TY_PTR && is_word(e->lhs->ty))
    e = e->lhs;
  if (match_postinc(e, &lv, &step) && lv->kind == ND_VAR && lv->var->reg && step == n->ty->size)
    return format("(%s)+", lv->var->reg);
  if (match_preinc(e, &lv, &step) && lv->kind == ND_VAR && lv->var->reg && step == -n->ty->size)
    return format("-(%s)", lv->var->reg);
  return NULL;
}

// x++ or x-- whose value is used: x is loaded, then changed in place
static bool gen_postinc(Node *node) {
  Node *lv;
  int64_t step;
  char *d;
  if (!match_postinc(node, &lv, &step) || !(d = lv_op(lv)))
    return false;
  println("\tmov\t%s,r0", d);
  if (step == 1 || step == -1)
    println("\t%s\t%s", step == 1 ? "inc" : "dec", d);
  else
    println("\tadd\t#%s,%s", num(step), d);
  return true;
}

// The branch of a comparison: taken if its result is t
static char *cmp_branch(NodeKind k, bool uns, bool t) {
  switch (k) {
  case ND_EQ: return t ? "jeq" : "jne";
  case ND_NE: return t ? "jne" : "jeq";
  case ND_LT: return t ? (uns ? "jlo" : "jlt") : (uns ? "jhis" : "jge");
  default: return t ? (uns ? "jlos" : "jle") : (uns ? "jhi" : "jgt");      // ND_LE
  }
}

// R0 = 1 if the condition holds, else 0
static void cond_value(Node *node) {
  int f = count(), e = count();
  gen_cond(node, false, format("L.c%d", f));
  println("\tmov\t#1,r0");
  println("\tjbr\tL.c%d", e);
  println("L.c%d:", f);
  println("\tclr\tr0");
  println("L.c%d:", e);
}

// A comparison of longs whose rhs needs no code (lop): the jumps straight
// from the CMPs of the high words and of the low ones
static bool gen_cond_long(Node *node, bool t, char *label) {
  Node *l = node->lhs, *r = node->rhs;
  char *hi, *lo;
  int64_t k;
  if (!is_long(l->ty) || !is_long(r->ty) || !lop(r, &hi, &lo))
    return false;
  bool eq = node->kind == ND_EQ || node->kind == ND_NE;
  gen_expr(l);
  if (eq && cfold(r, &k) && !k) {
    println("\tbis\tr1,r0");
    println("\t%s\t%s", cmp_branch(node->kind, false, t), label);
    return true;
  }
  char *skip = format("L.c%d", count());
  if (eq) {
    bool j = (node->kind == ND_EQ) == t;  // (jump when they are equal)
    println("\tcmp\tr0,%s", hi);
    println("\tjne\t%s", j ? skip : label);
    println("\tcmp\tr1,%s", lo);
    println("\t%s\t%s", j ? "jeq" : "jne", label);
  } else {
    bool uns = l->ty->is_unsigned;
    println("\tcmp\tr0,%s", hi);
    println("\t%s\t%s", uns ? "jlo" : "jlt", t ? label : skip);
    println("\t%s\t%s", uns ? "jhi" : "jgt", t ? skip : label);
    println("\tcmp\tr1,%s", lo);
    println("\t%s\t%s", cmp_branch(node->kind, true, t), label);
  }
  println("%s:", skip);
  return true;
}

// A comparison of long longs whose rhs needs no code (lop64): the jumps
// straight from the CMPs of the words, the highest first
static bool gen_cond_llong(Node *node, bool t, char *label) {
  Node *l = node->lhs, *r = node->rhs;
  char *o[4];
  if (!is_llong(l->ty) || !is_llong(r->ty) || !lop64(r, o))
    return false;
  bool eq = node->kind == ND_EQ || node->kind == ND_NE;
  gen_expr(l);
  wide = true;
  if (eq && is_zero_op(o[0]) && is_zero_op(o[1]) && is_zero_op(o[2]) && is_zero_op(o[3])) {
    println("\tbis\tr1,r0");
    println("\tbis\tr2,r0");
    println("\tbis\tr3,r0");
    println("\t%s\t%s", cmp_branch(node->kind, false, t), label);
    return true;
  }
  char *skip = format("L.c%d", count());
  bool uns = l->ty->is_unsigned;
  bool j = (node->kind == ND_EQ) == t;    // (EQ, NE: jump when they are equal)
  for (int i = 0; i < 4; i++) {
    if (is_zero_op(o[i]))
      println("\ttst\tr%d", i);
    else
      println("\tcmp\tr%d,%s", i, o[i]);
    if (eq) {
      if (i < 3)
        println("\tjne\t%s", j ? skip : label);
      else
        println("\t%s\t%s", j ? "jeq" : "jne", label);
    } else if (i < 3) {
      println("\t%s\t%s", i == 0 && !uns ? "jlt" : "jlo", t ? label : skip);
      println("\t%s\t%s", i == 0 && !uns ? "jgt" : "jhi", t ? skip : label);
    } else {
      println("\t%s\t%s", cmp_branch(node->kind, true, t), label);
    }
  }
  println("%s:", skip);
  return true;
}

// Jump to label if the truth of the condition is t (falls through if not)
static void gen_cond(Node *node, bool t, char *label) {
  int64_t v;
  if (!opt_optimize) {
    gen_expr(node);
    cmp_zero(node->ty, node->tok);
    println("\t%s\t%s", t ? "jne" : "jeq", label);
    return;
  }
  if (cfold(node, &v)) {
    if ((v != 0) == t)
      println("\tjbr\t%s", label);
    return;
  }
  // n-- as a condition (while (n--)): SUB #1 and a jump on its borrow (C
  // set: the old value was 0), not the old value kept and tested
  {
    Node *lv;
    int64_t st;
    char *d;
    if (match_postinc(node, &lv, &st) && st == -1 && (d = lv_op(lv))) {
      println("\tsub\t#1,%s", d);
      println("\t%s\t%s", t ? "jhis" : "jlo", label);
      return;
    }
  }
  switch (node->kind) {
  case ND_NOT:
    gen_cond(node->lhs, !t, label);
    return;
  case ND_LOGAND:
  case ND_LOGOR: {
    // (&& jumps on false at its first operand, || on true)
    bool first = node->kind == ND_LOGOR;
    if (first == t) {
      gen_cond(node->lhs, t, label);
      gen_cond(node->rhs, t, label);
    } else {
      char *skip = format("L.c%d", count());
      gen_cond(node->lhs, first, skip);
      gen_cond(node->rhs, t, label);
      println("%s:", skip);
    }
    return;
  }
  case ND_COMMA:
    gen_void(node->lhs);
    gen_cond(node->rhs, t, label);
    return;
  case ND_ASSIGN: {
    // x = ... (--n): done, then x tested (the peephole drops the TST after
    // a DEC, and makes DEC and JNE a SOB)
    char *d = lv_op(node->lhs);
    if (d && (is_word(node->ty) || (is_byte(node->ty) && node->ty->kind != TY_BOOL)) &&
        !(node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield)) {
      gen_assign(node, false);
      println("\ttst%s\t%s", is_byte(node->ty) ? "b" : "", d);
      println("\t%s\t%s", t ? "jne" : "jeq", label);
      return;
    }
    break;
  }
  case ND_CAST:
    // to a type that keeps "nonzero": bool, or a word from a word
    if (node->ty->kind == TY_BOOL || (is_word(node->ty) && is_word(node->lhs->ty))) {
      gen_cond(node->lhs, t, label);
      return;
    }
    break;
  case ND_EQ:
  case ND_NE:
  case ND_LT:
  case ND_LE: {
    Node *l = node->lhs, *r = node->rhs;
    // two bytes (promoted to int), or a byte and a constant in its range: CMPB
    Node *lb = byte_of(l), *rb = byte_of(r);
    char *lbo = lb ? lv_op(lb) : NULL;
    if (lb && !lbo)
      lbo = auto_op(lb);
    // (a byte at a computed address against a constant: CMPB k(r0),#c)
    bool via = lb && !lbo && (lb->kind == ND_DEREF || (lb->kind == ND_MEMBER && !lb->member->is_bitfield)) &&
               cfold(r, &v) &&
               (lb->ty->is_unsigned || lb->ty->kind == TY_BOOL ? v >= 0 && v <= 255 : v >= -128 && v <= 127);
    if (via)
      lbo = addr_op(lb);
    if (lbo) {
      bool bu = lb->ty->is_unsigned || lb->ty->kind == TY_BOOL;
      char *rbo = NULL;
      if (cfold(r, &v) && (bu ? v >= 0 && v <= 255 : v >= -128 && v <= 127))
        rbo = format("#%s", num(v));
      else if (rb && (rb->ty->is_unsigned || rb->ty->kind == TY_BOOL) == bu)
        rbo = lv_op(rb) ? lv_op(rb) : auto_op(rb);
      if (rbo) {
        if (!strcmp(rbo, "#0."))
          println("\ttstb\t%s", lbo);
        else
          println("\tcmpb\t%s,%s", lbo, rbo);
        println("\t%s\t%s", cmp_branch(node->kind, bu, t), label);
        return;
      }
    }
    if (gen_cond_long(node, t, label) || gen_cond_llong(node, t, label))
      return;
    if (!is_word(l->ty) || !is_word(r->ty))
      break;
    bool uns = l->ty->is_unsigned || l->ty->kind == TY_PTR;
    char *lo = val_op(l), *ro = val_op(r);
    if (lo && ro) {
      if (!strcmp(ro, "#0."))
        println("\ttst\t%s", lo);
      else
        println("\tcmp\t%s,%s", lo, ro);
    } else if (ro) {
      char *lr = at_r0(l) ? r0_op(l) : (gen_expr(l), "r0");
      if (!strcmp(ro, "#0."))
        println("\ttst\t%s", lr);
      else
        println("\tcmp\t%s,%s", lr, ro);
    } else if (lo) {
      char *rr = at_r0(r) ? r0_op(r) : (gen_expr(r), "r0");
      println("\tcmp\t%s,%s", lo, rr);
    } else {
      gen_expr(r);
      push_word();
      gen_expr(l);
      println("\tcmp\tr0,(sp)+");
      depth--;
    }
    println("\t%s\t%s", cmp_branch(node->kind, uns, t), label);
    return;
  }
  }
  // a value against 0
  char *o = is_byte(node->ty) ? lv_op(node) : val_op(node);
  if (!o && (is_byte(node->ty) || is_word(node->ty)))
    o = auto_op(node);
  // (a byte or a word at a computed address: TST k(r0))
  if (!o && (is_byte(node->ty) || is_word(node->ty)) &&
      (node->kind == ND_DEREF || (node->kind == ND_MEMBER && !node->member->is_bitfield)))
    o = addr_op(node);
  if (o) {
    println("\ttst%s\t%s", is_byte(node->ty) ? "b" : "", o);
  } else {
    gen_expr(node);
    cmp_zero(node->ty, node->tok);
  }
  println("\t%s\t%s", t ? "jne" : "jeq", label);
}

// An expression whose value is not used
static void gen_void(Node *node) {
  int64_t k;
  if (opt_optimize) {
    switch (node->kind) {
    case ND_ASSIGN:
      if (!is_aggregate(node->ty) &&
          !(node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield)) {
        gen_assign(node, false);
        return;
      }
      break;
    case ND_COMMA:
      gen_void(node->lhs);
      gen_void(node->rhs);
      return;
    case ND_CAST:
      gen_void(node->lhs);
      return;
    case ND_ADD:
    case ND_SUB:                        // (x++ is (x = x + 1) - 1)
      if (cfold(node->rhs, &k)) {
        gen_void(node->lhs);
        return;
      }
      break;
    case ND_NUM:
    case ND_NULL_EXPR:
      return;
    }
  }
  gen_expr(node);
}

// (ND_DIVMOD) after a DIV or __udiv, the quotient in R0 and the remainder in
// R1: the other result, wanted later, into its scratch local (parse.c)
static Node *divmod_var;
static int divmod_half;

static void divmod_store(void) {
  if (!divmod_var)
    return;
  char *o = lv_op(divmod_var);
  if (!o)
    error_tok(divmod_var->tok, "internal error: no operand for a quotient or remainder");
  println("\tmov\t%s,%s", divmod_half == ND_DIV ? "r0" : "r1", o);
  divmod_var = NULL;
}

// R0 = R0 op src for words (src: an operand, or "r1")
static void bin16(Node *node, char *src) {
  bool uns = node->lhs->ty->is_unsigned || node->lhs->ty->base;
  int64_t k = 0;
  bool c = src[0] == '#' && cfold(node->rhs, &k);
  int sh = 0;
  if (c && k > 0 && !(k & (k - 1)))
    for (int64_t x = k; x > 1; x >>= 1)
      sh++;

  switch (node->kind) {
  case ND_ADD:
  case ND_SUB:
    if (c) {
      k = (int16_t)(node->kind == ND_SUB ? -k : k);
      if (k == 1 || k == -1)
        println("\t%s\tr0", k == 1 ? "inc" : "dec");
      else if (k)
        println("\tadd\t#%s,r0", num(k));
      return;
    }
    println("\t%s\t%s,r0", node->kind == ND_ADD ? "add" : "sub", src);
    return;
  case ND_MUL:
    if (c && (k & 0xFFFF) == 0) {
      println("\tclr\tr0");
      return;
    }
    if (c && sh <= 15 && k > 0 && !(k & (k - 1))) {
      if (sh == 1)
        println("\tasl\tr0");
      else if (sh)
        println("\tash\t#%d.,r0", sh);
      return;
    }
    println("\tmul\t%s,r0", src);
    println("\tmov\tr1,r0");
    return;
  case ND_DIV:
  case ND_MOD:
    if (node->ty->is_unsigned) {
      if (c && k > 0 && !(k & (k - 1))) {
        if (node->kind == ND_MOD) {
          println("\tbic\t#%s,r0", num(~(k - 1)));
        } else if (sh == 1) {
          println("\tclc");
          println("\tror\tr0");
        } else if (sh) {
          println("\tash\t#%d.,r0", -sh);
          println("\tbic\t#%s,r0", num(~(0xFFFF >> sh)));
        }
        return;
      }
      if (c && k >= 2 && k <= 32767) {
        // (DIV with a high word of 0: the quotient fits, at most 32767)
        println("\tmov\tr0,r1");
        println("\tclr\tr0");
        println("\tdiv\t%s,r0", src);
      } else {
        if (strcmp(src, "r1"))
          println("\tmov\t%s,r1", src);
        call_lib("__udiv");                 // R0 / R1: quotient R0, remainder R1
      }
    } else {
      if (c && k == 2 && node->kind == ND_DIV) {
        // (toward 0: 1 added to a negative, then a shift; no bigger than
        // DIV, the TST often gone after the load, and faster)
        int l = count();
        println("\ttst\tr0");
        println("\tjge\tL.c%d", l);
        println("\tinc\tr0");
        println("L.c%d:", l);
        println("\tasr\tr0");
        return;
      }
      if (!strcmp(src, "r1")) {
        println("\tmov\tr1,-(sp)");
        src = "(sp)+";
      }
      println("\tmov\tr0,r1");              // R0:R1 = the dividend, its sign extended
      println("\tsxt\tr0");
      println("\tdiv\t%s,r0", src);
    }
    divmod_store();
    if (node->kind == ND_MOD)
      println("\tmov\tr1,r0");
    return;
  case ND_BITAND:
    if (c) {
      if (~k & 0xFFFF)
        println("\tbic\t#%s,r0", num(~k));
      return;
    }
    if (strcmp(src, "r1"))
      println("\tmov\t%s,r1", src);
    println("\tcom\tr1");
    println("\tbic\tr1,r0");
    return;
  case ND_BITOR:
    if (!c || k)
      println("\tbis\t%s,r0", src);
    return;
  case ND_BITXOR:
    if (strcmp(src, "r1"))
      println("\tmov\t%s,r1", src);
    println("\txor\tr1,r0");
    return;
  case ND_EQ:
  case ND_NE:
  case ND_LT:
  case ND_LE:
    if (!strcmp(src, "#0."))
      println("\ttst\tr0");
    else
      println("\tcmp\tr0,%s", src);
    set_bool(cmp_branch(node->kind, uns, true));
    return;
  case ND_SHL:
    if (c && k == 1)
      println("\tasl\tr0");
    else
      println("\tash\t%s,r0", src);
    return;
  case ND_SHR:
    if (c) {
      if (k >= 16) {
        if (node->lhs->ty->is_unsigned)
          println("\tclr\tr0");
        else
          println("\tsxt\tr0");             // (tst first: N)
        return;
      }
      if (node->lhs->ty->is_unsigned) {
        if (k == 1) {
          println("\tclc");
          println("\tror\tr0");
        } else if (k) {
          println("\tash\t#%d.,r0", (int)-k);
          println("\tbic\t#%s,r0", num(~(0xFFFF >> k)));
        }
      } else if (k == 1) {
        println("\tasr\tr0");
      } else if (k) {
        println("\tash\t#%d.,r0", (int)-k);
      }
      return;
    }
    break;
  }
  error_tok(node->tok, "invalid expression");
}

// A binary operator on words (not a shift by a variable count): true if done
static bool gen_binary_word(Node *node) {
  switch (node->kind) {
  case ND_ADD: case ND_SUB: case ND_MUL: case ND_DIV: case ND_MOD:
  case ND_BITAND: case ND_BITOR: case ND_BITXOR:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE:
    if (!is_word(node->lhs->ty) || !is_word(node->rhs->ty))
      return false;
    break;
  case ND_SHL:
  case ND_SHR: {
    int64_t k;
    if (!is_word(node->lhs->ty) || !cfold(node->rhs, &k) || k < 0)
      return false;
    if (node->kind == ND_SHR && k >= 16 && !node->lhs->ty->is_unsigned) {
      gen_expr(node->lhs);
      println("\ttst\tr0");
    } else {
      gen_expr(node->lhs);
    }
    if (node->kind == ND_SHL && k >= 16)
      println("\tclr\tr0");
    else
      bin16(node, format("#%s", num(k)));
    return true;
  }
  default:
    return false;
  }
  char *s = val_op(node->rhs);
  if (!s)
    s = auto_op(node->rhs);                 // (once: bin16 writes its operand once)
  if (s) {
    gen_expr(node->lhs);
    bin16(node, s);
    return true;
  }
  char *l = val_op(node->lhs);
  gen_expr(node->rhs);
  if (l && (node->kind == ND_ADD || node->kind == ND_MUL || node->kind == ND_BITOR)) {
    bin16(node, l);                         // (commutative: the rhs in R0, the lhs its operand)
    return true;
  }
  if (l) {
    println("\tmov\tr0,r1");
    load_op(l);
    bin16(node, "r1");
    return true;
  }
  push_word();
  gen_expr(node->lhs);
  bin16(node, "(sp)+");
  depth--;
  return true;
}

// Compute the absolute address of a given node.
// It's an error if a given node does not reside in memory.
static void gen_addr(Node *node) {
  char *b;
  int o;
  // (an lvalue without code in the frame: R5 plus its offset, once: &a[2])
  if (opt_optimize && node->kind != ND_VAR && !(node->kind == ND_MEMBER && node->member->is_bitfield) &&
      mem_base(node, &b, &o) && !strcmp(b, "r5")) {
    frame_addr(o);
    return;
  }
  switch (node->kind) {
  case ND_VAR:
    if (node->var->ty->kind == TY_VLA) {  // (its variable holds its address)
      println("\tmov\t%s,r0", at("r5", node->var->offset));
      return;
    }
    if (node->var->reg)
      error_tok(node->tok, "cc11: internal error: the address of a variable in a register");
    if (node->var->is_local) {
      frame_addr(node->var->offset);
      return;
    }
    println("\tmov\t#%s,r0", sym(node->var->name));
    return;
  case ND_DEREF:
    gen_expr(node->lhs);
    return;
  case ND_COMMA:
    gen_expr(node->lhs);
    gen_addr(node->rhs);
    return;
  case ND_MEMBER:
    gen_addr(node->lhs);
    if (node->member->offset)
      println("\tadd\t#%s,r0", num(node->member->offset));
    return;
  case ND_FUNCALL:
    if (node->ret_buffer) {
      gen_expr(node);
      return;
    }
    break;
  case ND_ASSIGN:
  case ND_COND:
    if (is_aggregate(node->ty)) {
      gen_expr(node);
      return;
    }
    break;
  case ND_VLA_PTR:                      // (the variable of a VLA, its address in it)
    frame_addr(node->var->offset);
    return;
  }

  error_tok(node->tok, "not an lvalue");
}

// Load a value from where R0 is pointing to.
static void load(Type *ty, Token *tok) {
  switch (ty->kind) {
  case TY_ARRAY:
  case TY_STRUCT:
  case TY_UNION:
  case TY_FUNC:
  case TY_VLA:
    // If it is an array, do not attempt to load a value to the
    // register because in general we can't load an entire array to a
    // register. As a result, the result of an evaluation of an array
    // becomes not the array itself but the address of the array.
    // This is where "array is automatically converted to a pointer to
    // the first element of the array in C" occurs.
    return;
  }

  switch (words(ty, tok)) {
  case 4:
    wide = true;
    println("\tmov\t6(r0),r3");
    println("\tmov\t4(r0),r2");
    // fallthrough
  case 2:
    println("\tmov\t2(r0),r1");
    println("\tmov\t(r0),r0");
    return;
  }
  // A char is always extended to the word in a register (MOVB to a register
  // extends its sign; an unsigned char clears the high byte)
  if (ty->size == 1) {
    println("\tmovb\t(r0),r0");
    if (ty->is_unsigned || ty->kind == TY_BOOL)
      println("\tbic\t#177400,r0");
  } else {
    println("\tmov\t(r0),r0");
  }
}

// Store R0... to an address that the stack top is pointing to.
static void store(Type *ty, Token *tok) {
  if (is_aggregate(ty)) {
    pop("r1");
    copy_mem(ty);
    return;
  }

  switch (words(ty, tok)) {
  case 4:
    wide = true;
    pop("r4");
    println("\tmov\tr0,(r4)");
    println("\tmov\tr1,2(r4)");
    println("\tmov\tr2,4(r4)");
    println("\tmov\tr3,6(r4)");
    return;
  case 2:
    wide = true;
    pop("r2");
    println("\tmov\tr0,(r2)");
    println("\tmov\tr1,2(r2)");
    return;
  }
  pop("r1");
  if (ty->size == 1)
    println("\tmovb\tr0,(r1)");
  else
    println("\tmov\tr0,(r1)");
}

// The flags of the value against 0 (Z), for jeq/jne; R0 may change (-0.0 is
// 0: the sign bit out)
static void cmp_zero(Type *ty, Token *tok) {
  if (is_flonum(ty))
    println("\tbic\t#100000,r0");
  switch (words(ty, tok)) {
  case 4:
    println("\tbis\tr3,r0");
    println("\tbis\tr2,r0");
    // fallthrough
  case 2:
    println("\tbis\tr1,r0");
    return;
  }
  println("\ttst\tr0");
}

// R0 = a word (char, short, int) sign- or zero-extended to 4 bytes in R0:R1
static void extend_word(bool is_unsigned) {
  println("\tmov\tr0,r1");
  if (is_unsigned)
    println("\tclr\tr0");
  else
    println("\tsxt\tr0");                 // (N from the MOV)
}

// R0:R1 extended to 8 bytes in R0-R3
static void extend_long(bool is_unsigned) {
  wide = true;
  println("\tmov\tr1,r3");
  println("\tmov\tr0,r2");
  if (is_unsigned) {
    println("\tclr\tr1");
  } else {
    println("\tsxt\tr1");                 // (N from the MOV of R0)
  }
  println("\tmov\tr1,r0");
}

// A conversion to, from or between float and double: libcc11's routines,
// the value as their argument on the stack
static void cast_float(Type *from, Type *to, Token *tok) {
  int fw = words(from, tok), tw = words(to, tok);
  if (tw == 4)
    wide = true;
  if (is_flonum(from) && is_flonum(to)) {
    if (fw != tw) {
      push_words(fw);
      call_lib(sym(fw == 2 ? "__extendsfdf2" : "__truncdfsf2"));
      drop(fw);
    }
    return;
  }
  if (is_flonum(to)) {                      // from an integer: a word as a long
    bool uns = from->is_unsigned;
    if (fw == 1) {
      extend_word(uns);
      fw = 2;
      uns = false;
    }
    push_words(fw);
    call_lib(sym(format("__float%s%s%s", uns ? "un" : "", fw == 2 ? "si" : "di", fp_suffix(to))));
    drop(fw);
    return;
  }
  // to an integer: a word through a long (an unsigned int fits one)
  bool uns = to->is_unsigned;
  push_words(fw);
  if (tw <= 2)
    call_lib(sym(format("__fix%s%ssi", uns && tw == 2 ? "uns" : "", fp_suffix(from))));
  else
    call_lib(sym(format("__fix%s%sdi", uns ? "uns" : "", fp_suffix(from))));
  drop(fw);
  if (tw == 1) {
    println("\tmov\tr1,r0");
    if (to->size == 1)
      println(uns ? "\tbic\t#177400,r0" : "\tmovb\tr0,r0");
  }
}

// Convert the value in R0... from one type to another
static void cast(Type *from, Type *to, Token *tok) {
  if (to->kind == TY_VOID)
    return;

  if (to->kind == TY_BOOL) {
    cmp_zero(from, tok);
    set_bool("jne");
    return;
  }

  if (is_flonum(from) || is_flonum(to)) {
    cast_float(from, to, tok);
    return;
  }

  int fw = words(from, tok), tw = words(to, tok);
  bool uns = from->is_unsigned || from->kind == TY_PTR;

  if (fw < tw) {
    if (fw == 1)
      extend_word(uns);
    if (tw == 4)
      extend_long(uns);
    return;
  }
  if (fw > tw) {
    if (fw == 4 && tw == 2) {
      println("\tmov\tr2,r0");
      println("\tmov\tr3,r1");
      return;
    }
    println("\tmov\t%s,r0", fw == 4 ? "r3" : "r1");
  }
  // to a char: the low byte, extended
  if (tw == 1 && to->size == 1) {
    if (to->is_unsigned)
      println("\tbic\t#177400,r0");
    else
      println("\tmovb\tr0,r0");
  }
}

// Push the arguments of a call, the last one first. Returns the bytes pushed.
static int push_args(Node *node) {
  int n = 0;
  for (Node *arg = node->args; arg; arg = arg->next)
    n++;
  Node **args = calloc(n ? n : 1, sizeof(Node *));
  int i = 0;
  for (Node *arg = node->args; arg; arg = arg->next)
    args[i++] = arg;

  int bytes = 0;
  for (i = n - 1; i >= 0; i--) {
    Node *arg = args[i];
    char *o = val_op(arg);
    if (!o && is_word(arg->ty))
      o = auto_op(arg);
    if (o) {                                // (a word without code: straight onto the stack)
      if (!strcmp(o, "#0."))
        println("\tclr\t-(sp)");
      else
        println("\tmov\t%s,-(sp)", o);
      depth++;
      bytes += 2;
      continue;
    }
    char *hi, *lo, *o4[4];
    // (each word pushed moves SP: the operands are taken again after it, as
    //  one on the stack, a long parameter passed on, is now 2 bytes further)
    if (lop64(arg, o4)) {                   // (a long long without code: its four words)
      for (int w = 3; w >= 0; w--) {
        lop64(arg, o4);
        println(is_zero_op(o4[w]) ? "\tclr\t-(sp)" : "\tmov\t%s,-(sp)", o4[w]);
        depth++;
      }
      bytes += 8;
      continue;
    }
    if (lop(arg, &hi, &lo)) {               // (a long without code: its two words)
      println(is_zero_op(lo) ? "\tclr\t-(sp)" : "\tmov\t%s,-(sp)", lo);
      depth++;
      lop(arg, &hi, &lo);
      println(is_zero_op(hi) ? "\tclr\t-(sp)" : "\tmov\t%s,-(sp)", hi);
      depth++;
      bytes += 4;
      continue;
    }
    gen_expr(arg);
    if (is_aggregate(arg->ty)) {
      int size = align_to(arg->ty->size, 2);
      println("\tsub\t#%s,sp", num(size));
      println("\tmov\tsp,r1");
      copy_mem(arg->ty);
      depth += size / 2;
      bytes += size;
    } else {
      push(arg->ty, arg->tok);
      bytes += 2 * words(arg->ty, arg->tok);
    }
  }
  free(args);

  // A structure returned: the hidden pointer, as the first argument
  if (node->ret_buffer) {
    frame_addr(node->ret_buffer->offset);
    push_word();
    bytes += 2;
  }
  return bytes;
}

// Set R0 to 1 if the branch `br` (taken after the compare) goes, else to 0
static void set_bool(char *br) {
  int c = count(), e = count();
  println("\t%s\tL.c%d", br, c);
  println("\tclr\tr0");
  println("\tjbr\tL.c%d", e);
  println("L.c%d:", c);
  println("\tmov\t#1,r0");
  println("L.c%d:", e);
}

// R0 = R0 op R1 (the lhs in R0, the rhs in R1), for words
static void gen_binary16(Node *node) {
  bool uns = node->lhs->ty->is_unsigned || node->lhs->ty->base;

  switch (node->kind) {
  case ND_ADD:
    println("\tadd\tr1,r0");
    return;
  case ND_SUB:
    println("\tsub\tr1,r0");
    return;
  case ND_MUL:
    println("\tmul\tr1,r0");                // (R0:R1: the low word in R1)
    println("\tmov\tr1,r0");
    return;
  case ND_DIV:
  case ND_MOD:
    if (node->ty->is_unsigned) {
      call_lib("__udiv");                   // R0 / R1: quotient R0, remainder R1
    } else {
      println("\tmov\tr1,-(sp)");           // the divisor
      println("\tmov\tr0,r1");              // R0:R1 = the dividend, its sign extended
      println("\tsxt\tr0");
      println("\tdiv\t(sp)+,r0");
    }
    divmod_store();
    if (node->kind == ND_MOD)
      println("\tmov\tr1,r0");
    return;
  case ND_BITAND:
    println("\tcom\tr1");
    println("\tbic\tr1,r0");
    return;
  case ND_BITOR:
    println("\tbis\tr1,r0");
    return;
  case ND_BITXOR:
    println("\txor\tr1,r0");
    return;
  case ND_EQ:
  case ND_NE:
  case ND_LT:
  case ND_LE:
    println("\tcmp\tr0,r1");
    set_bool(node->kind == ND_EQ ? "jeq" : node->kind == ND_NE ? "jne"
             : node->kind == ND_LT ? (uns ? "jlo" : "jlt") : (uns ? "jlos" : "jle"));
    return;
  case ND_SHL:
    println("\tash\tr1,r0");
    return;
  case ND_SHR:
    println("\tneg\tr1");
    if (node->lhs->ty->is_unsigned) {       // logical: R0:R1 with R0 = 0
      println("\tmov\tr1,-(sp)");
      println("\tmov\tr0,r1");
      println("\tclr\tr0");
      println("\tashc\t(sp)+,r0");
      println("\tmov\tr1,r0");
    } else {
      println("\tash\tr1,r0");
    }
    return;
  }

  error_tok(node->tok, "invalid expression");
}

// R0:R1 = R0:R1 op hi:lo, for longs: hi and lo are R2 and R3, or the
// operands of a long without code (lop; k its value if it is a constant, as
// BITAND needs: BIC takes the complement; XOR, registers)
static void gen_binary32(Node *node, char *hi, char *lo, int64_t *k) {
  bool uns = node->lhs->ty->is_unsigned;
  bool add = node->kind == ND_ADD;
  int t, f, e;

  switch (node->kind) {
  case ND_ADD:
  case ND_SUB:
    if (!is_zero_op(lo)) {
      println("\t%s\t%s,r1", add ? "add" : "sub", lo);
      println("\t%s\tr0", add ? "adc" : "sbc");
    }
    if (!is_zero_op(hi))
      println("\t%s\t%s,r0", add ? "add" : "sub", hi);
    return;
  case ND_MUL:
    call_lib("__mul32");
    return;
  case ND_DIV:
  case ND_MOD:
    if (divmod_var) {
      // (ND_DIVMOD, unsigned: __udiv32 leaves the remainder in R2:R3)
      char *vh, *vl;
      call_lib("__udiv32");
      if (!lop(divmod_var, &vh, &vl))
        error_tok(divmod_var->tok, "internal error: no operand for a quotient or remainder");
      println("\tmov\t%s,%s", divmod_half == ND_DIV ? "r0" : "r2", vh);
      println("\tmov\t%s,%s", divmod_half == ND_DIV ? "r1" : "r3", vl);
      divmod_var = NULL;
      if (node->kind == ND_MOD) {
        println("\tmov\tr2,r0");
        println("\tmov\tr3,r1");
      }
      return;
    }
    if (node->kind == ND_DIV)
      call_lib(node->ty->is_unsigned ? "__udiv32" : "__div32");
    else
      call_lib(node->ty->is_unsigned ? "__umod32" : "__mod32");
    return;
  case ND_BITAND:
    if (k) {
      int h = (int16_t)(*k >> 16), l = (int16_t)*k;
      if (!h)
        println("\tclr\tr0");
      else if (h != -1)
        println("\tbic\t#%s,r0", num((int16_t)~h));
      if (!l)
        println("\tclr\tr1");
      else if (l != -1)
        println("\tbic\t#%s,r1", num((int16_t)~l));
      return;
    }
    println("\tcom\tr2");
    println("\tcom\tr3");
    println("\tbic\tr2,r0");
    println("\tbic\tr3,r1");
    return;
  case ND_BITOR:
    if (!is_zero_op(hi))
      println("\tbis\t%s,r0", hi);
    if (!is_zero_op(lo))
      println("\tbis\t%s,r1", lo);
    return;
  case ND_BITXOR:
    println("\txor\tr2,r0");
    println("\txor\tr3,r1");
    return;
  case ND_EQ:
  case ND_NE:
    f = count(), e = count();
    println("\tcmp\tr0,%s", hi);
    println("\tjne\tL.c%d", f);
    println("\tcmp\tr1,%s", lo);
    println("\tjne\tL.c%d", f);
    println("\tmov\t#%d,r0", node->kind == ND_EQ);
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", f);
    println("\tmov\t#%d,r0", node->kind == ND_NE);
    println("L.c%d:", e);
    return;
  case ND_LT:
  case ND_LE:
    // the high words (signed or not), then the low ones (unsigned)
    t = count(), f = count(), e = count();
    println("\tcmp\tr0,%s", hi);
    println("\t%s\tL.c%d", uns ? "jlo" : "jlt", t);
    println("\t%s\tL.c%d", uns ? "jhi" : "jgt", f);
    println("\tcmp\tr1,%s", lo);
    println("\t%s\tL.c%d", node->kind == ND_LT ? "jlo" : "jlos", t);
    println("L.c%d:", f);
    println("\tclr\tr0");
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", t);
    println("\tmov\t#1,r0");
    println("L.c%d:", e);
    return;
  }

  error_tok(node->tok, "invalid expression");
}

// R0-R3 = R0-R3 op o[0]-o[3] (the highest word first), for long longs: the
// value on the stack ((sp)...6(sp), the caller removes it) or the operands
// of a long long without code (lop64; k its value if it is a constant)
static void gen_binary64(Node *node, char **o, int64_t *k) {
  bool uns = node->lhs->ty->is_unsigned;
  int t, f, e;

  switch (node->kind) {
  case ND_ADD:
  case ND_SUB: {
    char *op = node->kind == ND_ADD ? "add" : "sub", *carry = node->kind == ND_ADD ? "adc" : "sbc";
    for (int w = 3; w >= 0; w--) {
      if (is_zero_op(o[w]))
        continue;
      println("\t%s\t%s,r%d", op, o[w], w);
      for (int i = w - 1; i >= 0; i--)
        println("\t%s\tr%d", carry, i);
    }
    return;
  }
  case ND_MUL:
    call_lib("__mul64");
    return;
  case ND_DIV:
    call_lib(node->ty->is_unsigned ? "__udiv64" : "__div64");
    return;
  case ND_MOD:
    call_lib(node->ty->is_unsigned ? "__umod64" : "__mod64");
    return;
  case ND_BITAND:
  case ND_BITXOR:
    for (int i = 0; i < 4; i++) {
      if (k && node->kind == ND_BITAND) {
        int m = (int16_t)(*k >> (16 * (3 - i)));
        if (!m)
          println("\tclr\tr%d", i);
        else if (m != -1)
          println("\tbic\t#%s,r%d", num((int16_t)~m), i);
        continue;
      }
      if (is_zero_op(o[i])) {
        if (node->kind == ND_BITAND)
          println("\tclr\tr%d", i);
        continue;
      }
      println("\tmov\t%s,r4", o[i]);
      if (node->kind == ND_BITAND) {
        println("\tcom\tr4");
        println("\tbic\tr4,r%d", i);
      } else {
        println("\txor\tr4,r%d", i);
      }
    }
    return;
  case ND_BITOR:
    for (int i = 0; i < 4; i++)
      if (!is_zero_op(o[i]))
        println("\tbis\t%s,r%d", o[i], i);
    return;
  case ND_EQ:
  case ND_NE:
    f = count(), e = count();
    for (int i = 0; i < 4; i++) {
      println("\tcmp\tr%d,%s", i, o[i]);
      println("\tjne\tL.c%d", f);
    }
    println("\tmov\t#%d,r0", node->kind == ND_EQ);
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", f);
    println("\tmov\t#%d,r0", node->kind == ND_NE);
    println("L.c%d:", e);
    return;
  case ND_LT:
  case ND_LE:
    t = count(), f = count(), e = count();
    for (int i = 0; i < 4; i++) {
      println("\tcmp\tr%d,%s", i, o[i]);
      if (i < 3) {
        println("\t%s\tL.c%d", i == 0 && !uns ? "jlt" : "jlo", t);
        println("\t%s\tL.c%d", i == 0 && !uns ? "jgt" : "jhi", f);
      } else {
        println("\t%s\tL.c%d", node->kind == ND_LT ? "jlo" : "jlos", t);
      }
    }
    println("L.c%d:", f);
    println("\tclr\tr0");
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", t);
    println("\tmov\t#1,r0");
    println("L.c%d:", e);
    return;
  }

  error_tok(node->tok, "invalid expression");
}

// R0... = R0... (lhs) op the value on the stack (rhs), for float and double:
// libcc11's routines (fp.s), both values as their arguments
static void gen_binary_float(Node *node) {
  Type *ty = node->lhs->ty;
  int n = words(ty, node->tok);
  char *op, *br = NULL;
  switch (node->kind) {
  case ND_ADD: op = "add"; break;
  case ND_SUB: op = "sub"; break;
  case ND_MUL: op = "mul"; break;
  case ND_DIV: op = "div"; break;
  case ND_EQ: op = "eq"; br = "jeq"; break;
  case ND_NE: op = "ne"; br = "jne"; break;
  case ND_LT: op = "lt"; br = "jlt"; break;
  case ND_LE: op = "le"; br = "jle"; break;
  default:
    error_tok(node->tok, "invalid expression");
  }
  push(ty, node->tok);                      // (the lhs, the first argument)
  call_lib(sym(format("__%s%s%s", op, fp_suffix(ty), br ? "2" : "3")));
  drop(2 * n);
  if (br) {
    println("\ttst\tr0");
    set_bool(br);
  } else if (n == 4) {
    wide = true;
  }
}

// A shift of R0... (lhs) by the count on the stack (rhs), any widths
static void gen_shift(Node *node) {
  int lw = words(node->lhs->ty, node->tok), rw = words(node->rhs->ty, node->tok);
  bool left = node->kind == ND_SHL, uns = node->lhs->ty->is_unsigned;
  // the count: its low word
  char *reg = lw == 1 ? "r1" : lw == 2 ? "r2" : "r4";
  if (lw > 1)
    wide = true;
  for (int i = 0; i < rw - 1; i++) {
    println("\ttst\t(sp)+");
    depth--;
  }
  pop(reg);

  if (lw == 1) {
    gen_binary16(node);
    return;
  }

  if (lw == 2) {
    if (left) {
      println("\tashc\tr2,r0");
    } else if (!uns) {
      println("\tneg\tr2");
      println("\tashc\tr2,r0");
    } else {
      int c = count(), e = count();
      println("\ttst\tr2");
      println("\tjeq\tL.c%d", e);
      println("L.c%d:", c);
      println("\tclc");
      println("\tror\tr0");
      println("\tror\tr1");
      println("\tsob\tr2,L.c%d", c);
      println("L.c%d:", e);
    }
    return;
  }

  // a long long: one bit a step
  int c = count(), e = count();
  println("\ttst\tr4");
  println("\tjeq\tL.c%d", e);
  println("L.c%d:", c);
  if (left) {
    println("\tasl\tr3");
    println("\trol\tr2");
    println("\trol\tr1");
    println("\trol\tr0");
  } else {
    if (uns) {
      println("\tclc");
      println("\tror\tr0");
    } else {
      println("\tasr\tr0");
    }
    println("\tror\tr1");
    println("\tror\tr2");
    println("\tror\tr3");
  }
  println("\tsob\tr4,L.c%d", c);
  println("L.c%d:", e);
}

// A bitfield's value, from its storage unit loaded in R0 (or R0:R1)
static void bitfield_extract(Member *mem) {
  int bits = mem->ty->size * 8;
  int left = (bits > 16 ? bits : 16) - mem->bit_width - mem->bit_offset;
  int right = (bits > 16 ? bits : 16) - mem->bit_width;
  if (bits > 32)
    error_tok(mem->tok, "cc11: bitfields of long long are not supported yet");

  if (bits <= 16) {
    if (left)
      println("\tash\t#%s,r0", num(left));
    if (right) {
      println("\tash\t#%s,r0", num(-right));
      if (mem->ty->is_unsigned || mem->ty->kind == TY_BOOL)   // (cc11: a _Bool:1 is 0 or 1, not -1)
        println("\tbic\t#%s,r0", num(~((1 << mem->bit_width) - 1)));
    }
    return;
  }

  // a long: through R0:R1
  if (left)
    println("\tashc\t#%s,r0", num(left));
  if (right) {
    println("\tashc\t#%s,r0", num(-right));
    if (mem->ty->is_unsigned || mem->ty->kind == TY_BOOL) {
      if (mem->bit_width <= 16) {
        println("\tclr\tr0");
        if (mem->bit_width < 16)
          println("\tbic\t#%s,r1", num(~((1 << mem->bit_width) - 1)));
      } else if (mem->bit_width < 32) {
        println("\tbic\t#%s,r0", num(~((1 << (mem->bit_width - 16)) - 1)));
      }
    }
  }
}

// The value R0 (R0:R1) takes in the bitfield, as an assignment gives it: cut to
// its width and extended as its type (cc11: chibicc gave the value assigned,
// "(l.m = 1081) == 1081" with m:11 was true)
static void bitfield_value(Member *mem) {
  Member m = *mem;
  m.bit_offset = 0;
  if (mem->bit_width < (mem->ty->size > 2 ? 32 : 16))
    bitfield_extract(&m);
}

// Store R0 (or R0:R1) into the bitfield whose unit's address is on the stack;
// the value of the expression, as stored, stays in R0 (R0:R1)
static void bitfield_store(Member *mem) {
  int bits = mem->ty->size * 8;
  if (bits > 32)
    error_tok(mem->tok, "cc11: bitfields of long long are not supported yet");

  if (bits <= 16) {
    int m = (1 << mem->bit_width) - 1;
    char *b = mem->ty->size == 1 ? "b" : "";
    println("\tmov\tr0,-(sp)");             // (the value of the expression)
    println("\tbic\t#%s,r0", num(~m));
    if (mem->bit_offset)
      println("\tash\t#%s,r0", num(mem->bit_offset));
    println("\tmov\t2(sp),r1");
    println("\tbic%s\t#%s,(r1)", b, num(m << mem->bit_offset));
    println("\tbis%s\tr0,(r1)", b);
    println("\tmov\t(sp)+,r0");
    println("\ttst\t(sp)+");
    depth--;
    bitfield_value(mem);
    return;
  }

  // a long unit: the mask in two words
  wide = true;
  uint32_t m = mem->bit_width == 32 ? 0xFFFFFFFF : ((uint32_t)1 << mem->bit_width) - 1;
  uint32_t mo = m << mem->bit_offset;
  println("\tmov\tr1,-(sp)");             // (the value of the expression)
  println("\tmov\tr0,-(sp)");
  println("\tbic\t#%s,r0", num(~(m >> 16)));
  println("\tbic\t#%s,r1", num(~(m & 0xFFFF)));
  if (mem->bit_offset)
    println("\tashc\t#%s,r0", num(mem->bit_offset));
  println("\tmov\t4(sp),r2");
  println("\tbic\t#%s,(r2)", num(mo >> 16));
  println("\tbic\t#%s,2(r2)", num(mo & 0xFFFF));
  println("\tbis\tr0,(r2)");
  println("\tbis\tr1,2(r2)");
  println("\tmov\t(sp)+,r0");
  println("\tmov\t(sp)+,r1");
  println("\ttst\t(sp)+");
  depth--;
  bitfield_value(mem);
}

// A binary operator on longs without R2-R4 (stage 5): the rhs as operands
// (lop) or on the stack as it is in memory; a shift by a constant as ASHC.
// False if it is not one of those (the multiplications and divisions, AND
// and XOR with a value, the shifts by a variable: gen_binary32, gen_shift).
static bool gen_binary_long(Node *node) {
  Node *l = node->lhs, *r = node->rhs;
  int64_t k;
  char *hi, *lo;
  if (!l || !r || !l->ty || !r->ty || !is_long(l->ty))
    return false;
  switch (node->kind) {
  case ND_SHL:
  case ND_SHR:
    if (!cfold(r, &k) || k < 0 || k > 31)
      return false;
    gen_expr(l);
    if (!k)
      return true;
    if (node->kind == ND_SHL) {
      println("\tashc\t#%s,r0", num(k));
    } else if (!l->ty->is_unsigned) {
      println("\tashc\t#%s,r0", num(-k));
    } else {                              // (one bit with a 0 in, the rest as signed)
      println("\tclc");
      println("\tror\tr0");
      println("\tror\tr1");
      if (k > 1)
        println("\tashc\t#%s,r0", num(-(k - 1)));
    }
    return true;
  case ND_BITXOR:
    // l ^ r: r on the stack, XOR'd from l's registers, popped
    if (!is_long(r->ty))
      return false;
    gen_expr(r);
    push_words(2);
    gen_expr(l);
    println("\txor\tr0,(sp)");
    println("\txor\tr1,2(sp)");
    println("\tmov\t(sp)+,r0");
    println("\tmov\t(sp)+,r1");
    depth -= 2;
    return true;
  case ND_ADD: case ND_SUB: case ND_BITOR: case ND_BITAND:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE:
    break;
  default:
    return false;
  }
  if (!is_long(r->ty))
    return false;
  if ((node->kind == ND_ADD || node->kind == ND_BITOR) && !lop(r, &hi, &lo) && lop(l, &hi, &lo)) {
    Node *x = l;
    l = r;
    r = x;
  }
  bool kc = cfold(r, &k);
  char *lh, *ll;
  if (node->kind == ND_BITAND && kc && lop(l, &lh, &ll)) {
    // (each word: 0 cleared, all ones moved, else moved and BIC)
    int h = (int16_t)(k >> 16), w = (int16_t)k;
    for (int i = 0; i < 2; i++) {
      int m = i ? w : h;
      char *src = i ? ll : lh, *reg = i ? "r1" : "r0";
      if (!m) {
        println("\tclr\t%s", reg);
        continue;
      }
      mov_word(src, reg);
      if (m != -1)
        println("\tbic\t#%s,%s", num((int16_t)~m), reg);
    }
    return true;
  }
  if (node->kind == ND_BITAND && !kc) {
    // l & r: r complemented on the stack, BIC'd from l
    gen_expr(r);
    println("\tcom\tr0");
    println("\tcom\tr1");
    push_words(2);
    gen_expr(l);
    println("\tbic\t(sp)+,r0");
    println("\tbic\t(sp)+,r1");
    depth -= 2;
    return true;
  }
  if (lop(r, &hi, &lo)) {
    gen_expr(l);
    gen_binary32(node, hi, lo, kc ? &k : NULL);
    return true;
  }
  if (node->kind != ND_BITAND) {
    gen_expr(r);
    push_words(2);
    gen_expr(l);
    gen_binary32(node, "(sp)", "2(sp)", NULL);
    drop(2);
    return true;
  }
  return false;
}

// A binary operator on long longs whose rhs needs no code (lop64), or a
// shift by a constant (stage 7). False if it is not one.
static bool gen_binary_llong(Node *node) {
  Node *l = node->lhs, *r = node->rhs;
  char *o[4];
  int64_t k;
  if (!l || !r || !l->ty || !r->ty || !is_llong(l->ty))
    return false;
  switch (node->kind) {
  case ND_SHL:
  case ND_SHR:
    if (!cfold(r, &k) || k < 0 || k > 63)
      return false;
    gen_expr(l);
    shift64(node->kind == ND_SHL, l->ty->is_unsigned, (int)k);
    return true;
  case ND_ADD: case ND_SUB: case ND_BITOR: case ND_BITAND: case ND_BITXOR:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE:
    break;
  default:
    return false;
  }
  if (!is_llong(r->ty))
    return false;
  bool comm = node->kind == ND_ADD || node->kind == ND_BITOR || node->kind == ND_BITAND ||
              node->kind == ND_BITXOR || node->kind == ND_EQ || node->kind == ND_NE;
  if (comm && !lop64(r, o) && lop64(l, o)) {
    Node *x = l;
    l = r;
    r = x;
  }
  if (!lop64(r, o))
    return false;
  bool kc = cfold(r, &k);
  gen_expr(l);
  wide = true;
  gen_binary64(node, o, kc ? &k : NULL);
  return true;
}

// Generate code for a given node.
static void gen_expr(Node *node) {
  int c, e;

  switch (node->kind) {
  case ND_NULL_EXPR:
    return;
  case ND_NUM: {
    int n = words(node->ty, node->tok);
    if (n == 4)
      wide = true;
    uint64_t v = const_bits(node);
    for (int i = 0; i < n; i++) {
      int64_t w = (int64_t)(v >> (16 * (n - 1 - i)));
      if ((int16_t)w == 0)
        println("\tclr\tr%d", i);
      else
        println("\tmov\t#%s,r%d", num(w), i);
    }
    return;
  }
  case ND_NEG:
    gen_expr(node->lhs);
    if (is_flonum(node->ty)) {              // the sign bit
      println("\tadd\t#100000,r0");
      return;
    }
    switch (words(node->ty, node->tok)) {
    case 1:
      println("\tneg\tr0");
      return;
    case 2:
      println("\tneg\tr0");
      println("\tneg\tr1");
      println("\tsbc\tr0");
      return;
    }
    for (int i = 0; i < 4; i++)
      println("\tcom\tr%d", i);
    println("\tadd\t#1,r3");
    println("\tadc\tr2");
    println("\tadc\tr1");
    println("\tadc\tr0");
    return;
  case ND_VAR:
  case ND_MEMBER:
  case ND_DEREF:
    if (opt_optimize && !(node->kind == ND_VAR && node->var->ty->kind == TY_VLA)) {
      char *o, *base;
      int off;
      if (is_word(node->ty) && (o = val_op(node))) {
        load_op(o);
        return;
      }
      if (is_byte(node->ty) && (o = lv_op(node))) {
        load_at(node->ty, o, 0);
        return;
      }
      if ((o = auto_op(node))) {
        load_at(node->ty, o, 0);
        return;
      }
      if (mem_base(node, &base, &off)) {
        load_at(node->ty, base, off);
      } else if ((is_word(node->ty) || is_byte(node->ty)) &&
                 !(node->kind == ND_MEMBER && node->member->is_bitfield)) {
        load_at(node->ty, addr_op(node), 0);    // (one operand: _a(r0) too)
      } else {
        off = addr_off(node);
        load_at(node->ty, "r0", off);
      }
      if (node->kind == ND_MEMBER && node->member->is_bitfield)
        bitfield_extract(node->member);
      return;
    }
    if (node->kind == ND_DEREF) {
      gen_expr(node->lhs);
      load(node->ty, node->tok);
      return;
    }
    gen_addr(node);
    load(node->ty, node->tok);
    if (node->kind == ND_MEMBER && node->member->is_bitfield)
      bitfield_extract(node->member);
    return;
  case ND_ADDR:
    gen_addr(node->lhs);
    return;
  case ND_ASSIGN:
    if (opt_optimize && !is_aggregate(node->ty) &&
        !(node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield)) {
      gen_assign(node, true);
      return;
    }
    gen_addr(node->lhs);
    push_word();
    gen_expr(node->rhs);
    if (node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield) {
      bitfield_store(node->lhs->member);
      return;
    }
    store(node->ty, node->tok);
    return;
  case ND_STMT_EXPR:
    // (its value: the last expression statement's)
    for (Node *n = node->body; n; n = n->next) {
      if (!n->next && n->kind == ND_EXPR_STMT)
        gen_expr(n->lhs);
      else
        gen_stmt(n);
    }
    return;
  case ND_COMMA:
    if (opt_optimize)
      gen_void(node->lhs);
    else
      gen_expr(node->lhs);
    gen_expr(node->rhs);
    return;
  case ND_CAST:
    gen_expr(node->lhs);
    // (a char loaded from memory to a char of the same sign: already extended
    // as it should be; not any char: chibicc types `c << n` as c's type, the
    // register holds the int)
    if (opt_optimize && is_byte(node->ty) && is_byte(node->lhs->ty) &&
        node->ty->kind != TY_BOOL && node->lhs->ty->kind != TY_BOOL &&
        node->ty->is_unsigned == node->lhs->ty->is_unsigned &&
        (node->lhs->kind == ND_VAR || node->lhs->kind == ND_MEMBER || node->lhs->kind == ND_DEREF) &&
        !(node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield))
      return;
    cast(node->lhs->ty, node->ty, node->tok);
    return;
  case ND_MEMZERO: {
    int off = node->var->offset, size = node->var->ty->size;
    bool w = off % 2 == 0 && size % 2 == 0;
    int n = w ? size / 2 : size;
    char *insn = w ? "clr" : "clrb";
    if (n <= 6) {
      for (int i = 0; i < n; i++)
        println("\t%s\t%s(r5)", insn, num(off + i * (w ? 2 : 1)));
    } else {
      c = count();
      println("\tmov\tr5,r1");
      println("\tadd\t#%s,r1", num(off));
      println("\tmov\t#%s,r0", num(n));
      println("L.c%d:", c);
      println("\t%s\t(r1)+", insn);
      println("\tsob\tr0,L.c%d", c);
    }
    return;
  }
  case ND_COND:
    c = count();
    e = count();
    if (opt_optimize) {
      gen_cond(node->cond, false, format("L.c%d", c));
      gen_expr(node->then);
      println("\tjbr\tL.c%d", e);
      println("L.c%d:", c);
      gen_expr(node->els);
      println("L.c%d:", e);
      return;
    }
    gen_expr(node->cond);
    cmp_zero(node->cond->ty, node->cond->tok);
    println("\tjeq\tL.c%d", c);
    gen_expr(node->then);
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", c);
    gen_expr(node->els);
    println("L.c%d:", e);
    return;
  case ND_NOT:
    if (opt_optimize) {
      cond_value(node);
      return;
    }
    gen_expr(node->lhs);
    cmp_zero(node->lhs->ty, node->lhs->tok);
    set_bool("jeq");
    return;
  case ND_BITNOT:
    gen_expr(node->lhs);
    for (int i = 0; i < words(node->ty, node->tok); i++)
      println("\tcom\tr%d", i);
    return;
  case ND_LOGAND:
    if (opt_optimize) {
      cond_value(node);
      return;
    }
    c = count();
    e = count();
    gen_expr(node->lhs);
    cmp_zero(node->lhs->ty, node->lhs->tok);
    println("\tjeq\tL.c%d", c);
    gen_expr(node->rhs);
    cmp_zero(node->rhs->ty, node->rhs->tok);
    println("\tjeq\tL.c%d", c);
    println("\tmov\t#1,r0");
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", c);
    println("\tclr\tr0");
    println("L.c%d:", e);
    return;
  case ND_LOGOR:
    if (opt_optimize) {
      cond_value(node);
      return;
    }
    c = count();
    e = count();
    gen_expr(node->lhs);
    cmp_zero(node->lhs->ty, node->lhs->tok);
    println("\tjne\tL.c%d", c);
    gen_expr(node->rhs);
    cmp_zero(node->rhs->ty, node->rhs->tok);
    println("\tjne\tL.c%d", c);
    println("\tclr\tr0");
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", c);
    println("\tmov\t#1,r0");
    println("L.c%d:", e);
    return;
  case ND_FUNCALL: {
    if (node->lhs->kind == ND_VAR && !strcmp(node->lhs->var->name, "alloca") && node->args &&
        !node->args->next) {
      // alloca(n): n bytes (made even) taken below SP; the words the code has
      // pushed (depth) go down with it, and the block is right above them
      gen_expr(node->args);
      alloca_used = true;
      println("\tinc\tr0");
      println("\tbic\t#1,r0");
      if (depth)
        println("\tmov\tsp,r1");
      println("\tsub\tr0,sp");
      println("\tmov\tsp,r0");
      for (int i = 0; i < depth; i++)
        println("\tmov\t(r1)+,(r0)+");
      return;
    }

    int bytes = push_args(node);
    if (node->lhs->kind == ND_VAR && node->lhs->var->is_lib) {
      call_lib(sym(node->lhs->var->name));  // ([GNU] a builtin: its .globl at the end)
    } else if (node->lhs->kind == ND_VAR && node->lhs->var->ty->kind == TY_FUNC) {
      println("\tjsr\tpc,%s", sym(node->lhs->var->name));
    } else {
      gen_expr(node->lhs);
      println("\tjsr\tpc,(r0)");
    }
    if (bytes == 2)
      println("\ttst\t(sp)+");
    else if (bytes == 4)
      println("\tcmp\t(sp)+,(sp)+");
    else if (bytes)
      println("\tadd\t#%s,sp", num(bytes));
    depth -= bytes / 2;

    // The result: a char extended; a structure, the buffer's address
    if (node->ret_buffer) {
      frame_addr(node->ret_buffer->offset);
      return;
    }
    switch (node->ty->kind) {
    case TY_VOID:
      return;
    case TY_BOOL:
      println("\tbic\t#177400,r0");
      return;
    case TY_CHAR:
      if (node->ty->is_unsigned)
        println("\tbic\t#177400,r0");
      else
        println("\tmovb\tr0,r0");
      return;
    }
    if (words(node->ty, node->tok) == 4)
      wide = true;                        // (R2, R3 of the result)
    return;
  }
  case ND_LABEL_VAL:
    println("\tmov\t#%s,r0", node->unique_label);
    return;
  case ND_DIVMOD:
    divmod_var = node->lhs;
    divmod_half = node->val;
    gen_expr(node->rhs);
    if (divmod_var)
      error_tok(node->tok, "internal error: a division without DIV");
    return;
  case ND_CAS:
  case ND_EXCH:
    error_tok(node->tok, "cc11: atomic operations are not supported yet");
  }

  // A constant (folded), x++, or a binary operator on words with operands
  if (opt_optimize) {
    char *o = val_op(node);
    if (o) {
      load_op(o);
      return;
    }
    if (gen_postinc(node))
      return;
    if (gen_binary_word(node))
      return;
  }

  if (opt_optimize && (gen_binary_long(node) || gen_binary_llong(node)))
    return;

  // A binary operator: the rhs on the stack, the lhs in registers. A
  // constant rhs goes on the stack after the lhs: nothing of this expression
  // waits on the stack while the lhs runs (setjmp(b) == 0, which longjmp
  // comes back to when the stack below has been used again)
  Node *k = fold_const(node->rhs);
  if (k && opt_optimize && node->kind != ND_SHL && node->kind != ND_SHR && !is_flonum(node->lhs->ty) &&
      words(node->lhs->ty, node->lhs->tok) == 2) {
    // (a long: its words into R2:R3, which gen_binary32 takes)
    gen_expr(node->lhs);
    wide = true;
    uint64_t v = const_bits(k);
    mov_word(format("#%s", num((int16_t)(v >> 16))), "r2");
    mov_word(format("#%s", num((int16_t)v)), "r3");
    gen_binary32(node, "r2", "r3", NULL);
    return;
  }
  if (k) {
    gen_expr(node->lhs);
    push_const(k);
  } else {
    gen_expr(node->rhs);
    push(node->rhs->ty, node->rhs->tok);
    gen_expr(node->lhs);
  }

  if (node->kind == ND_SHL || node->kind == ND_SHR) {
    gen_shift(node);
    return;
  }

  if (is_flonum(node->lhs->ty)) {
    gen_binary_float(node);
    return;
  }

  switch (words(node->lhs->ty, node->lhs->tok)) {
  case 1:
    pop("r1");
    gen_binary16(node);
    return;
  case 2:
    wide = true;
    pop("r2");
    pop("r3");
    gen_binary32(node, "r2", "r3", NULL);
    return;
  }
  wide = true;
  static char *STACK[] = {"(sp)", "2(sp)", "4(sp)", "6(sp)"};
  gen_binary64(node, STACK, NULL);
  println("\tadd\t#8.,sp");
  depth -= 4;
}

// The condition of a for loop is true on entry: its init sets a variable
// to a constant that the condition compares with a constant (i = 0; i < n)
static bool first_true(Node *node) {
  Node *in = node->init, *c = node->cond;
  if (in && in->kind == ND_BLOCK && in->body && !in->body->next)
    in = in->body;                        // (for (int i = 0; ...): a declaration)
  if (!in || in->kind != ND_EXPR_STMT || in->next || in->lhs->kind != ND_ASSIGN)
    return false;
  Node *as = in->lhs;
  int64_t k, m;
  if (as->lhs->kind != ND_VAR || !(is_word(as->ty) || is_byte(as->ty)) || !cfold(as->rhs, &k))
    return false;
  if (!(c->kind == ND_EQ || c->kind == ND_NE || c->kind == ND_LT || c->kind == ND_LE))
    return false;
  k = wrap(as->ty, k);
  Node *l = strip_casts(c->lhs), *r = strip_casts(c->rhs);
  bool left = l->kind == ND_VAR && l->var == as->lhs->var;
  bool right = r->kind == ND_VAR && r->var == as->lhs->var;
  if (left == right || !cfold(left ? c->rhs : c->lhs, &m))
    return false;
  // (the value as the comparison sees it: of its operands' type)
  Type *ct = c->lhs->ty;
  int64_t a = wrap(ct, left ? k : m), b = wrap(ct, left ? m : k);
  bool uns = ct->is_unsigned || ct->kind == TY_PTR;
  switch (c->kind) {
  case ND_EQ: return a == b;
  case ND_NE: return a != b;
  case ND_LT: return uns ? (uint64_t)a < (uint64_t)b : a < b;
  default: return uns ? (uint64_t)a <= (uint64_t)b : a <= b;
  }
}

// ---- The optimizer, stage 4: a switch on a word as a table of jumps, when
// that is smaller than the comparisons (3 words a case: cmp r0,#k; jeq):
//      sub #min,r0; cmp r0,#max-min; jhi default; asl r0; jmp @L.t(r0)
//  L.t: .word case, case... (default where no case is)
static bool gen_switch_table(Node *node) {
  if (!is_word(node->cond->ty))
    return false;
  int64_t lo = 0, hi = 0;
  int n = 0;
  for (Node *k = node->case_next; k; k = k->case_next) {
    if (k->begin != k->end)
      return false;                         // ([GNU] case ranges: the comparisons)
    int64_t v = (int16_t)k->begin;
    if (!n || v < lo)
      lo = v;
    if (!n || v > hi)
      hi = v;
    n++;
  }
  int64_t span = hi - lo + 1;
  if (n < 3 || span > 512)
    return false;
  int64_t table = (lo ? 2 : 0) + 2 + 1 + 1 + 2 + span;     // sub, cmp, jhi, asl, jmp, entries
  if (table >= 3 * n)
    return false;

  char *dflt = node->default_case ? node->default_case->label : node->brk_label;
  char **lab = calloc(span, sizeof(char *));
  for (Node *k = node->case_next; k; k = k->case_next) {
    int64_t i = (int16_t)k->begin - lo;
    if (!lab[i])                            // (the first one, as the comparisons would)
      lab[i] = k->label;
  }
  int t = count();
  gen_expr(node->cond);
  if (lo)
    println("\tsub\t#%s,r0", num(lo));
  println("\tcmp\tr0,#%s", num(span - 1));
  println("\tjhi\t%s", dflt);
  println("\tasl\tr0");
  println("\tjmp\t@L.t%d(r0)", t);
  println("L.t%d:", t);
  for (int64_t i = 0; i < span; i++)
    println("\t.word\t%s", lab[i] ? lab[i] : dflt);
  free(lab);
  gen_stmt(node->then);
  println("%s:", node->brk_label);
  return true;
}

static void gen_stmt(Node *node) {
  int c, e;

  // (a loop whose body declares VLAs: SP saved after its init, back at the
  // top of each turn (ND_SP_RESTORE) and after it, parse.c's vla_turns)
  if ((node->kind == ND_FOR || node->kind == ND_DO) && node->sp_save) {
    Node loop = *node;
    loop.sp_save = NULL;
    if (loop.init) {
      gen_stmt(loop.init);
      loop.init = NULL;
    }
    alloca_used = true;
    println("\tmov\tsp,%s", at("r5", node->sp_save->offset));
    gen_stmt(&loop);
    println("\tmov\t%s,sp", at("r5", node->sp_save->offset));
    return;
  }
  if (node->kind == ND_SP_RESTORE) {
    println("\tmov\t%s,sp", at("r5", node->sp_save->offset));
    return;
  }
  if (node->kind == ND_SP_SAVE) {       // (after a VLA: parse.c's vla_level)
    println("\tmov\tsp,%s", at("r5", node->sp_save->offset));
    return;
  }

  if (opt_optimize) {
    switch (node->kind) {
    case ND_IF:
      c = count();
      e = count();
      gen_cond(node->cond, false, format("L.c%d", c));
      gen_stmt(node->then);
      if (node->els)
        println("\tjbr\tL.c%d", e);
      println("L.c%d:", c);
      if (node->els) {
        gen_stmt(node->els);
        println("L.c%d:", e);
      }
      return;
    case ND_FOR: {
      c = count();
      if (node->init)
        gen_stmt(node->init);
      int64_t v;
      if (!node->cond || (cfold(node->cond, &v) && v)) {
        println("L.c%d:", c);
        gen_stmt(node->then);
        println("%s:", node->cont_label);
        if (node->inc)
          gen_void(node->inc);
        println("\tjbr\tL.c%d", c);
        println("%s:", node->brk_label);
        return;
      }
      int t = count();
      if (!first_true(node))
        println("\tjbr\tL.c%d", t);
      println("L.c%d:", c);
      gen_stmt(node->then);
      println("%s:", node->cont_label);
      if (node->inc)
        gen_void(node->inc);
      println("L.c%d:", t);
      gen_cond(node->cond, true, format("L.c%d", c));
      println("%s:", node->brk_label);
      return;
    }
    case ND_DO:
      c = count();
      println("L.c%d:", c);
      gen_stmt(node->then);
      println("%s:", node->cont_label);
      gen_cond(node->cond, true, format("L.c%d", c));
      println("%s:", node->brk_label);
      return;
    case ND_EXPR_STMT:
      gen_void(node->lhs);
      return;
    case ND_SWITCH:
      if (gen_switch_table(node))
        return;
      break;
    }
  }

  switch (node->kind) {
  case ND_IF:
    c = count();
    e = count();
    gen_expr(node->cond);
    cmp_zero(node->cond->ty, node->cond->tok);
    println("\tjeq\tL.c%d", c);
    gen_stmt(node->then);
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", c);
    if (node->els)
      gen_stmt(node->els);
    println("L.c%d:", e);
    return;
  case ND_FOR:
    c = count();
    if (node->init)
      gen_stmt(node->init);
    println("L.c%d:", c);
    if (node->cond) {
      gen_expr(node->cond);
      cmp_zero(node->cond->ty, node->cond->tok);
      println("\tjeq\t%s", node->brk_label);
    }
    gen_stmt(node->then);
    println("%s:", node->cont_label);
    if (node->inc)
      gen_expr(node->inc);
    println("\tjbr\tL.c%d", c);
    println("%s:", node->brk_label);
    return;
  case ND_DO:
    c = count();
    println("L.c%d:", c);
    gen_stmt(node->then);
    println("%s:", node->cont_label);
    gen_expr(node->cond);
    cmp_zero(node->cond->ty, node->cond->tok);
    println("\tjne\tL.c%d", c);
    println("%s:", node->brk_label);
    return;
  case ND_SWITCH: {
    gen_expr(node->cond);
    int n = words(node->cond->ty, node->cond->tok);

    for (Node *k = node->case_next; k; k = k->case_next) {
      if (k->begin == k->end) {
        // each word, from the highest: on to the next case if one differs
        int next = count();
        for (int i = 0; i < n; i++) {
          println("\tcmp\tr%d,#%s", i, num((int64_t)((uint64_t)k->begin >> (16 * (n - 1 - i)))));
          if (i < n - 1)
            println("\tjne\tL.c%d", next);
        }
        println("\tjeq\t%s", k->label);
        println("L.c%d:", next);
        continue;
      }

      // [GNU] Case ranges
      if (n > 1)
        error_tok(node->tok, "cc11: case ranges of long are not supported");
      println("\tmov\tr0,r1");
      println("\tsub\t#%s,r1", num(k->begin));
      println("\tcmp\tr1,#%s", num(k->end - k->begin));
      println("\tjlos\t%s", k->label);
    }

    if (node->default_case)
      println("\tjbr\t%s", node->default_case->label);

    println("\tjbr\t%s", node->brk_label);
    gen_stmt(node->then);
    println("%s:", node->brk_label);
    return;
  }
  case ND_CASE:
    println("%s:", node->label);
    gen_stmt(node->lhs);
    return;
  case ND_BLOCK:
    for (Node *n = node->body; n; n = n->next)
      gen_stmt(n);
    return;
  case ND_GOTO:
    println("\tjbr\t%s", node->unique_label);
    return;
  case ND_GOTO_EXPR:
    gen_expr(node->lhs);
    println("\tjmp\t(r0)");
    return;
  case ND_LABEL:
    println("%s:", node->unique_label);
    // (SP as it is here: a goto back frees VLAs; not if the function calls
    // alloca, whose blocks a label before them would free)
    if (node->sp_save && !own_alloca)
      println("\tmov\t%s,sp", at("r5", node->sp_save->offset));
    gen_stmt(node->lhs);
    return;
  case ND_RETURN:
    if (node->lhs) {
      gen_expr(node->lhs);
      Type *ty = node->lhs->ty;
      if (is_aggregate(ty)) {
        // Into the caller's buffer (the hidden pointer, the first argument)
        println("\tmov\t4(r5),r1");
        copy_mem(ty);
        println("\tmov\t4(r5),r0");
      }
    }
    if (depth)
      ret_deep = true;
    println("\tjbr\tL.c%d", ret_label);
    return;
  case ND_EXPR_STMT:
    gen_expr(node->lhs);
    return;
  case ND_ASM:
    println("\t%s", node->asm_str);
    return;
  }

  error_tok(node->tok, "invalid statement");
}

// The local variables a function's code uses (optimizing: the others take
// no room in its frame)
static HashMap used_locals;

static void mark_locals(Node *n) {
  for (; n; n = n->next) {
    if (n->var && n->var->is_local)
      hashmap_put2(&used_locals, (char *)&n->var, sizeof(Obj *), (void *)1);
    if (n->ret_buffer)
      hashmap_put2(&used_locals, (char *)&n->ret_buffer, sizeof(Obj *), (void *)1);
    if (n->sp_save)
      hashmap_put2(&used_locals, (char *)&n->sp_save, sizeof(Obj *), (void *)1);
    Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc, n->body, n->args,
                    n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i])
        mark_locals(kids[i]);
  }
}

// ---- The optimizer, stage 3 (docs/cc11.md section 4): locals in R2-R4.
// Only in a function without wider values (long long, float, double, and the
// operations on longs that use R2-R4: long_needs_regs), asm or setjmp; a word whose address is not taken,
// by its uses (more in loops and through it as a pointer), when it saves more
// than it costs (saving and restoring the register, loading a parameter).

typedef struct {
  int score;
  bool bad;
  bool seen;
  int lo, hi;                   // (the statements it is live in)
} RegUse;

static bool regs_ok;
static HashMap reg_uses;

static RegUse *reg_use_of(Obj *v) {
  char *key = calloc(1, sizeof(Obj *));
  memcpy(key, &v, sizeof(Obj *));
  RegUse *u = hashmap_get2(&reg_uses, key, sizeof(Obj *));
  if (!u) {
    u = calloc(1, sizeof(RegUse));
    hashmap_put2(&reg_uses, key, sizeof(Obj *), u);
  }
  return u;
}

// The code of a node on longs uses R2-R4 (gen_binary32 with registers,
// gen_shift, the library, a bitfield in a long): the others have operands
// (stage 5). A guess for alloc_regs: emit_text checks what the code did.
static bool long_needs_regs(Node *n) {
  Node *l = n->lhs, *r = n->rhs;
  int64_t k;
  char *hi, *lo;
  switch (n->kind) {
  case ND_MUL: case ND_DIV: case ND_MOD:
    return l->ty && is_long(l->ty);
  case ND_SHL: case ND_SHR:
    return l->ty && is_long(l->ty) && !(cfold(r, &k) && k >= 0 && k <= 31);
  case ND_MEMBER:
    return n->member->is_bitfield && n->member->ty->size > 2;
  }
  return false;
}

static void scan_regs(Node *n, int loop) {
  for (; n; n = n->next) {
    if (n->ty && (is_flonum(n->ty) || (is_integer(n->ty) && n->ty->size > 4)))
      regs_ok = false;
    if (long_needs_regs(n))
      regs_ok = false;
    switch (n->kind) {
    case ND_ASM:
      regs_ok = false;
      break;
    case ND_FUNCALL:
      if (n->lhs->kind == ND_VAR && strstr(n->lhs->var->name, "setjmp"))
        regs_ok = false;
      break;
    case ND_ADDR:
      if (n->lhs->kind == ND_VAR && n->lhs->var->is_local)
        reg_use_of(n->lhs->var)->bad = true;
      break;
    case ND_MEMZERO:
      if (n->var && n->var->is_local)
        reg_use_of(n->var)->bad = true;
      break;
    case ND_VAR:
      if (n->var->is_local)
        reg_use_of(n->var)->score += loop ? 4 : 1;
      break;
    case ND_DEREF:
    case ND_MEMBER: {
      // (through a pointer: more saved, (rN) and k(rN))
      Node *e = n->kind == ND_DEREF ? n->lhs : NULL;
      if (e && (e->kind == ND_ADD || e->kind == ND_SUB))
        e = e->lhs;
      if (e && e->kind == ND_CAST)
        e = e->lhs;
      if (e && e->kind == ND_VAR && e->var->is_local)
        reg_use_of(e->var)->score += loop ? 4 : 1;
      break;
    }
    }
    bool body = n->kind == ND_FOR || n->kind == ND_DO;
    Node *kids[] = {n->lhs, n->rhs, n->els, n->body, n->args, n->cas_addr, n->cas_old,
                    n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i])
        scan_regs(kids[i], loop);
    if (n->init)
      scan_regs(n->init, loop);
    if (n->cond)
      scan_regs(n->cond, loop + body);
    if (n->then)
      scan_regs(n->then, loop + body);
    if (n->inc)
      scan_regs(n->inc, loop + body);
  }
}

// Where each local is live, by statements (stage 8): from its first use to
// its last, and over a whole loop it is used in unless the loop's body
// declares it (a new one each turn). Two whose ranges do not meet can share
// a register. Uses in one statement are at one place (never shared there,
// nor in a statement expression, whose statements are its statement's); a
// goto (a loop the tree does not show) makes every range the whole function.
typedef struct Loop {
  int lo, hi, body_lo, body_hi;
  struct Loop *next;
} Loop;

static int live_pos;
static int live_frozen;         // (in a statement expression: one place)
static Loop *live_loops;
static bool live_goto;

static void live_use(Obj *v) {
  RegUse *u = reg_use_of(v);
  if (!u->seen) {
    u->seen = true;
    u->lo = u->hi = live_pos;
  } else {
    u->lo = MIN(u->lo, live_pos);
    u->hi = MAX(u->hi, live_pos);
  }
}

static void live_scan(Node *n) {
  for (; n; n = n->next) {
    switch (n->kind) {
    case ND_EXPR_STMT: case ND_RETURN: case ND_IF: case ND_FOR: case ND_DO: case ND_SWITCH:
    case ND_CASE: case ND_LABEL:
      if (!live_frozen)
        live_pos++;
      break;
    case ND_GOTO: case ND_GOTO_EXPR: case ND_LABEL_VAL:
      live_goto = true;
      break;
    case ND_VAR:
      if (n->var->is_local)
        live_use(n->var);
      break;
    case ND_MEMZERO:
      if (n->var && n->var->is_local)
        live_use(n->var);
      break;
    }
    int lo = live_pos;
    live_frozen += n->kind == ND_STMT_EXPR;
    Node *kids[] = {n->lhs, n->rhs, n->cond, n->init, n->then, n->els, n->inc, n->body, n->args,
                    n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i])
        live_scan(kids[i]);
    live_frozen -= n->kind == ND_STMT_EXPR;
    if (n->kind == ND_FOR || n->kind == ND_DO) {
      Loop *l = calloc(1, sizeof(Loop));
      *l = (Loop){lo, live_pos, n->body_lo, n->body_hi, live_loops};
      live_loops = l;
    }
  }
}

static void live_ranges(Obj *fn) {
  live_pos = 1;
  live_frozen = 0;
  live_loops = NULL;
  live_goto = false;
  live_scan(fn->body);
  for (Obj *var = fn->locals; var; var = var->next) {
    RegUse *u = hashmap_get2(&reg_uses, (char *)&var, sizeof(Obj *));
    if (!u)
      continue;
    if (var->offset > 0 || live_goto)     // (a parameter: live from the entry)
      u->lo = 0;
    if (live_goto)
      u->hi = live_pos + 1;
  }
  for (bool more = true; more;) {
    more = false;
    for (Loop *l = live_loops; l; l = l->next)
      for (Obj *var = fn->locals; var; var = var->next) {
        RegUse *u = hashmap_get2(&reg_uses, (char *)&var, sizeof(Obj *));
        if (!u || !u->seen || u->hi < l->lo || u->lo > l->hi || var->is_scratch ||
            (var->seq >= l->body_lo && var->seq <= l->body_hi))
          continue;
        if (u->lo > l->lo || u->hi < l->hi) {
          u->lo = MIN(u->lo, l->lo);
          u->hi = MAX(u->hi, l->hi);
          more = true;
        }
      }
  }
}

// R2-R4 for the locals (and parameters) of fn that earn them: by gain, each
// into a register already given whose locals are not live where it is, or
// into a new one if it saves more than the register costs
static void alloc_regs(Obj *fn) {
  static char *REGS[] = {"r2", "r3", "r4"};
  if (!opt_optimize || !fn->body)
    return;
  regs_ok = true;
  reg_uses = (HashMap){};
  scan_regs(fn->body, 0);
  if (!regs_ok)
    return;
  live_ranges(fn);
  int opened = 0;
  for (;;) {
    Obj *best = NULL;
    int best_gain = 0, best_reg = -1;
    for (Obj *var = fn->locals; var; var = var->next) {
      if (var->reg || !is_word(var->ty))
        continue;
      RegUse *u = hashmap_get2(&reg_uses, (char *)&var, sizeof(Obj *));
      if (!u || u->bad || !u->seen)
        continue;
      bool param = var->offset > 0;
      // (a register already given: free; a new one: saved and restored)
      int r = -1;
      for (int k = 0; k < opened && r < 0; k++) {
        bool meets = false;
        for (Obj *o = fn->locals; o && !meets; o = o->next) {
          if (o->reg != REGS[k])
            continue;
          RegUse *w = hashmap_get2(&reg_uses, (char *)&o, sizeof(Obj *));
          meets = !(w->hi < u->lo || u->hi < w->lo);
        }
        if (!meets)
          r = k;
      }
      int gain = r >= 0 ? u->score - (param ? 2 : 0) : u->score - (param ? 5 : 3);
      if (r < 0 && opened == 3)
        continue;
      if (gain > best_gain) {
        best = var;
        best_gain = gain;
        best_reg = r;
      }
    }
    if (!best)
      break;
    if (best_reg < 0)
      best_reg = opened++;
    best->reg = REGS[best_reg];
  }
}

// How many of R2-R4 fn keeps its locals in (they are given in that order)
static int regs_used(Obj *fn) {
  int n = 0;
  for (Obj *var = fn->locals; var; var = var->next)
    if (var->reg)
      n = MAX(n, var->reg[1] - '2' + 1);  // (shared: r2, r3, r4 given in order)
  return n;
}

// Assign offsets to the parameters (above R5) and the local variables (below)
// of fn, with or without locals in registers; `saved`: R2-R4 saved right
// below R5 with no locals in them (a function whose code uses them)
static void layout_fn(Obj *fn, bool regs, bool saved) {
  for (Obj *var = fn->locals; var; var = var->next) {
    var->offset = 0;
    var->reg = NULL;
  }
  int top = is_aggregate(fn->ty->return_ty) ? 6 : 4;
  for (Obj *var = fn->params; var; var = var->next) {
    var->offset = top;
    top += align_to(var->ty->size, 2);
  }
  if (regs)
    alloc_regs(fn);

  int bottom = saved ? 6 : 2 * regs_used(fn);   // (below the registers, if any)
  for (Obj *var = fn->locals; var; var = var->next) {
    if (var->offset)
      continue;
    if (opt_optimize && !hashmap_get2(&used_locals, (char *)&var, sizeof(Obj *)))
      continue;                           // (no code uses it)
    if (var->reg)
      continue;                           // (in a register)
    // (arrays at even addresses, as chibicc puts those of 16 bytes on 16)
    int align = var->ty->kind == TY_ARRAY && var->ty->size >= 2 ? 2 : var->align;
    bottom += var->ty->size;
    bottom = align_to(bottom, MAX(MIN(align, 2), 1));
    var->offset = -bottom;
  }

  fn->stack_size = align_to(bottom, 2);
}

static void assign_lvar_offsets(Obj *prog) {
  for (Obj *fn = prog; fn; fn = fn->next) {
    if (!fn->is_function)
      continue;
    if (opt_optimize && fn->body)
      mark_locals(fn->body);
    if (opt_optimize && fn->alloca_bottom)
      hashmap_put2(&used_locals, (char *)&fn->alloca_bottom, sizeof(Obj *), (void *)1);
    layout_fn(fn, true, false);
  }
}

// The anonymous data (string literals, __func__: "L.N") that the code or the
// other data refer to; the rest is not emitted (optimizing)
static HashMap used_data;

static void mark_used(Node *n) {
  for (; n; n = n->next) {
    if (n->var && !n->var->is_local)
      hashmap_put(&used_data, n->var->name, (void *)1);
    if (n->ret_buffer && !n->ret_buffer->is_local)
      hashmap_put(&used_data, n->ret_buffer->name, (void *)1);
    Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc, n->body, n->args,
                    n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i])
        mark_used(kids[i]);                 // (lists: bodies and arguments, through next)
  }
}

static bool data_used(Obj *var) {
  return !opt_optimize || strncmp(var->name, "L.", 2) || hashmap_get(&used_data, var->name);
}

static void find_used_data(Obj *prog) {
  for (Obj *var = prog; var; var = var->next) {
    if (var->is_function && var->is_definition && var->is_live)
      mark_used(var->body);
    for (Relocation *rel = var->rel; rel; rel = rel->next)
      hashmap_put(&used_data, *rel->label, (void *)1);
  }
}

static void emit_data(Obj *prog) {
  find_used_data(prog);
  for (Obj *var = prog; var; var = var->next) {
    if (var->is_function || !var->is_definition || !data_used(var))
      continue;

    if (!var->is_static)
      println("\t%s\t%s", var->is_weak ? ".weak" : ".globl", sym(var->name));

    // [GNU] section: the tables of constructors and destructors (crt0.s
    // starts and ends them; .init_array* and .fini_array*, as GCC's), no other
    char *psect = NULL;
    if (var->section) {
      if (!strncmp(var->section, ".init_array", 11))
        psect = "initarr";
      else if (!strncmp(var->section, ".fini_array", 11))
        psect = "finiarr";
      else
        error_tok(var->tok, "cc11: the section %s is not supported (only .init_array and .fini_array)",
                  var->section);
      if (!var->init_data)
        error_tok(var->tok, "cc11: a variable of the section %s needs a value", var->section);
    }

    // (no common symbols: a tentative definition is one in .bss)
    if (var->init_data) {
      if (psect)
        println("\t.psect\t%s, data", psect);
      else
        println("\t.data");
      if (var->align >= 2)
        println("\t.even");
      println("%s:", sym(var->name));

      Relocation *rel = var->rel;
      int pos = 0;
      while (pos < var->ty->size) {
        if (rel && rel->offset == pos) {
          println("\t.word\t%s%+d.", sym(*rel->label), (int)rel->addend);
          rel = rel->next;
          pos += 2;
          continue;
        }
        // Bytes, up to 16 a line, until the next relocation
        int end = MIN(var->ty->size, pos + 16);
        if (rel && rel->offset < end)
          end = rel->offset;
        fprintf(output_file, "\t.byte\t");
        for (int i = pos; i < end; i++)
          fprintf(output_file, "%s%d.", i > pos ? "," : "", (unsigned char)var->init_data[i]);
        fprintf(output_file, "\n");
        pos = end;
      }
      continue;
    }

    println("\t.bss");
    if (var->align >= 2)
      println("\t.even");
    println("%s:", sym(var->name));
    if (var->ty->size > 0)
      println("\t.blkb\t%d.", var->ty->size);
  }
}

// ---- The optimizer, stage 2 (docs/cc11.md section 4): peephole, on the
// lines of a function's body. A line is a label ("name:"), an instruction
// ("\top\ta,b") or anything else (a directive, asm: kept, and a barrier).

typedef struct {
  char op[16];
  char a[128];
  char b[128];
  int nargs;
} Insn;

static char *line_label(char *l) {
  if (!l || !l[0] || l[0] == '\t' || l[0] == ';')
    return NULL;
  size_t n = strlen(l);
  if (n < 2 || l[n - 1] != ':' || strchr(l, ' ') || strchr(l, '\t'))
    return NULL;
  return strndup(l, n - 1);
}

static bool parse_insn(char *l, Insn *in) {
  if (!l || l[0] != '\t')
    return false;
  char *p = l + 1;
  int i = 0;
  while (*p && *p != '\t' && *p != ' ') {
    if (i >= 15)
      return false;
    in->op[i++] = *p++;
  }
  in->op[i] = '\0';
  if (!i || in->op[0] == '.' || strchr(p, ';'))
    return false;
  while (*p == '\t' || *p == ' ')
    p++;
  in->a[0] = in->b[0] = '\0';
  in->nargs = 0;
  if (!*p)
    return true;
  char *c = strchr(p, ',');
  size_t la = c ? (size_t)(c - p) : strlen(p);
  if (la >= sizeof(in->a) || (c && strlen(c + 1) >= sizeof(in->b)) || (c && strchr(c + 1, ',')))
    return false;
  memcpy(in->a, p, la);
  in->a[la] = '\0';
  in->nargs = 1;
  if (c) {
    strcpy(in->b, c + 1);
    in->nargs = 2;
  }
  return true;
}

static char *OPPOSITE_JUMP[][2] = {
  {"jeq", "jne"}, {"jlt", "jge"}, {"jgt", "jle"}, {"jlo", "jhis"}, {"jhi", "jlos"},
  {"jmi", "jpl"}, {"jcs", "jcc"}, {"jvs", "jvc"}, {NULL, NULL}};

// The opposite of a conditional jump, or NULL if op is not one
static char *opposite_jump(char *op) {
  for (int i = 0; OPPOSITE_JUMP[i][0]; i++) {
    if (!strcmp(op, OPPOSITE_JUMP[i][0]))
      return OPPOSITE_JUMP[i][1];
    if (!strcmp(op, OPPOSITE_JUMP[i][1]))
      return OPPOSITE_JUMP[i][0];
  }
  return NULL;
}

static bool is_jump(Insn *in) {
  return in->nargs == 1 && (!strcmp(in->op, "jbr") || opposite_jump(in->op));
}

static bool in_list(char *op, char **list) {
  for (int i = 0; list[i]; i++)
    if (!strcmp(op, list[i]))
      return true;
  return false;
}

// An operand that is the same place each time it is used (no autoincrement
// or autodecrement)
static bool stable_operand(char *o) {
  size_t n = strlen(o);
  return n && !strstr(o, "-(") && o[n - 1] != '+';
}

// Whether operand o uses register r (as itself or for its address)
static bool uses_reg(char *o, char *r) {
  for (char *p = strstr(o, r); p; p = strstr(p + 1, r))
    if ((p == o || !isalnum((unsigned char)p[-1]) && p[-1] != '_' && p[-1] != '.') &&
        !isalnum((unsigned char)p[2]) && p[2] != '_' && p[2] != '.')
      return true;
  return false;
}

static bool is_reg(char *o) {
  return o[0] == 'r' && o[1] >= '0' && o[1] <= '5' && !o[2];
}

// The operand o with the register r named as `to` (where uses_reg finds it)
static char *rename_reg(char *o, char *r, char *to) {
  char buf[256];
  int n = 0;
  for (char *p = o; *p && n < (int)sizeof(buf) - 4;) {
    if (!strncmp(p, r, 2) && (p == o || (!isalnum((unsigned char)p[-1]) && p[-1] != '_' && p[-1] != '.')) &&
        !isalnum((unsigned char)p[2]) && p[2] != '_' && p[2] != '.') {
      buf[n++] = to[0];
      buf[n++] = to[1];
      p += 2;
    } else {
      buf[n++] = *p++;
    }
  }
  buf[n] = '\0';
  return format("%s", buf);
}

// The label an operand names, without #, @ and an offset (for the references)
static void note_refs(HashMap *refs, char *o) {
  while (*o == '#' || *o == '@')
    o++;
  char buf[128];
  int i = 0;
  while (*o && *o != '+' && *o != '(' && *o != '-' && i < 127)
    buf[i++] = *o++;
  buf[i] = '\0';
  if (i)
    hashmap_put(refs, strdup(buf), (void *)1);
}

typedef struct {
  char **v;
  int n;
} Lines;

static int next_line(Lines *L, int i) {
  for (i++; i < L->n && !L->v[i]; i++)
    ;
  return i;
}

static int prev_line(Lines *L, int i) {
  for (i--; i >= 0 && !L->v[i]; i--)
    ;
  return i;
}

// Whether label `name` is among the labels right after line i
static bool label_follows(Lines *L, int i, char *name) {
  for (int j = next_line(L, i); j < L->n; j = next_line(L, j)) {
    char *lb = line_label(L->v[j]);
    if (!lb)
      return false;
    if (!strcmp(lb, name))
      return true;
  }
  return false;
}

// The first instruction after label `name` (its line), or -1
static int after_label(Lines *L, char *name) {
  for (int i = 0; i < L->n; i++) {
    char *lb = L->v[i] ? line_label(L->v[i]) : NULL;
    if (lb && !strcmp(lb, name)) {
      int j = next_line(L, i);
      while (j < L->n && line_label(L->v[j]))
        j = next_line(L, j);
      return j < L->n ? j : -1;
    }
  }
  return -1;
}

// R0's value is not read from line k on, on every path (followed through
// jumps a few times): it is written first (mov, movb, clr, sxt into R0, or
// a call), not read. A return reads it (the result, unless the function is
// void); what is not understood, too.
static bool ret_void;                       // (the function's: no result)

static bool r0_dead(Lines *L, int k, int jumps) {
  static char *WRITES[] = {"mov", "movb", "clr", "sxt", NULL};
  for (int n = 0; k < L->n && n < 64; k = next_line(L, k), n++) {
    if (!L->v[k] || line_label(L->v[k]))
      continue;
    Insn in;
    if (!parse_insn(L->v[k], &in))
      return false;
    bool src = in.nargs == 2 && uses_reg(in.a, "r0");
    char *d = in.nargs == 2 ? in.b : in.nargs == 1 ? in.a : "";
    if (!strcmp(in.op, "jsr"))
      return !uses_reg(in.b, "r0");       // (R0 the result: written)
    if (!strcmp(in.op, "rts") || (!strcmp(in.op, "jmp") && !strncmp(in.a, "__cret", 6)))
      return ret_void;
    if (!strcmp(in.op, "jmp") || !strcmp(in.op, "halt"))
      return false;
    if (!strcmp(in.op, "jbr") || !strcmp(in.op, "br")) {
      int t = after_label(L, in.a);
      return jumps > 0 && t >= 0 && r0_dead(L, t, jumps - 1);
    }
    if (opposite_jump(in.op) && in.nargs == 1) {
      int t = after_label(L, in.a);
      if (!(jumps > 0 && t >= 0 && r0_dead(L, t, jumps - 1)))
        return false;
      continue;
    }
    if (in.op[0] == 'j' || !strcmp(in.op, "sob") || !strcmp(in.op, "emt") || !strcmp(in.op, "trap"))
      return false;
    if (src)
      return false;
    if (!strcmp(d, "r0") && in_list(in.op, WRITES))
      return true;
    if (uses_reg(d, "r0"))
      return false;                         // (read: as itself, or as a base)
  }
  return false;
}

static bool peephole_round(Lines *L) {
  bool changed = false;
  static char *SETS_NZV0[] = {"mov", "movb", "bis", "bisb", "bic", "bicb", "clr", "clrb", "com",
                              "comb", "xor", "tst", "tstb", NULL};
  static char *SETS_NZ[] = {"add", "sub", "inc", "incb", "dec", "decb", "neg", "negb", "adc",
                            "sbc", NULL};
  static char *SIGNED_JUMPS[] = {"jeq", "jne", "jlt", "jge", "jgt", "jle", "jmi", "jpl", NULL};
  static char *ZN_JUMPS[] = {"jeq", "jne", "jmi", "jpl", NULL};

  // The labels referred to (by jumps, and as values)
  HashMap refs = {};
  for (int i = 0; i < L->n; i++) {
    Insn in;
    if (L->v[i] && parse_insn(L->v[i], &in)) {
      if (in.nargs >= 1)
        note_refs(&refs, in.a);
      if (in.nargs == 2)
        note_refs(&refs, in.b);
    } else if (L->v[i] && !line_label(L->v[i])) {
      // (a line not understood: every word of it may be a reference)
      char *s = strdup(L->v[i]);
      for (char *t = strtok(s, " \t,#@()+-:;"); t; t = strtok(NULL, " \t,#@()+-:;"))
        hashmap_put(&refs, strdup(t), (void *)1);
    }
  }

  for (int i = 0; i < L->n; i++) {
    if (!L->v[i])
      continue;
    char *lb = line_label(L->v[i]);
    if (lb) {
      // a label no one uses (of ours: L.)
      if (!strncmp(lb, "L.", 2) && !hashmap_get(&refs, lb) && !hashmap_get(&used_data, lb)) {
        L->v[i] = NULL;
        changed = true;
      }
      continue;
    }
    Insn in;
    if (!parse_insn(L->v[i], &in))
      continue;
    int j = next_line(L, i);
    Insn nx;
    bool has_nx = j < L->n && parse_insn(L->v[j], &nx);

    // a jump to the next instruction
    if (is_jump(&in) && label_follows(L, i, in.a)) {
      L->v[i] = NULL;
      changed = true;
      continue;
    }

    // after a jump, until a label: never run
    if (!strcmp(in.op, "jbr") || !strcmp(in.op, "jmp") || !strcmp(in.op, "rts")) {
      while (j < L->n && parse_insn(L->v[j], &nx)) {
        L->v[j] = NULL;
        changed = true;
        j = next_line(L, j);
      }
      if (!strcmp(in.op, "jbr")) {
        // a jump to a jump: straight to its target
        int t = after_label(L, in.a);
        Insn ti;
        if (t >= 0 && parse_insn(L->v[t], &ti) && !strcmp(ti.op, "jbr") && strcmp(ti.a, in.a)) {
          L->v[i] = format("\tjbr\t%s", ti.a);
          changed = true;
        } else if (t >= 0 && parse_insn(L->v[t], &ti) && !strcmp(ti.op, "rts")) {
          L->v[i] = format("\trts\t%s", ti.a);    // (a jump to a return: the return)
          changed = true;
        }
      }
      continue;
    }

    if (opposite_jump(in.op) && in.nargs == 1) {
      // a conditional jump to a jump: straight to its target
      int t = after_label(L, in.a);
      Insn ti;
      if (t >= 0 && parse_insn(L->v[t], &ti) && !strcmp(ti.op, "jbr") && strcmp(ti.a, in.a)) {
        L->v[i] = format("\t%s\t%s", in.op, ti.a);
        changed = true;
        continue;
      }
      // jxx L1; jbr L2; L1: -> j(not xx) L2; L1:
      if (has_nx && !strcmp(nx.op, "jbr") && label_follows(L, j, in.a)) {
        L->v[i] = format("\t%s\t%s", opposite_jump(in.op), nx.a);
        L->v[j] = NULL;
        changed = true;
        continue;
      }
    }

    // tst after an instruction that left the same flags for the jump after it
    if ((!strcmp(in.op, "tst") || !strcmp(in.op, "tstb")) && in.nargs == 1 && has_nx &&
        stable_operand(in.a)) {
      int p = prev_line(L, i);
      Insn pi;
      if (p >= 0 && parse_insn(L->v[p], &pi) && pi.nargs >= 1) {
        char *dst = pi.nargs == 2 ? pi.b : pi.a;
        bool pbyte = pi.op[strlen(pi.op) - 1] == 'b' && strcmp(pi.op, "sub");
        bool tbyte = !strcmp(in.op, "tstb");
        bool same = !strcmp(dst, in.a) && (pbyte == tbyte || (pbyte && is_reg(dst) && !tbyte));
        bool ok = (in_list(pi.op, SETS_NZV0) && in_list(nx.op, SIGNED_JUMPS)) ||
                  (in_list(pi.op, SETS_NZ) && in_list(nx.op, ZN_JUMPS));
        // (a byte instruction into a register: only MOVB extends the sign, so
        // only Z is the word's after the others)
        if (pbyte && !tbyte && strcmp(pi.op, "movb") && strcmp(nx.op, "jeq") && strcmp(nx.op, "jne"))
          ok = false;
        if (same && ok && strcmp(pi.op, "tst") && strcmp(pi.op, "tstb")) {
          L->v[i] = NULL;
          changed = true;
          continue;
        }
      }
    }

    if (!strcmp(in.op, "mov") && in.nargs == 2) {
      if (!strcmp(in.a, in.b) && is_reg(in.a)) {   // mov rX,rX
        L->v[i] = NULL;
        changed = true;
        continue;
      }
      // mov X,r0; op Y,r0; mov r0,-(sp) -> mov X,-(sp); op Y,(sp) (op: add,
      // sub, bis, bic; &local as an argument), when R0 is not read after
      static char *ON_TOP[] = {"add", "sub", "bis", "bic", NULL};
      int j2 = has_nx ? next_line(L, j) : L->n;
      Insn n2;
      if (has_nx && !strcmp(in.b, "r0") && !uses_reg(in.a, "sp") && nx.nargs == 2 &&
          in_list(nx.op, ON_TOP) && !strcmp(nx.b, "r0") && !uses_reg(nx.a, "r0") &&
          !uses_reg(nx.a, "sp") && j2 < L->n && parse_insn(L->v[j2], &n2) && !strcmp(n2.op, "mov") &&
          !strcmp(n2.a, "r0") && !strcmp(n2.b, "-(sp)") && r0_dead(L, next_line(L, j2), 3)) {
        L->v[i] = format("\tmov\t%s,-(sp)", in.a);
        L->v[j] = format("\t%s\t%s,(sp)", nx.op, nx.a);
        L->v[j2] = NULL;
        changed = true;
        continue;
      }
      // mov X,r0; op r0,Y -> op X,Y (op: mov, add, sub, bis, bic, cmp, bit),
      // when R0 is not read after (a word less)
      static char *TAKES[] = {"mov", "add", "sub", "bis", "bic", "cmp", "bit", NULL};
      if (has_nx && nx.nargs == 2 && in_list(nx.op, TAKES) && !strcmp(in.b, "r0") &&
          !strcmp(nx.a, "r0") && !uses_reg(nx.b, "r0") && !uses_reg(in.a, "sp") &&
          strcmp(in.a, nx.b) && r0_dead(L, next_line(L, j), 3)) {
        // (not op X,X: mov r1,r0; mov r0,r1; sxt r0 needs N from a MOV)
        L->v[i] = format("\t%s\t%s,%s", nx.op, in.a, nx.b);
        L->v[j] = NULL;
        changed = true;
        continue;
      }
      if (has_nx && !strcmp(nx.op, "mov") && nx.nargs == 2) {
        // mov X,-(sp); mov (sp)+,rY -> mov X,rY
        if (!strcmp(in.b, "-(sp)") && !strcmp(nx.a, "(sp)+") && is_reg(nx.b) &&
            stable_operand(in.a)) {
          L->v[i] = strcmp(in.a, nx.b) ? format("\tmov\t%s,%s", in.a, nx.b) : NULL;
          L->v[j] = NULL;
          changed = true;
          continue;
        }
        // mov A,B; mov B,A: the second one does nothing (flags: the same value)
        if (!strcmp(in.a, nx.b) && !strcmp(in.b, nx.a) && stable_operand(in.a) &&
            stable_operand(in.b) && (is_reg(in.a) || is_reg(in.b)) &&
            !(is_reg(in.a) && !is_reg(in.b) && uses_reg(in.b, in.a)) &&
            !(is_reg(in.b) && !is_reg(in.a) && uses_reg(in.a, in.b))) {
          L->v[j] = NULL;
          changed = true;
          continue;
        }
        // mov X,rA; mov X,rA
        if (!strcmp(in.a, nx.a) && !strcmp(in.b, nx.b) && is_reg(in.b) && stable_operand(in.a) &&
            !uses_reg(in.a, in.b)) {
          L->v[j] = NULL;
          changed = true;
          continue;
        }
      }
    }
    // add #1,x -> inc x (and dec), when the next instruction does not read C
    // (INC and DEC leave it; ADD and SUB set it)
    if ((!strcmp(in.op, "add") || !strcmp(in.op, "sub")) && in.nargs == 2 &&
        (!strcmp(in.a, "#1.") || !strcmp(in.a, "#-1.") || !strcmp(in.a, "#1") ||
         !strcmp(in.a, "#-1"))) {
      static char *READS_C[] = {"adc", "adcb", "sbc", "sbcb", "rol", "rolb", "ror", "rorb", NULL};
      int f = j;
      while (f < L->n && line_label(L->v[f]))
        f = next_line(L, f);
      Insn fi;
      if (f < L->n && parse_insn(L->v[f], &fi) && !opposite_jump(fi.op) &&
          !in_list(fi.op, READS_C)) {
        bool up = (in.op[0] == 'a') == (in.a[1] != '-');
        L->v[i] = format("\t%s\t%s", up ? "inc" : "dec", in.b);
        changed = true;
        continue;
      }
    }
    // dec rN; jne L -> jsob rN,L (SOB, or DEC and JNE if it does not reach:
    // as11), when no flags of the DEC are read after it (SOB sets none)
    if (!strcmp(in.op, "dec") && is_reg(in.a) && has_nx && !strcmp(nx.op, "jne") && nx.nargs == 1) {
      int f = next_line(L, j);
      while (f < L->n && line_label(L->v[f]))
        f = next_line(L, f);
      int t = after_label(L, nx.a);
      Insn fi, ti;
      bool flags_after = (f < L->n && parse_insn(L->v[f], &fi) && opposite_jump(fi.op)) ||
                         (t >= 0 && parse_insn(L->v[t], &ti) && opposite_jump(ti.op)) || t < 0;
      if (!flags_after) {
        L->v[i] = format("\tjsob\t%s,%s", in.a, nx.a);
        L->v[j] = NULL;
        changed = true;
        continue;
      }
    }
    // mul X,r0; mov r1,r0; ... -> mul X,r0; ... with R1: the product (its
    // low word, in R1; or DIV's remainder) used where it is, through ADDs
    // and the like into its last use (a base: movb _a(r1),r0; a source: mov
    // r1,-(sp)), when R0 is written by that use or dead after it, and
    // nothing between reads R1 (free after a word's MUL or DIV)
    // (a DIV whose other result goes first into a local, ND_DIVMOD: mov r0,X
    // between, X without R0 or R1, and the quotient in R0 dead after it)
    int jm = j;
    Insn mx = nx;
    bool has_mx = has_nx;
    if (has_nx && !strcmp(in.op, "div") && !strcmp(nx.op, "mov") && nx.nargs == 2 &&
        !strcmp(nx.a, "r0") && !uses_reg(nx.b, "r0") && !uses_reg(nx.b, "r1")) {
      jm = next_line(L, j);
      has_mx = jm < L->n && parse_insn(L->v[jm], &mx);
    }
    if ((!strcmp(in.op, "mul") || !strcmp(in.op, "div")) && in.nargs == 2 && !strcmp(in.b, "r0") &&
        !uses_reg(in.a, "r1") &&
        has_mx && !strcmp(mx.op, "mov") && !strcmp(mx.a, "r1") && !strcmp(mx.b, "r0")) {
      static char *ARITH[] = {"add", "sub", "bis", "bic", "ash", NULL};
      static char *UNARY[] = {"inc", "dec", "asl", "asr", "neg", "com", NULL};
      int k = next_line(L, jm), c = -1;
      Insn ci;
      while (k < L->n && parse_insn(L->v[k], &ci)) {
        if (ci.nargs == 2 && !strcmp(ci.b, "r0") && in_list(ci.op, ARITH) && !uses_reg(ci.a, "r0") &&
            !uses_reg(ci.a, "r1")) {
          k = next_line(L, k);
          continue;
        }
        if (ci.nargs == 1 && !strcmp(ci.a, "r0") && in_list(ci.op, UNARY)) {
          k = next_line(L, k);
          continue;
        }
        c = k;
        break;
      }
      bool ok = false, wdst = false;
      if (c >= 0 && !is_jump(&ci) && strcmp(ci.op, "jsr") && strcmp(ci.op, "rts") &&
          !(ci.nargs >= 1 && uses_reg(ci.a, "r1")) && !(ci.nargs == 2 && uses_reg(ci.b, "r1"))) {
        // (the last use: R0 written by it, or read by it and dead after it)
        wdst = ci.nargs == 2 && !strcmp(ci.b, "r0") &&
               (!strcmp(ci.op, "mov") || !strcmp(ci.op, "movb")) && uses_reg(ci.a, "r0");
        if (wdst) {
          ok = true;
        } else if ((ci.nargs >= 1 && uses_reg(ci.a, "r0")) ||
                   (ci.nargs == 2 && uses_reg(ci.b, "r0") && strcmp(ci.b, "r0"))) {
          ok = !(ci.nargs == 2 && !strcmp(ci.b, "r0")) && !(ci.nargs == 1 && !strcmp(ci.a, "r0")) &&
               r0_dead(L, next_line(L, c), 3);
        }
      }
      if (ok) {
        for (int m = next_line(L, jm); m <= c; m = next_line(L, m)) {
          Insn mi;
          parse_insn(L->v[m], &mi);
          char *a = mi.nargs >= 1 ? rename_reg(mi.a, "r0", "r1") : NULL;
          char *b = mi.nargs == 2 ? (m == c && wdst ? mi.b : rename_reg(mi.b, "r0", "r1")) : NULL;
          L->v[m] = mi.nargs == 2 ? format("\t%s\t%s,%s", mi.op, a, b)
                                  : format("\t%s\t%s", mi.op, a);
        }
        L->v[jm] = NULL;
        changed = true;
        continue;
      }
    }
    // tst (sp)+; mov X,-(sp) -> mov X,(sp) (a word dropped, another pushed)
    if (!strcmp(in.op, "tst") && in.nargs == 1 && !strcmp(in.a, "(sp)+") && has_nx &&
        ((!strcmp(nx.op, "mov") && nx.nargs == 2 && !strcmp(nx.b, "-(sp)") && !strstr(nx.a, "sp")) ||
         (!strcmp(nx.op, "clr") && nx.nargs == 1 && !strcmp(nx.a, "-(sp)")))) {
      L->v[i] = nx.nargs == 2 ? format("\tmov\t%s,(sp)", nx.a) : "\tclr\t(sp)";
      L->v[j] = NULL;
      changed = true;
      continue;
    }
    if (!strcmp(in.op, "clr") && !strcmp(in.a, "-(sp)") && has_nx && !strcmp(nx.op, "mov") &&
        !strcmp(nx.a, "(sp)+") && is_reg(nx.b)) {
      L->v[i] = format("\tclr\t%s", nx.b);
      L->v[j] = NULL;
      changed = true;
      continue;
    }
  }

  // the lines removed out
  int k = 0;
  for (int i = 0; i < L->n; i++)
    if (L->v[i])
      L->v[k++] = L->v[i];
  L->n = k;
  return changed;
}

// The bytes a line takes off the stack after a call (tst (sp)+, cmp
// (sp)+,(sp)+, add #n,sp), or 0
static int stack_drop(char *l) {
  Insn in;
  if (!parse_insn(l, &in))
    return 0;
  if (!strcmp(in.op, "tst") && in.nargs == 1 && !strcmp(in.a, "(sp)+"))
    return 2;
  if (!strcmp(in.op, "cmp") && in.nargs == 2 && !strcmp(in.a, "(sp)+") && !strcmp(in.b, "(sp)+"))
    return 4;
  if (!strcmp(in.op, "add") && in.nargs == 2 && !strcmp(in.b, "sp") && in.a[0] == '#') {
    char *end;
    long v = strtol(in.a + 1, &end, 10);
    if (*end == '.' && !end[1] && v > 0 && v % 2 == 0)
      return (int)v;
  }
  return 0;
}

static char *stack_drop_line(int n) {
  return n == 2 ? "\ttst\t(sp)+" : n == 4 ? "\tcmp\t(sp)+,(sp)+" : format("\tadd\t#%s,sp", num(n));
}

// Words left on the stack after a call taken off later, with those of the
// next drop in the same straight code (once: f(a); g(b);), or not at all
// before the epilogue sets SP from R5. Only while nothing between reaches
// below what it pushed: no labels, jumps, SP as an operand but to push and
// pop, nor more pops than pushes; the later drop must take off all that was
// pushed since (or more: the words of both go at once), or the words it
// leaves would be taken off with the deferred ones.
static bool defer_pops(Lines *L) {
  bool changed = false;
  for (int i = 0; i < L->n; i++) {
    int n = L->v[i] ? stack_drop(L->v[i]) : 0;
    if (!n)
      continue;
    int bal = 0;                            // (words pushed since)
    for (int j = next_line(L, i); j < L->n; j = next_line(L, j)) {
      char *x = L->v[j];
      Insn in;
      if (!parse_insn(x, &in))
        break;                              // (a label, a directive)
      // (a drop that takes off all that was pushed since, or more: both at
      // once; one that takes off less leaves those words on top, over the
      // ones deferred: on)
      int m = stack_drop(x);
      if (m && m >= 2 * bal) {
        L->v[i] = NULL;
        L->v[j] = stack_drop_line(n + m);
        changed = true;
        break;
      }
      if (m) {
        bal -= m / 2;
        continue;
      }
      if ((!strcmp(in.op, "mov") && !strcmp(in.a, "r5") && !strcmp(in.b, "sp")) ||
          (!strcmp(in.op, "jmp") && !strncmp(in.a, "__cret", 6))) {
        L->v[i] = NULL;
        changed = true;
        break;
      }
      // (a call reads its arguments: all of them pushed since, as the drop
      // after it says)
      if (!strcmp(in.op, "jsr")) {
        int k = next_line(L, j);
        if (k < L->n && L->v[k] && stack_drop(L->v[k]) > 2 * bal)
          break;
      }
      if ((in.op[0] == 'j' && strcmp(in.op, "jsr")) || !strcmp(in.op, "rts") || !strcmp(in.op, "sob") ||
          !strcmp(in.op, "br") || !strcmp(in.op, "halt") || !strcmp(in.op, "emt") || !strcmp(in.op, "trap"))
        break;
      char *ops[2] = {in.a, in.b};
      bool bad = false;
      for (int k = 0; k < in.nargs; k++) {
        if (!strcmp(ops[k], "-(sp)"))
          bal++;
        else if (!strcmp(ops[k], "(sp)+"))
          bal--;
        else if (!strcmp(ops[k], "(sp)") && bal > 0)
          ;                                 // (the top word, pushed since)
        else if (uses_reg(ops[k], "sp"))
          bad = true;
      }
      if (bad || bal < 0)
        break;
    }
  }
  return changed;
}

// (the drops deferred once, in one pass from the start, when nothing more
// changes: a call is known to read the words its drop after it takes off,
// which a drop taken away or grown by an earlier pass would hide)
static void peephole(Lines *L) {
  for (int round = 0; round < 50 && peephole_round(L); round++)
    ;
  if (opt_optimize && defer_pops(L))
    for (int round = 0; round < 50 && peephole_round(L); round++)
      ;
}

// The body of a function, from its temporary file to the output (through
// the peephole when optimizing)
static void copy_body(FILE *body) {
  rewind(body);
  Lines L = {};
  int cap = 0;
  char *line = NULL;
  size_t len = 0;
  char buf[4096];
  while (fgets(buf, sizeof(buf), body)) {
    size_t n = strlen(buf);
    line = realloc(line, len + n + 1);
    memcpy(line + len, buf, n + 1);
    len += n;
    if (len && line[len - 1] == '\n') {
      line[len - 1] = '\0';
      if (L.n == cap) {
        cap = cap ? cap * 2 : 256;
        L.v = realloc(L.v, cap * sizeof(char *));
      }
      L.v[L.n++] = line;
      line = NULL;
      len = 0;
    }
  }
  if (line) {
    if (L.n == cap)
      L.v = realloc(L.v, (cap + 1) * sizeof(char *));
    L.v[L.n++] = line;
  }
  if (opt_optimize) {
    ret_void = current_fn->ty->return_ty->kind == TY_VOID;
    peephole(&L);
  }
  for (int i = 0; i < L.n; i++)
    fprintf(output_file, "%s\n", L.v[i]);
}

// The body has inline asm or calls setjmp
static bool asm_or_setjmp(Node *n) {
  for (; n; n = n->next) {
    if (n->kind == ND_ASM)
      return true;
    if (n->kind == ND_FUNCALL && n->lhs->kind == ND_VAR && strstr(n->lhs->var->name, "setjmp"))
      return true;
    Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc, n->body, n->args,
                    n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i] && asm_or_setjmp(kids[i]))
        return true;
  }
  return false;
}

// The body calls alloca itself (not the call of a VLA: x = alloca(size))
static bool calls_alloca(Node *n) {
  for (; n; n = n->next) {
    if (n->kind == ND_ASSIGN && n->lhs->kind == ND_VLA_PTR)
      continue;
    if (n->kind == ND_FUNCALL && n->lhs->kind == ND_VAR && !strcmp(n->lhs->var->name, "alloca"))
      return true;
    Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc, n->body, n->args,
                    n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
    for (int i = 0; i < (int)(sizeof(kids) / sizeof(kids[0])); i++)
      if (kids[i] && calls_alloca(kids[i]))
        return true;
  }
  return false;
}

// The code written so far into f names R5 (a parameter, a local, the frame);
// f is left at its end, to go on writing
static bool names_r5(FILE *f) {
  char line[512];
  bool r = false;
  rewind(f);
  while (!r && fgets(line, sizeof(line), f))
    if (line[0] != ';' && uses_reg(line, "r5"))
      r = true;
  fseek(f, 0, SEEK_END);
  return r;
}

static void emit_text(Obj *prog) {
  for (Obj *fn = prog; fn; fn = fn->next) {
    if (!fn->is_function || !fn->is_definition)
      continue;

    // No code is emitted for "static inline" functions
    // if no one is referencing them.
    if (!fn->is_live)
      continue;

    current_fn = fn;
    int n;
    bool ret64 = !is_aggregate(fn->ty->return_ty) && fn->ty->return_ty->kind != TY_VOID &&
                 words(fn->ty->return_ty, fn->body->tok) == 4;

    // The body first, into a temporary file: whether it needs R2-R4 (and so
    // saves them) is known at its end
    FILE *out = output_file;
    bool saved = false;
    // (a function with no locals on the stack nor in registers, no asm nor
    // setjmp, tried first without a frame: its parameters from SP)
    sp_params = opt_optimize && fn->stack_size == 0 && !regs_used(fn) && !asm_or_setjmp(fn->body);
    own_alloca = fn->alloca_bottom && calls_alloca(fn->body);
    for (;;) {
      ret_label = count();
      wide = false;
      ret_deep = false;
      alloca_used = false;
      n = fn->stack_size;
      output_file = tmpfile();
      if (!output_file)
        error("cc11: cannot create a temporary file");

      // (a function with VLAs: SP at its start, the level of its labels)
      if (fn->alloca_bottom) {
        alloca_used = true;
        println("\tmov\tsp,%s", at("r5", fn->alloca_bottom->offset));
      }
      gen_stmt(fn->body);
      assert(depth == 0);

      // (without a frame only if the code needs none: no R2-R4, no return
      // with words on the stack, R5 never named; again with one if not)
      if (sp_params && (wide || ret_deep || alloca_used || names_r5(output_file))) {
        fclose(output_file);
        sp_params = false;
        continue;
      }

      // (locals in registers, and the code used R2-R4 after all: again,
      // without them). Optimizing, a function that uses R2-R4 saves them
      // right below R5, as those with locals in them do, and returns through
      // __cret3: again too, with its locals below (not under a long long
      // result, which comes in R2 and R3)
      if (!(wide && (regs_used(fn) || (opt_optimize && !ret64 && !saved))))
        break;
      fclose(output_file);
      saved = opt_optimize && !ret64;
      layout_fn(fn, false, saved);
    }

    // [https://www.sigbus.info/n1570#5.1.2.2.3p1] The C spec defines
    // a special rule for the main function. Reaching the end of the
    // main function is equivalent to returning 0, even though the
    // behavior is undefined for the other functions.
    if (strcmp(fn->name, "main") == 0)
      println("\tclr\tr0");

    // Epilogue: R2-R4 back (not R2 and R3 under a long long result)
    println("L.c%d:", ret_label);
    // (locals in registers: R2 first, saved right below R5, given back by
    // libcc11's __cretN)
    int nregs = saved ? 3 : regs_used(fn);
    if (nregs) {
      char *cret = format("__cret%d", nregs);
      use_lib(cret);
      println("\tjmp\t%s", cret);
    }
    if (wide && !saved) {
      println("\tmov\t%s(r5),r4", num(-n - 6));
      if (!ret64) {
        println("\tmov\t%s(r5),r3", num(-n - 4));
        println("\tmov\t%s(r5),r2", num(-n - 2));
      }
    }
    // (nothing below R5, and every return with the stack as it came: SP is
    // R5; and if the body never names R5, no frame at all: mov r5,-(sp),
    // mov sp,r5 and mov (sp)+,r5 out)
    bool flat = opt_optimize && n == 0 && !nregs && !wide && !ret_deep && !alloca_used;
    bool frameless = flat && !names_r5(output_file);
    if (!flat)
      println("\tmov\tr5,sp");
    if (!frameless)
      println("\tmov\t(sp)+,r5");
    println("\trts\tpc");

    FILE *body = output_file;
    output_file = out;
    sp_params = false;

    // Prologue
    println("\t.text");
    if (!fn->is_static)
      println("\t%s\t%s", fn->is_weak ? ".weak" : ".globl", sym(fn->name));
    println("%s:", sym(fn->name));
    // (-Os: the frame and the registers by libcc11's __csvN, csv.s: 2 words)
    bool csv = opt_optimize && opt_size && nregs && !frameless;
    if (csv) {
      char *name = format("__csv%d", nregs);
      use_lib(name);
      println("\tjsr\tr5,%s", name);
    } else if (!frameless) {
      println("\tmov\tr5,-(sp)");
      println("\tmov\tsp,r5");
    }
    for (int r = 0; r < nregs && !csv; r++) // (the registers of locals, above them)
      println("\tmov\tr%d,-(sp)", 2 + r);
    if (n - 2 * nregs)
      println("\tsub\t#%s,sp", num(n - 2 * nregs));
    if (wide && !saved) {
      println("\tmov\tr2,-(sp)");
      println("\tmov\tr3,-(sp)");
      println("\tmov\tr4,-(sp)");
    }
    // (the parameters in registers, loaded)
    for (Obj *var = fn->params; var; var = var->next)
      if (var->reg)
        println("\tmov\t%s(r5),%s", num(var->offset), var->reg);

    copy_body(body);
    fclose(body);

    // [GNU] a constructor or a destructor: its address in the table that
    // crt0 (picolibc's __libc_init_array) or exit (__libc_fini_array) walks;
    // crt0 and crtend mark the start and the end of each
    if (fn->is_ctor || fn->is_dtor) {
      println("\t.psect\t%s, data", fn->is_ctor ? "initarr" : "finiarr");
      println("\t.word\t%s", sym(fn->name));
      println("\t.text");
    }
  }
}

void codegen(Obj *prog, FILE *out) {
  output_file = out;

  File **files = get_input_files();
  for (int i = 0; files[i]; i++)
    println("; cc11: %s", files[i]->name);

  // C names are case-sensitive: so are as11's symbols from here on (and an
  // object always, even of a source without code)
  println("\t.case");
  println("\t.text");

  // The externals: what is declared and not defined here (as11 takes an
  // undefined .globl as external; one that no instruction uses costs
  // nothing; [GNU] a weak one may stay undefined)
  for (Obj *var = prog; var; var = var->next)
    if (!var->is_definition && !var->is_static && !var->alias && !var->is_lib)
      println("\t%s\t%s", var->is_weak ? ".weak" : ".globl", sym(var->name));

  assign_lvar_offsets(prog);
  emit_data(prog);
  emit_text(prog);

  // [GNU] asm outside functions, as it is
  if (toplevel_asm.len)
    println("\t.text");
  for (int i = 0; i < toplevel_asm.len; i++)
    println("%s", toplevel_asm.data[i]);

  // [GNU] aliases: another name of a symbol of this file
  for (Obj *var = prog; var; var = var->next) {
    if (!var->alias)
      continue;
    if (!var->is_static)
      println("\t%s\t%s", var->is_weak ? ".weak" : ".globl", sym(var->name));
    println("%s = %s", sym(var->name), sym(var->alias));
  }

  // and libcc11's routines called
  for (int i = 0; i < nused_lib; i++)
    println("\t.globl\t%s", used_lib[i]);
}
