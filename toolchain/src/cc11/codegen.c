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
// float and double come with step 6c; alloca and variable-length arrays are
// refused.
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
static Obj *current_fn;
static int ret_label;
static bool wide;                   // the function needs R2-R4

static void gen_expr(Node *node);
static void gen_stmt(Node *node);
static void set_bool(char *br);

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
// $ and two hexadecimal digits: as11's symbols are ASCII)
static char *sym(char *name) {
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
  if (is_flonum(ty))
    error_tok(tok, "cc11: float and double come with step 6c");
  if (!is_integer(ty))
    return 1;
  return ty->size == 8 ? 4 : ty->size == 4 ? 2 : 1;
}

static void push_word(void) {
  println("\tmov\tr0,-(sp)");
  depth++;
}

static void pop(char *reg) {
  println("\tmov\t(sp)+,%s", reg);
  depth--;
}

// The value of R0... on the stack, as in memory
static void push(Type *ty, Token *tok) {
  int n = words(ty, tok);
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

// Compute the absolute address of a given node.
// It's an error if a given node does not reside in memory.
static void gen_addr(Node *node) {
  switch (node->kind) {
  case ND_VAR:
    if (node->var->ty->kind == TY_VLA)
      error_tok(node->tok, "cc11: variable-length arrays are not supported yet");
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
  case ND_VLA_PTR:
    error_tok(node->tok, "cc11: variable-length arrays are not supported yet");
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

// The flags of the value against 0 (Z), for jeq/jne; R0 may change
static void cmp_zero(Type *ty, Token *tok) {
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

// Convert the value in R0... from one type to another
static void cast(Type *from, Type *to, Token *tok) {
  if (to->kind == TY_VOID)
    return;

  if (to->kind == TY_BOOL) {
    cmp_zero(from, tok);
    set_bool("jne");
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
      println("\tjsr\tpc,__udiv");          // R0 / R1: quotient R0, remainder R1
    } else {
      println("\tmov\tr1,-(sp)");           // the divisor
      println("\tmov\tr0,r1");              // R0:R1 = the dividend, its sign extended
      println("\tsxt\tr0");
      println("\tdiv\t(sp)+,r0");
    }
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

// R0:R1 = R0:R1 op R2:R3, for longs
static void gen_binary32(Node *node) {
  bool uns = node->lhs->ty->is_unsigned;
  int t, f, e;

  switch (node->kind) {
  case ND_ADD:
    println("\tadd\tr3,r1");
    println("\tadc\tr0");
    println("\tadd\tr2,r0");
    return;
  case ND_SUB:
    println("\tsub\tr3,r1");
    println("\tsbc\tr0");
    println("\tsub\tr2,r0");
    return;
  case ND_MUL:
    println("\tjsr\tpc,__mul32");
    return;
  case ND_DIV:
    println("\tjsr\tpc,%s", node->ty->is_unsigned ? "__udiv32" : "__div32");
    return;
  case ND_MOD:
    println("\tjsr\tpc,%s", node->ty->is_unsigned ? "__umod32" : "__mod32");
    return;
  case ND_BITAND:
    println("\tcom\tr2");
    println("\tcom\tr3");
    println("\tbic\tr2,r0");
    println("\tbic\tr3,r1");
    return;
  case ND_BITOR:
    println("\tbis\tr2,r0");
    println("\tbis\tr3,r1");
    return;
  case ND_BITXOR:
    println("\txor\tr2,r0");
    println("\txor\tr3,r1");
    return;
  case ND_EQ:
  case ND_NE:
    f = count(), e = count();
    println("\tcmp\tr0,r2");
    println("\tjne\tL.c%d", f);
    println("\tcmp\tr1,r3");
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
    println("\tcmp\tr0,r2");
    println("\t%s\tL.c%d", uns ? "jlo" : "jlt", t);
    println("\t%s\tL.c%d", uns ? "jhi" : "jgt", f);
    println("\tcmp\tr1,r3");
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

// R0-R3 = R0-R3 op the value on the stack (the caller removes it), for long longs
static void gen_binary64(Node *node) {
  bool uns = node->lhs->ty->is_unsigned;
  int t, f, e;

  switch (node->kind) {
  case ND_ADD:
  case ND_SUB: {
    char *op = node->kind == ND_ADD ? "add" : "sub", *carry = node->kind == ND_ADD ? "adc" : "sbc";
    println("\t%s\t6(sp),r3", op);
    println("\t%s\tr2", carry);
    println("\t%s\tr1", carry);
    println("\t%s\tr0", carry);
    println("\t%s\t4(sp),r2", op);
    println("\t%s\tr1", carry);
    println("\t%s\tr0", carry);
    println("\t%s\t2(sp),r1", op);
    println("\t%s\tr0", carry);
    println("\t%s\t(sp),r0", op);
    return;
  }
  case ND_MUL:
    println("\tjsr\tpc,__mul64");
    return;
  case ND_DIV:
    println("\tjsr\tpc,%s", node->ty->is_unsigned ? "__udiv64" : "__div64");
    return;
  case ND_MOD:
    println("\tjsr\tpc,%s", node->ty->is_unsigned ? "__umod64" : "__mod64");
    return;
  case ND_BITAND:
  case ND_BITXOR:
    for (int i = 0; i < 4; i++) {
      println("\tmov\t%s(sp),r4", num(2 * i));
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
      println("\tbis\t%s(sp),r%d", num(2 * i), i);
    return;
  case ND_EQ:
  case ND_NE:
    f = count(), e = count();
    for (int i = 0; i < 4; i++) {
      println("\tcmp\tr%d,%s(sp)", i, num(2 * i));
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
      println("\tcmp\tr%d,%s(sp)", i, num(2 * i));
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
      if (mem->ty->is_unsigned)
        println("\tbic\t#%s,r0", num(~((1 << mem->bit_width) - 1)));
    }
    return;
  }

  // a long: through R0:R1
  if (left)
    println("\tashc\t#%s,r0", num(left));
  if (right) {
    println("\tashc\t#%s,r0", num(-right));
    if (mem->ty->is_unsigned) {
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

// Store R0 (or R0:R1) into the bitfield whose unit's address is on the stack;
// the value of the expression stays in R0 (R0:R1)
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
    for (int i = 0; i < n; i++) {
      int64_t w = (int64_t)((uint64_t)node->val >> (16 * (n - 1 - i)));
      if ((int16_t)w == 0)
        println("\tclr\tr%d", i);
      else
        println("\tmov\t#%s,r%d", num(w), i);
    }
    return;
  }
  case ND_NEG:
    gen_expr(node->lhs);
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
    gen_addr(node);
    load(node->ty, node->tok);
    return;
  case ND_MEMBER:
    gen_addr(node);
    load(node->ty, node->tok);
    if (node->member->is_bitfield)
      bitfield_extract(node->member);
    return;
  case ND_DEREF:
    gen_expr(node->lhs);
    load(node->ty, node->tok);
    return;
  case ND_ADDR:
    gen_addr(node->lhs);
    return;
  case ND_ASSIGN:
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
    for (Node *n = node->body; n; n = n->next)
      gen_stmt(n);
    return;
  case ND_COMMA:
    gen_expr(node->lhs);
    gen_expr(node->rhs);
    return;
  case ND_CAST:
    gen_expr(node->lhs);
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
    if (node->lhs->kind == ND_VAR && !strcmp(node->lhs->var->name, "alloca"))
      error_tok(node->tok, "cc11: alloca is not supported yet");

    int bytes = push_args(node);
    if (node->lhs->kind == ND_VAR && node->lhs->var->ty->kind == TY_FUNC) {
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
  case ND_CAS:
  case ND_EXCH:
    error_tok(node->tok, "cc11: atomic operations are not supported yet");
  }

  // A binary operator: the rhs on the stack, the lhs in registers
  gen_expr(node->rhs);
  push(node->rhs->ty, node->rhs->tok);
  gen_expr(node->lhs);

  if (node->kind == ND_SHL || node->kind == ND_SHR) {
    gen_shift(node);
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
    gen_binary32(node);
    return;
  }
  wide = true;
  gen_binary64(node);
  println("\tadd\t#8.,sp");
  depth -= 4;
}

static void gen_stmt(Node *node) {
  int c, e;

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

// Assign offsets to the parameters (above R5) and the local variables (below)
static void assign_lvar_offsets(Obj *prog) {
  for (Obj *fn = prog; fn; fn = fn->next) {
    if (!fn->is_function)
      continue;

    int top = is_aggregate(fn->ty->return_ty) ? 6 : 4;
    for (Obj *var = fn->params; var; var = var->next) {
      var->offset = top;
      top += align_to(var->ty->size, 2);
    }

    int bottom = 0;
    for (Obj *var = fn->locals; var; var = var->next) {
      if (var->offset)
        continue;
      // (arrays at even addresses, as chibicc puts those of 16 bytes on 16)
      int align = var->ty->kind == TY_ARRAY && var->ty->size >= 2 ? 2 : var->align;
      bottom += var->ty->size;
      bottom = align_to(bottom, MAX(MIN(align, 2), 1));
      var->offset = -bottom;
    }

    fn->stack_size = align_to(bottom, 2);
  }
}

static void emit_data(Obj *prog) {
  for (Obj *var = prog; var; var = var->next) {
    if (var->is_function || !var->is_definition)
      continue;

    if (!var->is_static)
      println("\t.globl\t%s", sym(var->name));

    // (no common symbols: a tentative definition is one in .bss)
    if (var->init_data) {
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

static void emit_text(Obj *prog) {
  for (Obj *fn = prog; fn; fn = fn->next) {
    if (!fn->is_function || !fn->is_definition)
      continue;

    // No code is emitted for "static inline" functions
    // if no one is referencing them.
    if (!fn->is_live)
      continue;

    current_fn = fn;
    ret_label = count();
    wide = false;
    int n = fn->stack_size;
    bool ret64 = !is_aggregate(fn->ty->return_ty) && fn->ty->return_ty->kind != TY_VOID &&
                 words(fn->ty->return_ty, fn->body->tok) == 4;

    // The body first, into a temporary file: whether it needs R2-R4 (and so
    // saves them) is known at its end
    FILE *out = output_file;
    output_file = tmpfile();
    if (!output_file)
      error("cc11: cannot create a temporary file");

    gen_stmt(fn->body);
    assert(depth == 0);

    // [https://www.sigbus.info/n1570#5.1.2.2.3p1] The C spec defines
    // a special rule for the main function. Reaching the end of the
    // main function is equivalent to returning 0, even though the
    // behavior is undefined for the other functions.
    if (strcmp(fn->name, "main") == 0)
      println("\tclr\tr0");

    // Epilogue: R2-R4 back (not R2 and R3 under a long long result)
    println("L.c%d:", ret_label);
    if (wide) {
      println("\tmov\t%s(r5),r4", num(-n - 6));
      if (!ret64) {
        println("\tmov\t%s(r5),r3", num(-n - 4));
        println("\tmov\t%s(r5),r2", num(-n - 2));
      }
    }
    println("\tmov\tr5,sp");
    println("\tmov\t(sp)+,r5");
    println("\trts\tpc");

    FILE *body = output_file;
    output_file = out;

    // Prologue
    println("\t.text");
    if (!fn->is_static)
      println("\t.globl\t%s", sym(fn->name));
    println("%s:", sym(fn->name));
    println("\tmov\tr5,-(sp)");
    println("\tmov\tsp,r5");
    if (n)
      println("\tsub\t#%s,sp", num(n));
    if (wide) {
      println("\tmov\tr2,-(sp)");
      println("\tmov\tr3,-(sp)");
      println("\tmov\tr4,-(sp)");
    }

    rewind(body);
    char buf[4096];
    size_t len;
    while ((len = fread(buf, 1, sizeof(buf), body)) > 0)
      fwrite(buf, 1, len, output_file);
    fclose(body);
  }
}

void codegen(Obj *prog, FILE *out) {
  output_file = out;

  File **files = get_input_files();
  for (int i = 0; files[i]; i++)
    println("; cc11: %s", files[i]->name);

  // C names are case-sensitive: so are as11's symbols from here on
  println("\t.case");

  // The externals: what is declared and not defined here, and libcc11's
  // routines (as11 takes an undefined .globl as external; one that no
  // instruction uses costs nothing)
  println("\t.globl\t__udiv, __mul32, __udiv32, __umod32, __div32, __mod32");
  println("\t.globl\t__mul64, __udiv64, __umod64, __div64, __mod64");
  for (Obj *var = prog; var; var = var->next)
    if (!var->is_definition && !var->is_static)
      println("\t.globl\t%s", sym(var->name));

  assign_lvar_offsets(prog);
  emit_data(prog);
  emit_text(prog);
}
