/* term.c - Host terminal and wall clock (Windows and POSIX) */
#include "term.h"

#ifdef _WIN32
#include <conio.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

static DWORD old_in, old_out;
static int raw_on;

int term_is_tty(void)
{
    /* _isatty is also true for NUL: only a console has a console mode */
    DWORD mode;
    return _isatty(_fileno(stdin)) && GetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), &mode);
}

void term_raw(int on)
{
    HANDLE hi = GetStdHandle(STD_INPUT_HANDLE), ho = GetStdHandle(STD_OUTPUT_HANDLE);
    if (on && !raw_on) {
        GetConsoleMode(hi, &old_in);
        GetConsoleMode(ho, &old_out);
        SetConsoleMode(hi, old_in & ~(DWORD)(ENABLE_ECHO_INPUT | ENABLE_LINE_INPUT |
                                             ENABLE_PROCESSED_INPUT));
        /* VT sequences on output (the console of the PDP-11 sends them as such) */
        SetConsoleMode(ho, old_out | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
        raw_on = 1;
    } else if (!on && raw_on) {
        SetConsoleMode(hi, old_in);
        SetConsoleMode(ho, old_out);
        raw_on = 0;
    }
}

int term_key(void)
{
    if (!_kbhit())
        return -1;
    int c = _getch();
    if (c == 0 || c == 0xE0) {          /* function and arrow keys: ignored */
        _getch();
        return -1;
    }
    return c & 0xFF;
}

uint64_t term_us(void)
{
    static LARGE_INTEGER f;
    LARGE_INTEGER t;
    if (!f.QuadPart)
        QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&t);
    return (uint64_t)(t.QuadPart / f.QuadPart) * 1000000u +
           (uint64_t)(t.QuadPart % f.QuadPart) * 1000000u / (uint64_t)f.QuadPart;
}

void term_sleep_us(uint64_t us)
{
    Sleep((DWORD)((us + 999) / 1000));
}

#else
#include <poll.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

static struct termios old_tio;
static int raw_on;

int term_is_tty(void)
{
    return isatty(0);
}

void term_raw(int on)
{
    if (on && !raw_on) {
        struct termios t;
        tcgetattr(0, &old_tio);
        t = old_tio;
        t.c_lflag &= ~(tcflag_t)(ICANON | ECHO | ISIG);
        t.c_iflag &= ~(tcflag_t)(ICRNL | IXON);
        t.c_cc[VMIN] = 0;
        t.c_cc[VTIME] = 0;
        tcsetattr(0, TCSANOW, &t);
        raw_on = 1;
    } else if (!on && raw_on) {
        tcsetattr(0, TCSANOW, &old_tio);
        raw_on = 0;
    }
}

int term_key(void)
{
    struct pollfd p = { 0, POLLIN, 0 };
    unsigned char c;
    if (poll(&p, 1, 0) > 0 && read(0, &c, 1) == 1)
        return c;
    return -1;
}

uint64_t term_us(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000u + (uint64_t)t.tv_nsec / 1000u;
}

void term_sleep_us(uint64_t us)
{
    struct timespec t = { (time_t)(us / 1000000u), (long)(us % 1000000u) * 1000 };
    nanosleep(&t, NULL);
}
#endif
