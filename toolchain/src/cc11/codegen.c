// codegen.c - The code generator for the PDP-11 (docs/cc11.md section 4).
//
// Written for cc11 in place of chibicc's x86-64 one, keeping its shape (a
// stack machine: gen_expr leaves a value in R0, gen_addr an address; the
// intermediate values go on the stack) and the names of its functions.
// The output is as11 assembler (object mode: .text, .data, .bss, .globl).
//
// Step 6a: values of 1 and 2 bytes (char, short, int, pointers, enums),
// structures and unions (by address), arrays, calls; long, long long (6b)
// and float, double (6c) are refused with an error.
//
// The calling convention (docs/cc11.md section 3): arguments on the stack,
// the last pushed first (each a word or more); the caller removes them. The
// result in R0; a structure through a hidden pointer, pushed after the
// arguments (so it is the first one), its address back in R0. R0 and R1 are
// free, R2-R5 kept (this generator only uses R0, R1 and R5). The frame:
//
//      (args)    4(r5) up (6(r5) up with a hidden pointer at 4(r5))
//      return    2(r5)
//      old r5    0(r5)
//      locals    below r5
//
// A C name x is the symbol _x; the labels of the generator are "L.cN",
// those of the parser "L.N".
#include "chibicc.h"

static FILE *output_file;
static int depth;
static Obj *current_fn;
static int ret_label;

static void gen_expr(Node *node);
static void gen_stmt(Node *node);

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

static void push(void) {
  println("\tmov\tr0,-(sp)");
  depth++;
}

static void pop(char *reg) {
  println("\tmov\t(sp)+,%s", reg);
  depth--;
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

// The symbol of a global name: _x
static char *sym(char *name) {
  return format("_%s", name);
}

// Step 6a: only values of one or two bytes in registers
static void need_word(Type *ty, Token *tok) {
  if (is_flonum(ty))
    error_tok(tok, "cc11: float and double come with step 6c");
  if ((is_integer(ty) || ty->kind == TY_PTR) && ty->size > 2)
    error_tok(tok, "cc11: long and long long come with step 6b");
}

static bool is_aggregate(Type *ty) {
  return ty->kind == TY_STRUCT || ty->kind == TY_UNION;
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
  bool words = ty->align >= 2 && size % 2 == 0;
  int n = words ? size / 2 : size;
  char *insn = words ? "mov" : "movb";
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

  need_word(ty, tok);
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

// Store R0 to an address that the stack top is pointing to.
static void store(Type *ty, Token *tok) {
  pop("r1");

  if (is_aggregate(ty)) {
    copy_mem(ty);
    return;
  }

  need_word(ty, tok);
  if (ty->size == 1)
    println("\tmovb\tr0,(r1)");
  else
    println("\tmov\tr0,(r1)");
}

static void cmp_zero(Type *ty, Token *tok) {
  need_word(ty, tok);
  println("\ttst\tr0");
}

// Convert the value in R0 from one type to another
static void cast(Type *from, Type *to, Token *tok) {
  if (to->kind == TY_VOID)
    return;

  if (to->kind == TY_BOOL) {
    cmp_zero(from, tok);
    int c = count();
    println("\tjeq\tL.c%d", c);
    println("\tmov\t#1,r0");
    println("L.c%d:", c);
    return;
  }

  need_word(from, tok);
  need_word(to, tok);
  if (to->size == 1) {
    if (to->is_unsigned)
      println("\tbic\t#177400,r0");
    else
      println("\tmovb\tr0,r0");
  }
  // to two bytes: a char is already extended in the register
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
      need_word(arg->ty, arg->tok);
      push();
      bytes += 2;
    }
  }
  free(args);

  // A structure returned: the hidden pointer, as the first argument
  if (node->ret_buffer) {
    frame_addr(node->ret_buffer->offset);
    push();
    bytes += 2;
  }
  return bytes;
}

// R0 = R0 op R1 (the lhs in R0, the rhs in R1), for words
static void gen_binary(Node *node) {
  bool uns = node->lhs->ty->is_unsigned || node->lhs->ty->base;
  int c, e;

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
  case ND_LE: {
    char *br = node->kind == ND_EQ ? "jeq" : node->kind == ND_NE ? "jne"
             : node->kind == ND_LT ? (uns ? "jlo" : "jlt")
             : (uns ? "jlos" : "jle");
    c = count();
    e = count();
    println("\tcmp\tr0,r1");
    println("\t%s\tL.c%d", br, c);
    println("\tclr\tr0");
    println("\tjbr\tL.c%d", e);
    println("L.c%d:", c);
    println("\tmov\t#1,r0");
    println("L.c%d:", e);
    return;
  }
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

// Generate code for a given node.
static void gen_expr(Node *node) {
  int c, e;

  switch (node->kind) {
  case ND_NULL_EXPR:
    return;
  case ND_NUM:
    need_word(node->ty, node->tok);
    if ((int16_t)node->val == 0)
      println("\tclr\tr0");
    else
      println("\tmov\t#%s,r0", num(node->val));
    return;
  case ND_NEG:
    gen_expr(node->lhs);
    need_word(node->ty, node->tok);
    println("\tneg\tr0");
    return;
  case ND_VAR:
    gen_addr(node);
    load(node->ty, node->tok);
    return;
  case ND_MEMBER: {
    gen_addr(node);
    load(node->ty, node->tok);

    // A bitfield: to the top of the word, then down, with its sign or not
    Member *mem = node->member;
    if (mem->is_bitfield) {
      int left = 16 - mem->bit_width - mem->bit_offset;
      int right = 16 - mem->bit_width;
      if (left)
        println("\tash\t#%s,r0", num(left));
      if (right) {
        println("\tash\t#%s,r0", num(-right));
        if (mem->ty->is_unsigned)
          println("\tbic\t#%s,r0", num(~((1 << mem->bit_width) - 1)));
      }
    }
    return;
  }
  case ND_DEREF:
    gen_expr(node->lhs);
    load(node->ty, node->tok);
    return;
  case ND_ADDR:
    gen_addr(node->lhs);
    return;
  case ND_ASSIGN:
    gen_addr(node->lhs);
    push();
    gen_expr(node->rhs);

    if (node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield) {
      // A bitfield: its bits of R0, into the word (or byte) in memory
      Member *mem = node->lhs->member;
      int m = (1 << mem->bit_width) - 1;
      char *b = mem->ty->size == 1 ? "b" : "";
      println("\tmov\tr0,-(sp)");           // (the value of the expression)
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
    bool words = off % 2 == 0 && size % 2 == 0;
    int n = words ? size / 2 : size;
    char *insn = words ? "clr" : "clrb";
    if (n <= 6) {
      for (int i = 0; i < n; i++)
        println("\t%s\t%s(r5)", insn, num(off + i * (words ? 2 : 1)));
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
    c = count();
    println("\tjeq\tL.c%d", c);             // 0 -> 1, the rest -> 0
    println("\tmov\t#-1,r0");
    println("L.c%d:", c);
    println("\tinc\tr0");
    return;
  case ND_BITNOT:
    gen_expr(node->lhs);
    need_word(node->ty, node->tok);
    println("\tcom\tr0");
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
    need_word(node->ty, node->tok);
    return;
  }
  case ND_LABEL_VAL:
    println("\tmov\t#%s,r0", node->unique_label);
    return;
  case ND_CAS:
  case ND_EXCH:
    error_tok(node->tok, "cc11: atomic operations are not supported yet");
  }

  // A binary operator: the rhs on the stack, the lhs in R0
  need_word(node->lhs->ty, node->lhs->tok);
  need_word(node->rhs->ty, node->rhs->tok);
  gen_expr(node->rhs);
  push();
  gen_expr(node->lhs);
  pop("r1");
  gen_binary(node);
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
  case ND_SWITCH:
    gen_expr(node->cond);
    need_word(node->cond->ty, node->cond->tok);

    for (Node *n = node->case_next; n; n = n->case_next) {
      if (n->begin == n->end) {
        println("\tcmp\tr0,#%s", num(n->begin));
        println("\tjeq\t%s", n->label);
        continue;
      }

      // [GNU] Case ranges
      println("\tmov\tr0,r1");
      println("\tsub\t#%s,r1", num(n->begin));
      println("\tcmp\tr1,#%s", num(n->end - n->begin));
      println("\tjlos\t%s", n->label);
    }

    if (node->default_case)
      println("\tjbr\t%s", node->default_case->label);

    println("\tjbr\t%s", node->brk_label);
    gen_stmt(node->then);
    println("%s:", node->brk_label);
    return;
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
      } else if (ty->kind != TY_VOID) {
        need_word(ty, node->lhs->tok);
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
      bottom += var->ty->size;
      bottom = align_to(bottom, MIN(var->align, 2));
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

    need_word(fn->ty->return_ty, fn->name ? fn->body->tok : NULL);

    println("\t.text");
    if (!fn->is_static)
      println("\t.globl\t%s", sym(fn->name));
    println("%s:", sym(fn->name));
    current_fn = fn;
    ret_label = count();

    // Prologue
    println("\tmov\tr5,-(sp)");
    println("\tmov\tsp,r5");
    if (fn->stack_size)
      println("\tsub\t#%s,sp", num(fn->stack_size));

    // Emit code
    gen_stmt(fn->body);
    assert(depth == 0);

    // [https://www.sigbus.info/n1570#5.1.2.2.3p1] The C spec defines
    // a special rule for the main function. Reaching the end of the
    // main function is equivalent to returning 0, even though the
    // behavior is undefined for the other functions.
    if (strcmp(fn->name, "main") == 0)
      println("\tclr\tr0");

    // Epilogue
    println("L.c%d:", ret_label);
    println("\tmov\tr5,sp");
    println("\tmov\t(sp)+,r5");
    println("\trts\tpc");
  }
}

void codegen(Obj *prog, FILE *out) {
  output_file = out;

  File **files = get_input_files();
  for (int i = 0; files[i]; i++)
    println("; cc11: %s", files[i]->name);

  // The externals: what is declared and not defined here, and libcc11's
  // routines (as11 takes an undefined .globl as external; one that no
  // instruction uses costs nothing)
  println("\t.globl\t__udiv");
  for (Obj *var = prog; var; var = var->next)
    if (!var->is_definition && !var->is_static)
      println("\t.globl\t%s", sym(var->name));

  assign_lvar_offsets(prog);
  emit_data(prog);
  emit_text(prog);
}
