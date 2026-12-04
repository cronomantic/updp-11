// spawn.c - cc11: running the other tools (as11, ld11, cc11 itself) and
// finding where cc11 is, on Windows and Linux (docs/cc11.md section 6).
// Apart from main.c: windows.h does not mix with chibicc.h.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <process.h>
#include <windows.h>
#else
#include <sys/wait.h>
#include <unistd.h>
#endif

// The path of cc11's executable (argv[0] if the system does not say)
char *cc11_self_path(char *argv0) {
  static char buf[4096];
#ifdef _WIN32
  DWORD n = GetModuleFileNameA(NULL, buf, sizeof(buf));
  if (n > 0 && n < sizeof(buf))
    return buf;
#else
  ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
  if (n > 0) {
    buf[n] = 0;
    return buf;
  }
#endif
  return argv0;
}

// Run argv (argv[0] the program's path) and wait: its exit status, or -1
int cc11_spawn(char **argv, int verbose) {
  if (verbose) {
    for (char **a = argv; *a; a++)
      fprintf(stderr, "%s%s", a == argv ? "" : " ", *a);
    fprintf(stderr, "\n");
  }
#ifdef _WIN32
  // (_spawnv joins the arguments with spaces: quote those that have any)
  int n = 0;
  while (argv[n])
    n++;
  char **q = calloc(n + 1, sizeof(char *));
  for (int i = 0; i < n; i++) {
    if (!strpbrk(argv[i], " \t\"")) {
      q[i] = argv[i];
      continue;
    }
    char *s = malloc(strlen(argv[i]) * 2 + 3), *p = s;
    *p++ = '"';
    for (char *c = argv[i]; *c; c++) {
      if (*c == '"')
        *p++ = '\\';
      *p++ = *c;
    }
    *p++ = '"';
    *p = 0;
    q[i] = s;
  }
  intptr_t r = _spawnv(_P_WAIT, argv[0], (const char *const *)q);
  return r < 0 ? -1 : (int)r;
#else
  pid_t pid = fork();
  if (pid < 0)
    return -1;
  if (pid == 0) {
    execv(argv[0], argv);
    perror(argv[0]);
    _exit(127);
  }
  int status;
  if (waitpid(pid, &status, 0) < 0)
    return -1;
  return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
#endif
}
