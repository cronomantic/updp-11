/* config.c - Machine file of the emulator (see config.h) */
#include "config.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *const TYPES[] = {
    "soc", "cpu", "memory", "rom", "map", "firmware",
    "dl11", "kw11l", "swr", "gpio", "timer", "spi", "i2c", "vga", "ps2", "sound", "pscal", "gpu", "audio", NULL
};

static int known_type(const char *t)
{
    for (int i = 0; TYPES[i]; i++)
        if (!strcmp(TYPES[i], t))
            return 1;
    return 0;
}

static int copy(char *dst, size_t n, const char *src, size_t len)
{
    if (len >= n)
        return -1;
    memcpy(dst, src, len);
    dst[len] = 0;
    return 0;
}

int cfg_load(cfg_t *c, const char *path, char *err, int errlen)
{
    memset(c, 0, sizeof *c);
    snprintf(c->path, sizeof c->path, "%s", path);
    FILE *f = fopen(path, "r");
    if (!f) {
        snprintf(err, errlen, "%s: cannot open", path);
        return -1;
    }
    char buf[1024];
    int line = 0;
    while (fgets(buf, sizeof buf, f)) {
        line++;
        char *h = strchr(buf, '#');
        if (h)
            *h = 0;
        char *tok[2 + CFG_MAX_KEYS];
        int n = 0;
        for (char *p = strtok(buf, " \t\r\n"); p; p = strtok(NULL, " \t\r\n")) {
            if (n == 2 + CFG_MAX_KEYS) {
                snprintf(err, errlen, "%s:%d: too many values", path, line);
                goto fail;
            }
            tok[n++] = p;
        }
        if (n == 0)
            continue;
        if (n < 2) {
            snprintf(err, errlen, "%s:%d: '<type> <name> key=value...' expected", path, line);
            goto fail;
        }
        if (!known_type(tok[0])) {
            snprintf(err, errlen, "%s:%d: unknown type '%s'", path, line, tok[0]);
            goto fail;
        }
        if (c->nitems == CFG_MAX_ITEMS) {
            snprintf(err, errlen, "%s:%d: too many items", path, line);
            goto fail;
        }
        cfg_item_t *it = &c->item[c->nitems];
        if (copy(it->type, sizeof it->type, tok[0], strlen(tok[0])) ||
            copy(it->name, sizeof it->name, tok[1], strlen(tok[1]))) {
            snprintf(err, errlen, "%s:%d: name too long", path, line);
            goto fail;
        }
        for (int i = 0; i < c->nitems; i++)
            if (!strcmp(c->item[i].name, it->name) && strcmp(it->type, "soc")) {
                snprintf(err, errlen, "%s:%d: duplicate name '%s'", path, line, it->name);
                goto fail;
            }
        it->line = line;
        for (int i = 2; i < n; i++) {
            char *eq = strchr(tok[i], '=');
            cfg_kv_t *kv = &it->kv[it->nkv];
            if (!eq || eq == tok[i] ||
                copy(kv->key, sizeof kv->key, tok[i], (size_t)(eq - tok[i])) ||
                copy(kv->val, sizeof kv->val, eq + 1, strlen(eq + 1))) {
                snprintf(err, errlen, "%s:%d: bad 'key=value': %s", path, line, tok[i]);
                goto fail;
            }
            for (int j = 0; j < it->nkv; j++)
                if (!strcmp(it->kv[j].key, kv->key)) {
                    snprintf(err, errlen, "%s:%d: '%s' twice", path, line, kv->key);
                    goto fail;
                }
            it->nkv++;
        }
        c->nitems++;
    }
    fclose(f);
    if (!cfg_find(c, "soc") || !cfg_find(c, "cpu") || !cfg_find(c, "memory") || !cfg_find(c, "rom")) {
        snprintf(err, errlen, "%s: soc, cpu, memory and rom are required", path);
        return -1;
    }
    return 0;
fail:
    fclose(f);
    return -1;
}

static int set_kv(cfg_item_t *it, const char *key, const char *val)
{
    for (int i = 0; i < it->nkv; i++)
        if (!strcmp(it->kv[i].key, key))
            return copy(it->kv[i].val, sizeof it->kv[i].val, val, strlen(val));
    if (it->nkv == CFG_MAX_KEYS)
        return -1;
    cfg_kv_t *kv = &it->kv[it->nkv];
    if (copy(kv->key, sizeof kv->key, key, strlen(key)) ||
        copy(kv->val, sizeof kv->val, val, strlen(val)))
        return -1;
    it->nkv++;
    return 0;
}

int cfg_set(cfg_t *c, const char *assign, char *err, int errlen)
{
    const char *dot = strchr(assign, '.'), *eq = strchr(assign, '=');
    char who[32], key[24];
    if (!dot || !eq || eq < dot || copy(who, sizeof who, assign, (size_t)(dot - assign)) ||
        copy(key, sizeof key, dot + 1, (size_t)(eq - dot - 1)) || !*who || !*key) {
        snprintf(err, errlen, "--set %s: 'name.key=value' expected", assign);
        return -1;
    }
    int n = 0;
    for (int i = 0; i < c->nitems; i++)                 /* by name first */
        if (!strcmp(c->item[i].name, who) && strcmp(c->item[i].type, "soc"))
            n += !set_kv(&c->item[i], key, eq + 1);
    if (!n)
        for (int i = 0; i < c->nitems; i++)
            if (!strcmp(c->item[i].type, who))
                n += !set_kv(&c->item[i], key, eq + 1);
    if (!n) {
        snprintf(err, errlen, "--set %s: no item named or of type '%s'", assign, who);
        return -1;
    }
    return 0;
}

const cfg_item_t *cfg_find(const cfg_t *c, const char *type)
{
    for (int i = 0; i < c->nitems; i++)
        if (!strcmp(c->item[i].type, type))
            return &c->item[i];
    return NULL;
}

const cfg_item_t *cfg_next(const cfg_t *c, const cfg_item_t *it)
{
    for (const cfg_item_t *p = it + 1; p < c->item + c->nitems; p++)
        if (!strcmp(p->type, it->type))
            return p;
    return NULL;
}

const char *cfg_str(const cfg_item_t *it, const char *key)
{
    if (!it)
        return NULL;
    for (int i = 0; i < it->nkv; i++)
        if (!strcmp(it->kv[i].key, key))
            return it->kv[i].val;
    return NULL;
}

long cfg_num(const cfg_item_t *it, const char *key, long dflt)
{
    const char *s = cfg_str(it, key);
    if (!s)
        return dflt;
    char *end;
    long v = strtol(s, &end, 0);
    if (*end) {
        fprintf(stderr, "machine file, line %d: %s=%s is not a number\n", it->line, key, s);
        return dflt;
    }
    return v;
}

int cfg_list(const cfg_item_t *it, const char *key, int k, char *out, int outlen)
{
    const char *s = cfg_str(it, key);
    if (!s)
        return -1;
    for (; k > 0; k--) {
        s = strchr(s, ',');
        if (!s)
            return -1;
        s++;
    }
    size_t len = strcspn(s, ",");
    return copy(out, (size_t)outlen, s, len);
}
