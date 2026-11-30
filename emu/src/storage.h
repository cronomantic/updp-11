/* storage.h - SPI slaves: the configuration flash (W25Q128JV) and an SD card
 * in SPI mode, on image files. Byte-level models, ported from
 * sim/xyloni_model.py (the ones the firmware tests run against). */
#ifndef UPDP11_STORAGE_H
#define UPDP11_STORAGE_H

#include <stdint.h>

typedef struct spi_slave spi_slave_t;
struct spi_slave {
    const char *kind;
    void (*select)(spi_slave_t *s, int on);         /* CS goes active / inactive */
    uint8_t (*xfer)(spi_slave_t *s, uint8_t mosi);  /* a byte each way */
    int (*save)(spi_slave_t *s);                    /* back to the image file */
    void (*destroy)(spi_slave_t *s);
};

/* Flash of 16 MB; the image file is read if it exists (missing bytes: FF) */
spi_slave_t *flash_new(const char *image);
/* SD card (SDHC, or SDSC with hc = 0); image NULL: empty slot */
spi_slave_t *sd_new(const char *image, int hc);
/* Loopback: MISO tied to MOSI (test bench) */
spi_slave_t *loop_new(void);

#endif
