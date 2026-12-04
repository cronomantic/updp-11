// main.c - cc11's driver (docs/cc11.md section 6).
//
// From chibicc's main.c (Rui Ueyama, MIT; NOTICE.md), rewritten for cc11:
// it compiles in this process (no "-cc1" child, no fork), and does not run the
// GNU assembler or linker. For now (step 6a) it preprocesses (-E) or compiles
// to as11 assembler (-S); objects and executables (running as11 and ld11)
// come with step 6d. Windows and Linux, as the other tools.
//
//   cc11 [-I dir] [-D name[=value]] [-U name] [-include file] [-E | -S]
//        [-o out] file.c
#include "chibicc.h"

StringArray include_paths;
bool opt_fcommon = true;
bool opt_fpic;

static StringArray opt_include;
static bool opt_E;
static bool opt_S;
static char *opt_o;

char *base_file;
static char *output_file;

static void usage(int status) {
  fprintf(stderr, "usage: cc11 [-I dir] [-D name[=value]] [-U name] [-include file]\n"
                  "            [-E | -S] [-o out] file.c\n");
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
    } else if (!strcmp(a, "-include")) {
      if (++i >= argc)
        usage(1);
      strarray_push(&opt_include, argv[i]);
    } else if (!strncmp(a, "-I", 2)) {
      strarray_push(&include_paths, opt_arg(argc, argv, &i, "-I"));
    } else if (!strncmp(a, "-D", 2)) {
      define(opt_arg(argc, argv, &i, "-D"));
    } else if (!strncmp(a, "-U", 2)) {
      undef_macro(opt_arg(argc, argv, &i, "-U"));
    } else if (!strcmp(a, "-c")) {
      error("cc11: -c: objects come with step 6d (use -S and as11 -o)");
    } else if (a[0] == '-' && a[1]) {
      error("cc11: unknown option: %s", a);
    } else {
      if (base_file)
        error("cc11: one source file at a time");
      base_file = a;
    }
  }
  if (!base_file)
    error("cc11: no input file");
  if (!opt_E && !opt_S)
    error("cc11: -S or -E (objects and executables come with step 6d)");
}

static FILE *open_file(char *path) {
  if (!path || strcmp(path, "-") == 0)
    return stdout;

  FILE *out = fopen(path, "w");
  if (!out)
    error("cannot open output file: %s: %s", path, strerror(errno));
  return out;
}

// "dir/x.c" -> "x.s"
static char *replace_extn(char *tmpl, char *extn) {
  char *filename = basename(strdup(tmpl));
  char *dot = strrchr(filename, '.');
  if (dot)
    *dot = '\0';
  return format("%s%s", filename, extn);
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

int main(int argc, char **argv) {
  init_macros();
  parse_args(argc, argv);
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
