// main.c - cc11's driver (docs/cc11.md section 6).
//
// From chibicc's main.c (Rui Ueyama, MIT; NOTICE.md), rewritten for cc11:
// it compiles in this process (no "-cc1" child, no fork) one file with -E or
// -S; with -c or to an executable it runs itself with -S for each C source
// (chibicc's state is global), then as11 and ld11. Windows and Linux, as the
// other tools.
//
//   cc11 [-I dir] [-D name[=value]] [-U name] [-include file] [--board NAME]
//        [-E | -S | -c] [-O0 | -Os] [-o out] [--needs LIST] [--printf LEVEL] [-v] [--keep]
//        file.c file.s file.o lib.a... [--bank N file.c file.s file.o...]...
//
// The executable (.px, a.px by default) is crt0.o, the inputs, libc.a,
// libpico.a (picolibc), libsys.a, libcc11.a and crtend.o of
// build/<board>/cc11 (tools/cc11lib.py; tools/images.py builds them), the
// board tang9k by default; --printf chooses picolibc's printf and scanf
// (minimal, int by default, long: long long, float: double too); --bank N
// puts the code of the files after it in bank N (ld11's --bank: a program
// bigger than 56 KB; 0: resident again). The
// headers: the -I given, then the machine's (sw/cc11/include), the board's
// (sw/socs/<board>: updp11_soc.h), picolibc's (sw/cc11/picolibc) and cc11's
// (toolchain/src/cc11/include). The
// tools are next to cc11 (toolchain/build); the project's root is two levels
// above (or CC11_ROOT).
#include "chibicc.h"

char *cc11_self_path(char *argv0);              // spawn.c
int cc11_spawn(char **argv, int verbose);

StringArray include_paths;
bool opt_fcommon = true;
bool opt_fpic;
bool opt_optimize = true;                       // (docs/cc11.md section 4: -O0 off)
bool opt_size;                                  // (-Os: smaller, maybe slower: __csvN)

static StringArray opt_include;
static StringArray pass_args;                   // -I, -D, -U, -include as given (for the children)
static StringArray inputs;
static StringArray input_bank;                  // --bank: each input's ("0": resident)
static char *cur_bank = "0";
static bool opt_E, opt_S, opt_c, opt_v, opt_keep;
static char *opt_o;
static char *opt_board = "tang9k";
static char *opt_needs;
static char *opt_printf = "int";                // printf and scanf: minimal, int, long, float

char *base_file;
static char *output_file;

static void usage(int status) {
  fprintf(stderr,
          "usage: cc11 [-I dir] [-D name[=value]] [-U name] [-include file] [--board NAME]\n"
          "            [-E | -S | -c] [-O0 | -Os] [-o out] [--needs LIST] [--printf LEVEL] [-v] [--keep]\n"
          "            file.c file.s file.o lib.a... [--bank N file.c file.s file.o...]...\n");
  exit(status);
}

static void define(char *str) {
  char *eq = strchr(str, '=');
  if (eq)
    define_macro(strndup(str, eq - str), eq + 1);
  else
    define_macro(str, "1");
}

// The argument of an option: "-Idir" or "-I dir"
static char *opt_arg(int argc, char **argv, int *i, char *name) {
  size_t n = strlen(name);
  if (argv[*i][n])
    return argv[*i] + n;
  if (*i + 1 >= argc)
    usage(1);
  return argv[++*i];
}

static void parse_args(int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    char *a = argv[i];
    if (!strcmp(a, "--help"))
      usage(0);
    if (!strcmp(a, "-o")) {
      if (++i >= argc)
        usage(1);
      opt_o = argv[i];
    } else if (!strcmp(a, "-S")) {
      opt_S = true;
    } else if (!strcmp(a, "-E")) {
      opt_E = true;
    } else if (!strcmp(a, "-c")) {
      opt_c = true;
    } else if (!strcmp(a, "-v")) {
      opt_v = true;
    } else if (!strcmp(a, "--keep")) {
      opt_keep = true;
    } else if (!strcmp(a, "-O0") || !strcmp(a, "-O") || !strcmp(a, "-O1") || !strcmp(a, "-O2") ||
               !strcmp(a, "-Os")) {
      opt_optimize = strcmp(a, "-O0") != 0;   // (optimized by default: -O0 turns it off)
      opt_size = !strcmp(a, "-Os");
      strarray_push(&pass_args, a);
    } else if (!strcmp(a, "--board")) {
      if (++i >= argc)
        usage(1);
      opt_board = argv[i];
    } else if (!strcmp(a, "--printf")) {
      if (++i >= argc)
        usage(1);
      opt_printf = argv[i];
      if (strcmp(opt_printf, "minimal") && strcmp(opt_printf, "int") &&
          strcmp(opt_printf, "long") && strcmp(opt_printf, "float"))
        error("cc11: --printf: minimal, int, long or float");
    } else if (!strcmp(a, "--bank")) {
      if (++i >= argc)
        usage(1);
      cur_bank = argv[i];
    } else if (!strcmp(a, "--needs")) {
      if (++i >= argc)
        usage(1);
      opt_needs = argv[i];
    } else if (!strcmp(a, "-include")) {
      if (++i >= argc)
        usage(1);
      strarray_push(&opt_include, argv[i]);
      strarray_push(&pass_args, "-include");
      strarray_push(&pass_args, argv[i]);
    } else if (!strncmp(a, "-I", 2)) {
      char *v = opt_arg(argc, argv, &i, "-I");
      strarray_push(&include_paths, v);
      strarray_push(&pass_args, format("-I%s", v));
    } else if (!strncmp(a, "-D", 2)) {
      char *v = opt_arg(argc, argv, &i, "-D");
      define(v);
      strarray_push(&pass_args, format("-D%s", v));
    } else if (!strncmp(a, "-U", 2)) {
      char *v = opt_arg(argc, argv, &i, "-U");
      undef_macro(v);
      strarray_push(&pass_args, format("-U%s", v));
    } else if (a[0] == '-' && a[1]) {
      error("cc11: unknown option: %s", a);
    } else {
      strarray_push(&inputs, a);
      strarray_push(&input_bank, cur_bank);
    }
  }
  if (!inputs.len)
    error("cc11: no input file");
  if ((opt_E || opt_S) && inputs.len != 1)
    error("cc11: -E and -S take one source file");
  if (opt_c && opt_o && inputs.len != 1)
    error("cc11: -c with -o takes one file");
}

static FILE *open_file(char *path) {
  if (!path || strcmp(path, "-") == 0)
    return stdout;

  FILE *out = fopen(path, "w");
  if (!out)
    error("cannot open output file: %s: %s", path, strerror(errno));
  return out;
}

// "dir/x.c" -> "x" + extn
static char *replace_extn(char *tmpl, char *extn) {
  char *filename = basename(strdup(tmpl));
  char *dot = strrchr(filename, '.');
  if (dot)
    *dot = '\0';
  return format("%s%s", filename, extn);
}

static bool ends_with(char *s, char *suffix) {
  size_t n = strlen(s), m = strlen(suffix);
  return n >= m && !strcmp(s + n - m, suffix);
}

static void print_tokens(Token *tok) {
  FILE *out = open_file(output_file);

  int line = 1;
  for (; tok->kind != TK_EOF; tok = tok->next) {
    if (line > 1 && tok->at_bol)
      fprintf(out, "\n");
    if (tok->has_space && !tok->at_bol)
      fprintf(out, " ");
    fprintf(out, "%.*s", tok->len, tok->loc);
    line++;
  }
  fprintf(out, "\n");
  if (out != stdout)
    fclose(out);
}

static Token *must_tokenize_file(char *path) {
  Token *tok = tokenize_file(path);
  if (!tok)
    error("%s: %s", path, strerror(errno));
  return tok;
}

static Token *append_tokens(Token *tok1, Token *tok2) {
  if (!tok1 || tok1->kind == TK_EOF)
    return tok2;

  Token *t = tok1;
  while (t->next->kind != TK_EOF)
    t = t->next;
  t->next = tok2;
  return tok1;
}

bool file_exists(char *path) {
  struct stat st;
  return !stat(path, &st);
}

// -E or -S of one source, in this process
static int compile(char *input) {
  base_file = input;
  output_file = opt_o ? opt_o : opt_E ? "-" : replace_extn(base_file, ".s");

  Token *tok = NULL;

  // -include files, then the source
  for (int i = 0; i < opt_include.len; i++) {
    char *incl = opt_include.data[i];
    char *path = file_exists(incl) ? incl : search_include_paths(incl);
    if (!path)
      error("-include: %s: %s", incl, strerror(errno));
    tok = append_tokens(tok, must_tokenize_file(path));
  }
  tok = append_tokens(tok, must_tokenize_file(base_file));
  tok = preprocess(tok);

  if (opt_E) {
    print_tokens(tok);
    return 0;
  }

  Obj *prog = parse(tok);
  FILE *out = open_file(output_file);
  codegen(prog, out);
  if (out != stdout && fclose(out))
    error("%s: cannot write", output_file);
  return 0;
}

// ---- running the tools
static char *self, *tools_dir, *root;

static char *exe(char *name) {
#ifdef _WIN32
  return format("%s/%s.exe", tools_dir, name);
#else
  return format("%s/%s", tools_dir, name);
#endif
}

static void run(StringArray *args) {
  strarray_push(args, NULL);
  int r = cc11_spawn(args->data, opt_v);
  if (r != 0)
    exit(r < 0 ? 1 : r);
}

// The project's root and the tools' directory, from where cc11 is
static void find_dirs(char *argv0) {
  self = strdup(cc11_self_path(argv0));
  for (char *p = self; *p; p++)
    if (*p == '\\')
      *p = '/';
  tools_dir = dirname(strdup(self));
  char *env = getenv("CC11_ROOT");
  root = env && *env ? env : format("%s/../..", tools_dir);
}

// x.c -> x.o (its assembler next to it, a temporary file)
static void compile_object(char *src, char *obj, StringArray *temps) {
  char *s = format("%s.s", obj);
  StringArray a = {};
  strarray_push(&a, self);
  strarray_push(&a, "-S");
  for (int i = 0; i < pass_args.len; i++)
    strarray_push(&a, pass_args.data[i]);
  strarray_push(&a, "--board");
  strarray_push(&a, opt_board);
  strarray_push(&a, "-o");
  strarray_push(&a, s);
  strarray_push(&a, src);
  run(&a);
  strarray_push(temps, s);
  StringArray b = {};
  strarray_push(&b, exe("as11"));
  strarray_push(&b, "-o");
  strarray_push(&b, obj);
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/socs/%s", root, opt_board));
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/libsys", root));
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/include", root));
  strarray_push(&b, s);
  run(&b);
}

static void assemble_object(char *src, char *obj) {
  StringArray b = {};
  strarray_push(&b, exe("as11"));
  strarray_push(&b, "-o");
  strarray_push(&b, obj);
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/socs/%s", root, opt_board));
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/libsys", root));
  strarray_push(&b, "-I");
  strarray_push(&b, format("%s/sw/include", root));
  strarray_push(&b, src);
  run(&b);
}

int main(int argc, char **argv) {
  init_macros();
  find_dirs(argv[0]);
  parse_args(argc, argv);

  // The headers after the -I given: the machine's (updp11.h, libsys.h), the
  // board's, picolibc's (its configuration and its headers), then cc11's
  // (stddef.h, stdarg.h...)
  strarray_push(&include_paths, format("%s/sw/cc11/include", root));
  strarray_push(&include_paths, format("%s/sw/socs/%s", root, opt_board));
  strarray_push(&include_paths, format("%s/sw/cc11/picolibc", root));
  strarray_push(&include_paths, format("%s/sw/cc11/picolibc/libc/include", root));
  strarray_push(&include_paths, format("%s/toolchain/src/cc11/include", root));

  if (opt_E || opt_S)
    return compile(inputs.data[0]);

  // Objects: each source compiled (cc11 -S, as11) or assembled
  char *out = opt_o ? opt_o : "a.px";
  StringArray objs = {}, objs_bank = {}, temps = {};
  for (int i = 0; i < inputs.len; i++) {
    char *in = inputs.data[i];
    bool c = ends_with(in, ".c"), s = ends_with(in, ".s");
    if (!c && !s) {
      if (opt_c)
        error("cc11: -c: %s is not a source", in);
      strarray_push(&objs, in);                 // (an object or a library)
      strarray_push(&objs_bank, input_bank.data[i]);
      continue;
    }
    char *obj = opt_c ? (opt_o ? opt_o : replace_extn(in, ".o"))
                      : format("%s.%s", out, replace_extn(in, ".o"));
    if (c)
      compile_object(in, obj, &temps);
    else
      assemble_object(in, obj);
    strarray_push(&objs, obj);
    strarray_push(&objs_bank, input_bank.data[i]);
    if (!opt_c)
      strarray_push(&temps, obj);
  }

  if (!opt_c) {
    // The executable: crt0, the objects, the libraries, crtend
    char *lib = format("%s/build/%s/cc11", root, opt_board);
    if (!file_exists(format("%s/crt0.o", lib)))
      error("cc11: %s/crt0.o: no run-time for the board %s (python tools/cc11lib.py %s)", lib,
            opt_board, opt_board);
    StringArray a = {};
    strarray_push(&a, exe("ld11"));
    strarray_push(&a, "-o");
    strarray_push(&a, out);
    if (opt_needs) {
      strarray_push(&a, "--needs");
      strarray_push(&a, opt_needs);
    }
    // printf and scanf: picolibc's variant (its vfprintf, vfscanf: integers)
    char *v = !strcmp(opt_printf, "minimal") ? "m" : !strcmp(opt_printf, "long") ? "l"
              : !strcmp(opt_printf, "float") ? "d" : NULL;
    if (v) {
      strarray_push(&a, "--defsym");
      strarray_push(&a, format("_vfprintf=___%s_vfprintf", v));
      strarray_push(&a, "--defsym");
      strarray_push(&a, format("_vfscanf=___%s_vfscanf", v));
    }
    strarray_push(&a, format("%s/crt0.o", lib));
    char *bank = "0";
    for (int i = 0; i < objs.len; i++) {
      if (strcmp(objs_bank.data[i], bank)) {
        strarray_push(&a, "--bank");
        strarray_push(&a, bank = objs_bank.data[i]);
      }
      strarray_push(&a, objs.data[i]);
    }
    if (strcmp(bank, "0")) {                    // (the libraries are resident)
      strarray_push(&a, "--bank");
      strarray_push(&a, "0");
    }
    strarray_push(&a, format("%s/libc.a", lib));
    strarray_push(&a, format("%s/libpico.a", lib));
    strarray_push(&a, format("%s/libsys.a", lib));
    strarray_push(&a, format("%s/libcc11.a", lib));
    strarray_push(&a, format("%s/crtend.o", lib));
    run(&a);
  }

  if (!opt_keep)
    for (int i = 0; i < temps.len; i++)
      remove(temps.data[i]);
  return 0;
}
