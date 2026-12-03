/* profile.c - Machine profiles: a machine file and its compiled images (profile.h) */
#include "profile.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "config.h"

#ifdef _WIN32
#include <direct.h>
#include <windows.h>
#define MKDIR(p) _mkdir(p)
#else
#include <unistd.h>
#define MKDIR(p) mkdir(p, 0777)
#endif

#define FLASH_BYTES (16ul * 1024 * 1024)
#define FW_AREA     0x40000ul               /* the firmware area: 256 KB */

static int is_sep(char c)
{
#ifdef _WIN32
    return c == '/' || c == '\\';
#else
    return c == '/';
#endif
}

static int is_abs(const char *p)
{
#ifdef _WIN32
    return is_sep(p[0]) || (p[0] && p[1] == ':');
#else
    return p[0] == '/';
#endif
}

static int is_file(const char *p)
{
    struct stat st;
    return stat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG;
}

static int is_dir(const char *p)
{
    struct stat st;
    return stat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR;
}

/* The directory part of path (without the last separator); "." if none */
static void dir_of(const char *path, char *out, int len)
{
    int n = (int)strlen(path);
    while (n > 0 && !is_sep(path[n - 1]))
        n--;
    while (n > 1 && is_sep(path[n - 1]))
        n--;
    if (n == 0)
        snprintf(out, (size_t)len, ".");
    else
        snprintf(out, (size_t)len, "%.*s", n, path);
}

/* Removes the "." and "dir/.." of a path (as text: links are not followed),
   with '/' between the parts */
static void norm(char *p)
{
    if (!p[0])
        return;
    char buf[PROFILE_PATH];
    const char *part[128];
    int lens[128], n = 0, lead = 0;
    const char *s = p;
    char *o = buf;
    if (s[0] && s[1] == ':') {                     /* a drive letter */
        *o++ = s[0];
        *o++ = ':';
        s += 2;
    }
    if (is_sep(*s)) {
        *o++ = '/';
        lead = 1;
    }
    while (*s) {
        while (is_sep(*s))
            s++;
        const char *b = s;
        while (*s && !is_sep(*s))
            s++;
        int l = (int)(s - b);
        if (l == 0 || (l == 1 && b[0] == '.'))
            continue;
        if (l == 2 && b[0] == '.' && b[1] == '.' && n > 0 &&
            !(lens[n - 1] == 2 && part[n - 1][0] == '.' && part[n - 1][1] == '.')) {
            n--;
            continue;
        }
        if (l == 2 && b[0] == '.' && b[1] == '.' && lead)
            continue;                               /* above the root */
        if (n < 128) {
            part[n] = b;
            lens[n++] = l;
        }
    }
    for (int k = 0; k < n; k++) {
        if (k)
            *o++ = '/';
        memcpy(o, part[k], (size_t)lens[k]);
        o += lens[k];
    }
    if (o == buf)
        *o++ = '.';
    *o = 0;
    strcpy(p, buf);
}

static void join(char *out, int len, const char *dir, const char *rel)
{
    int n = is_abs(rel) || !dir[0] ? snprintf(out, (size_t)len, "%s", rel)
                                   : snprintf(out, (size_t)len, "%s/%s", dir, rel);
    if (n < 0 || n >= len)
        out[0] = 0;                                 /* too long: no path */
    norm(out);
}

int profile_exedir(char *out, int len, const char *exe_hint)
{
    char path[PROFILE_PATH] = "";
#ifdef _WIN32
    DWORD n = GetModuleFileNameA(NULL, path, sizeof path);
    if (n == 0 || n >= sizeof path)
        path[0] = 0;
#else
    ssize_t n = readlink("/proc/self/exe", path, sizeof path - 1);
    path[n > 0 ? n : 0] = 0;
#endif
    if (!path[0] && exe_hint)
        snprintf(path, sizeof path, "%s", exe_hint);
    dir_of(path, out, len);
    return 0;
}

int profile_dir(const char *exedir, char *out, int len)
{
    static const char *const TRY[] = { "../socs", "../../socs", "../emu/socs", NULL };
    for (int k = 0; exedir && TRY[k]; k++) {
        join(out, len, exedir, TRY[k]);
        if (is_dir(out))
            return 0;
    }
    snprintf(out, (size_t)len, "emu/socs");          /* run from the repository */
    if (is_dir(out))
        return 0;
    snprintf(out, (size_t)len, "socs");
    return is_dir(out) ? 0 : -1;
}

int profile_find(const char *exedir, const char *arg, char *out, int len, char *err, int errlen)
{
    if (is_file(arg)) {
        snprintf(out, (size_t)len, "%s", arg);
        return 0;
    }
    char dir[PROFILE_PATH];
    if (profile_dir(exedir, dir, sizeof dir) == 0) {
        char name[PROFILE_PATH];
        snprintf(name, sizeof name, "%s.emu", arg);
        join(out, len, dir, name);
        if (is_file(out))
            return 0;
        snprintf(err, (size_t)errlen, "%s: no such machine file (nor %s)", arg, out);
    } else
        snprintf(err, (size_t)errlen, "%s: no such machine file (and no emu/socs directory)", arg);
    return -1;
}

int profile_load(profile_t *p, const char *emu, char *err, int errlen)
{
    cfg_t *c = malloc(sizeof *c);
    if (!c) {
        snprintf(err, (size_t)errlen, "out of memory");
        return -1;
    }
    memset(p, 0, sizeof *p);
    if (cfg_load(c, emu, err, errlen)) {
        free(c);
        return -1;
    }
    snprintf(p->emu, sizeof p->emu, "%s", emu);
    char dir[PROFILE_PATH];
    dir_of(emu, dir, sizeof dir);

    const cfg_item_t *it = cfg_find(c, "soc");
    const char *nm = it ? cfg_str(it, "profile") : NULL;
    if (nm)
        snprintf(p->name, sizeof p->name, "%s", nm);
    else {                                          /* the file's name, without .emu */
        const char *b = emu + strlen(emu);
        while (b > emu && !is_sep(b[-1]))
            b--;
        snprintf(p->name, sizeof p->name, "%s", b);
        char *dot = strrchr(p->name, '.');
        if (dot && dot != p->name)
            *dot = 0;
    }
    const char *v;
    if ((it = cfg_find(c, "rom")) != NULL) {
        if ((v = cfg_str(it, "image")) != NULL)
            join(p->rom, sizeof p->rom, dir, v);
        if ((v = cfg_str(it, "sym")) != NULL)
            join(p->rom_sym, sizeof p->rom_sym, dir, v);
    }
    if ((it = cfg_find(c, "firmware")) != NULL) {
        if ((v = cfg_str(it, "image")) != NULL)
            join(p->fw, sizeof p->fw, dir, v);
        if ((v = cfg_str(it, "sym")) != NULL)
            join(p->fw_sym, sizeof p->fw_sym, dir, v);
        p->fw_addr = (unsigned long)cfg_num(it, "address", 0x200000);
    }
    if ((it = cfg_find(c, "vga")) != NULL && (v = cfg_str(it, "font_image")) != NULL)
        join(p->font, sizeof p->font, dir, v);
    for (it = cfg_find(c, "spi"); it; it = cfg_next(c, it)) {
        char a[16];
        for (int k = 0; !cfg_list(it, "attach", k, a, sizeof a); k++) {
            if (!strcmp(a, "sd"))
                p->has_sd = 1;
            else if (!strcmp(a, "flash"))
                p->has_flash = 1;
        }
    }
    char data[PROFILE_PATH];
    snprintf(data, sizeof data, "../build/%s", p->name);
    join(p->data, sizeof p->data, dir, data);
    free(c);
    return 0;
}

int profile_check(const profile_t *p, const char *image, char *err, int errlen)
{
    if (is_file(image))
        return 0;
    snprintf(err, (size_t)errlen, "%s: missing; build it with python tools/images.py %s",
             image, p->name);
    return -1;
}

int profile_mkdata(const profile_t *p)
{
    char path[PROFILE_PATH];
    snprintf(path, sizeof path, "%s", p->data);
    for (char *s = path + 1; *s; s++) {
        if (is_sep(*s) && !is_sep(s[-1]) && s[-1] != ':') {
            char c = *s;
            *s = 0;
            if (!is_dir(path))
                MKDIR(path);
            *s = c;
        }
    }
    if (!is_dir(path))
        MKDIR(path);
    return is_dir(path) ? 0 : -1;
}

int profile_flash(const profile_t *p, const char *flash, char *err, int errlen)
{
    if (!p->fw[0])
        return 0;
    if (profile_check(p, p->fw, err, errlen))
        return -1;
    unsigned char *mem = malloc(FLASH_BYTES);
    if (!mem) {
        snprintf(err, (size_t)errlen, "out of memory");
        return -1;
    }
    memset(mem, 0xFF, FLASH_BYTES);
    FILE *f = fopen(flash, "rb");
    if (f) {
        size_t got = fread(mem, 1, FLASH_BYTES, f);
        (void)got;
        fclose(f);
    }
    unsigned long at = p->fw_addr % FLASH_BYTES;
    unsigned long end = at + FW_AREA > FLASH_BYTES ? FLASH_BYTES : at + FW_AREA;
    memset(mem + at, 0xFF, end - at);
    int rc = -1;
    if ((f = fopen(p->fw, "rb")) != NULL) {
        size_t n = fread(mem + at, 1, end - at, f);
        int more = fgetc(f) != EOF;
        fclose(f);
        if (n == 0 || more)
            snprintf(err, (size_t)errlen, "%s: %s", p->fw,
                     n == 0 ? "empty" : "larger than the firmware area (256 KB)");
        else if (!(f = fopen(flash, "wb")))
            snprintf(err, (size_t)errlen, "%s: cannot write (%s)", flash, strerror(errno));
        else {
            rc = fwrite(mem, 1, FLASH_BYTES, f) == FLASH_BYTES ? 0 : -1;
            if (fclose(f))
                rc = -1;
            if (rc)
                snprintf(err, (size_t)errlen, "%s: cannot write", flash);
        }
    } else
        snprintf(err, (size_t)errlen, "%s: cannot read", p->fw);
    free(mem);
    return rc;
}
