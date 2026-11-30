/* storage.c - Flash and SD card on the SPI (see storage.h) */
#include "storage.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t *load_image(const char *path, size_t size, uint8_t fill, size_t *got)
{
    uint8_t *m = malloc(size);
    memset(m, fill, size);
    *got = 0;
    if (path) {
        FILE *f = fopen(path, "rb");
        if (f) {
            *got = fread(m, 1, size, f);
            fclose(f);
        }
    }
    return m;
}

static int save_image(const char *path, const uint8_t *m, size_t size)
{
    if (!path)
        return 0;
    FILE *f = fopen(path, "wb");
    if (!f) {
        fprintf(stderr, "%s: cannot write\n", path);
        return -1;
    }
    size_t n = fwrite(m, 1, size, f);
    fclose(f);
    return n == size ? 0 : -1;
}

/* ----------------------------------------------------------------- flash */
#define FLASH_SIZE (16u * 1024 * 1024)

typedef struct {
    spi_slave_t base;
    char *path;
    uint8_t *mem;
    int wel, asleep, dirty;
    int cmd, n;
    uint32_t adr;
} flash_t;

static void flash_select(spi_slave_t *b, int on)
{
    flash_t *f = (flash_t *)b;
    if (!on && f->cmd == 0x02)
        f->wel = 0;                     /* end of a page program */
    f->cmd = -1;
    f->n = 0;
    f->adr = 0;
}

static uint8_t flash_xfer(spi_slave_t *b, uint8_t v)
{
    flash_t *f = (flash_t *)b;
    int n = f->n++;
    if (n == 0) {
        f->cmd = v;
        if (f->asleep && v != 0xAB) {
            f->cmd = -1;
            return 0xFF;
        }
        if (v == 0xAB)
            f->asleep = 0;
        else if (v == 0xB9)
            f->asleep = 1;
        else if (v == 0x06)
            f->wel = 1;
        else if (v == 0x04)
            f->wel = 0;
        return 0xFF;
    }
    int c = f->cmd;
    if (c == 0x9F) {
        static const uint8_t id[3] = { 0xEF, 0x70, 0x18 };
        return n <= 3 ? id[n - 1] : 0;
    }
    if (c == 0x05)
        return f->wel ? 2 : 0;
    if (c == 0x03 || c == 0x02 || c == 0x20 || c == 0xD8) {
        if (n <= 3) {
            f->adr = (f->adr << 8) | v;
            if (n == 3 && (c == 0x20 || c == 0xD8) && f->wel) {
                uint32_t size = c == 0x20 ? 4096 : 65536;
                memset(f->mem + ((f->adr & ~(size - 1)) % FLASH_SIZE), 0xFF, size);
                f->wel = 0;
                f->dirty = 1;
            }
            return 0xFF;
        }
        if (c == 0x03)
            return f->mem[(f->adr + (uint32_t)n - 4) % FLASH_SIZE];
        if (c == 0x02 && f->wel) {
            uint32_t a = ((f->adr & ~0xFFu) | ((f->adr + (uint32_t)n - 4) & 0xFF)) % FLASH_SIZE;
            f->mem[a] &= v;
            f->dirty = 1;
        }
    }
    return 0xFF;
}

static int flash_save(spi_slave_t *b)
{
    flash_t *f = (flash_t *)b;
    if (!f->dirty)
        return 0;
    f->dirty = 0;
    return save_image(f->path, f->mem, FLASH_SIZE);
}

static void flash_destroy(spi_slave_t *b)
{
    flash_t *f = (flash_t *)b;
    free(f->mem);
    free(f->path);
    free(f);
}

spi_slave_t *flash_new(const char *image)
{
    flash_t *f = calloc(1, sizeof *f);
    size_t got;
    f->mem = load_image(image, FLASH_SIZE, 0xFF, &got);
    f->path = image ? strdup(image) : NULL;
    f->asleep = 1;                      /* as after configuring the FPGA */
    f->cmd = -1;
    f->base.kind = "flash";
    f->base.select = flash_select;
    f->base.xfer = flash_xfer;
    f->base.save = flash_save;
    f->base.destroy = flash_destroy;
    return &f->base;
}

/* -------------------------------------------------------------- SD card */
typedef struct {
    spi_slave_t base;
    char *path;
    uint8_t *data;
    uint32_t blocks;
    int hc, present, ready, acmd, dirty;
    uint8_t out[600];                   /* bytes still to send on MISO */
    int on, ot;
    uint8_t cmd[6];
    int ncmd;
    int64_t wblock;                     /* CMD24: block being written, or -1 */
    int wn;                             /* -1: waiting for the FE token */
    uint8_t wbuf[514];
} sd_t;

static void sd_queue(sd_t *s, const uint8_t *b, int n)
{
    memcpy(s->out, b, (size_t)n);
    s->on = 0;
    s->ot = n;
}

static void sd_select(spi_slave_t *b, int on)
{
    sd_t *s = (sd_t *)b;
    s->ncmd = 0;
    if (on) {
        s->on = s->ot = 0;
    } else {
        s->wblock = -1;
    }
}

static uint8_t sd_xfer(spi_slave_t *b, uint8_t v)
{
    sd_t *s = (sd_t *)b;
    if (!s->present)
        return 0xFF;
    uint8_t r = s->on < s->ot ? s->out[s->on++] : 0xFF;
    if (s->wblock >= 0) {               /* CMD24 data phase */
        if (s->wn < 0) {
            if (v == 0xFE)
                s->wn = 0;
        } else {
            s->wbuf[s->wn++] = v;
            if (s->wn == 514) {         /* 512 bytes and the CRC */
                memcpy(s->data + (size_t)s->wblock * 512, s->wbuf, 512);
                s->dirty = 1;
                s->wblock = -1;
                static const uint8_t resp[4] = { 0x05, 0x00, 0x00, 0xFF };
                sd_queue(s, resp, 4);
            }
        }
        return r;
    }
    if (!s->ncmd && (v & 0xC0) != 0x40)
        return r;
    s->cmd[s->ncmd++] = v;
    if (s->ncmd < 6)
        return r;
    s->ncmd = 0;
    int idx = s->cmd[0] & 0x3F;
    uint32_t arg = (uint32_t)s->cmd[1] << 24 | (uint32_t)s->cmd[2] << 16 |
                   (uint32_t)s->cmd[3] << 8 | s->cmd[4];
    int acmd = s->acmd;
    s->acmd = 0;
    uint8_t idle = s->ready ? 0x00 : 0x01;
    uint8_t q[8];
    switch (idx) {
    case 0:
        s->ready = 0;
        q[0] = 0xFF; q[1] = 0x01;
        sd_queue(s, q, 2);
        break;
    case 8:
        q[0] = 0xFF; q[1] = 0x01; q[2] = 0; q[3] = 0; q[4] = 0x01; q[5] = (uint8_t)arg;
        sd_queue(s, q, 6);
        break;
    case 55:
        s->acmd = 1;
        q[0] = 0xFF; q[1] = idle;
        sd_queue(s, q, 2);
        break;
    case 58:
        q[0] = 0xFF; q[1] = 0; q[2] = s->hc ? 0xC0 : 0x80; q[3] = 0xFF; q[4] = 0x80; q[5] = 0;
        sd_queue(s, q, 6);
        break;
    case 16:
        q[0] = 0xFF; q[1] = 0;
        sd_queue(s, q, 2);
        break;
    case 17:
    case 24: {
        uint32_t n = s->hc ? arg : arg / 512;
        if (!s->ready || n >= s->blocks) {
            q[0] = 0xFF; q[1] = 0x04;
            sd_queue(s, q, 2);
        } else if (idx == 17) {
            s->out[0] = 0xFF; s->out[1] = 0x00; s->out[2] = 0xFF; s->out[3] = 0xFE;
            memcpy(s->out + 4, s->data + (size_t)n * 512, 512);
            s->out[516] = 0xFF; s->out[517] = 0xFF;
            s->on = 0;
            s->ot = 518;
        } else {
            q[0] = 0xFF; q[1] = 0;
            sd_queue(s, q, 2);
            s->wblock = n;
            s->wn = -1;
        }
        break;
    }
    default:
        if (idx == 41 && acmd) {        /* busy once, then ready */
            q[0] = 0xFF; q[1] = idle;
            sd_queue(s, q, 2);
            s->ready = 1;
        } else {
            q[0] = 0xFF; q[1] = 0x04;   /* illegal command */
            sd_queue(s, q, 2);
        }
    }
    return r;
}

static int sd_save(spi_slave_t *b)
{
    sd_t *s = (sd_t *)b;
    if (!s->dirty)
        return 0;
    s->dirty = 0;
    return save_image(s->path, s->data, (size_t)s->blocks * 512);
}

static void sd_destroy(spi_slave_t *b)
{
    sd_t *s = (sd_t *)b;
    free(s->data);
    free(s->path);
    free(s);
}

spi_slave_t *sd_new(const char *image, int hc)
{
    sd_t *s = calloc(1, sizeof *s);
    s->hc = hc;
    s->wblock = -1;
    s->present = image != NULL;
    if (image) {
        FILE *f = fopen(image, "rb");
        long size = 0;
        if (f) {
            fseek(f, 0, SEEK_END);
            size = ftell(f);
            fclose(f);
        }
        if (size < 512 * 1024)
            size = 32L * 1024 * 1024;   /* a new card: 32 MB */
        s->blocks = (uint32_t)(size / 512);
        size_t got;
        s->data = load_image(image, (size_t)s->blocks * 512, 0, &got);
        s->path = strdup(image);
        s->dirty = got == 0;            /* a new image is created on exit */
    }
    s->base.kind = "sd";
    s->base.select = sd_select;
    s->base.xfer = sd_xfer;
    s->base.save = sd_save;
    s->base.destroy = sd_destroy;
    return &s->base;
}

/* ------------------------------------------------------------- loopback */
static void loop_select(spi_slave_t *b, int on)
{
    (void)b; (void)on;
}

static uint8_t loop_xfer(spi_slave_t *b, uint8_t v)
{
    (void)b;
    return v;
}

static int loop_save(spi_slave_t *b)
{
    (void)b;
    return 0;
}

static void loop_destroy(spi_slave_t *b)
{
    free(b);
}

spi_slave_t *loop_new(void)
{
    spi_slave_t *s = calloc(1, sizeof *s);
    s->kind = "loop";
    s->select = loop_select;
    s->xfer = loop_xfer;
    s->save = loop_save;
    s->destroy = loop_destroy;
    return s;
}
