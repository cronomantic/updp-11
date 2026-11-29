/* sd.c - Tarjeta SD en modo SPI, por el SPI de la biblioteca (updp11_spi)
 *
 * Inicialización: 80 relojes con CS a 1, CMD0 (estado inactivo), CMD8 (tarjeta
 * v2: 2,7-3,6 V y patrón AA), CMD55 + ACMD41 hasta que deja de estar ocupada
 * (con HCS en las v2), CMD58 (CCS: SDHC/SDXC) y, en SDSC, CMD16 (bloques de
 * 512). Lectura: CMD17, token FE, 512 bytes y CRC. Escritura: CMD24, token FE,
 * 512 bytes, CRC, respuesta de datos y espera mientras está ocupada.
 * En modo SPI el CRC solo se comprueba en CMD0 y CMD8; en las demás órdenes
 * se manda 01 (el bit de fin). Los 512 bytes los mueve sdspi.s.
 */
#include <sd.h>

/* Registros del SPI (docs/soc.md §8.3): CSR, DATA, DIV */
#define R_CSR  0
#define R_DATA 1
#define R_DIV  2
#define B_DONE 0200

void sd_rx512(volatile uint16_t *spi, void *buf);           /* sdspi.s */
void sd_tx512(volatile uint16_t *spi, const void *buf);

static volatile uint16_t *spi;
static uint16_t cs_bit;
static uint8_t hc;                      /* 1: dirección en bloques */

static uint8_t xfer(uint8_t b)
{
    spi[R_DATA] = b;
    while (!(spi[R_CSR] & B_DONE))
        ;
    return (uint8_t)spi[R_DATA];
}

static void select(void)
{
    spi[R_CSR] = cs_bit;                /* modo 0 */
    xfer(0xFF);
}

static void deselect(void)
{
    spi[R_CSR] = 0;
    xfer(0xFF);                         /* 8 relojes: la tarjeta suelta MISO */
}

/* Orden de 6 bytes; devuelve R1 (0xFF si no responde) */
static uint8_t cmd(uint8_t idx, uint32_t arg, uint8_t crc)
{
    uint8_t r;
    int i;

    xfer(0x40 | idx);
    xfer((uint8_t)(arg >> 24));
    xfer((uint8_t)(arg >> 16));
    xfer((uint8_t)(arg >> 8));
    xfer((uint8_t)arg);
    xfer(crc);
    for (i = 0; i < 10; i++) {
        r = xfer(0xFF);
        if (!(r & 0x80))
            return r;
    }
    return 0xFF;
}

/* Divisor para no pasar de f Hz: SCK = clk / (2 (DIV + 1)) */
static uint16_t divisor(uint32_t clk_hz, uint32_t f)
{
    uint32_t d = (clk_hz + 2 * f - 1) / (2 * f);
    if (d == 0)
        d = 1;
    return d > 256 ? 255 : (uint16_t)(d - 1);
}

int sd_init_clk(volatile uint16_t *spi_csr, uint16_t cs, uint32_t clk_hz)
{
    uint8_t r, v2, ocr[4];
    int i;

    spi = spi_csr;
    cs_bit = cs;
    hc = 0;
    spi[R_CSR] = 0;
    spi[R_DIV] = divisor(clk_hz, 400000UL);
    for (i = 0; i < 10; i++)            /* 80 relojes con CS a 1 */
        xfer(0xFF);

    for (i = 0; i < 10; i++) {          /* CMD0: estado inactivo */
        select();
        r = cmd(0, 0, 0x95);
        deselect();
        if (r == 0x01)
            break;
    }
    if (r != 0x01)
        return SD_ERR_NOCARD;

    select();                           /* CMD8: ¿v2? */
    r = cmd(8, 0x1AA, 0x87);
    v2 = 0;
    if (r == 0x01) {
        for (i = 0; i < 4; i++)
            ocr[i] = xfer(0xFF);
        if ((ocr[2] & 0x0F) != 0x01 || ocr[3] != 0xAA) {
            deselect();
            return SD_ERR_VOLT;
        }
        v2 = 1;
    } else if (!(r & 0x04)) {           /* ni respuesta ni "orden ilegal" (v1) */
        deselect();
        return SD_ERR_VOLT;
    }
    deselect();

    for (i = 0; i < 4000; i++) {        /* ACMD41 hasta que no esté ocupada (~1 s) */
        select();
        cmd(55, 0, 0x01);
        r = cmd(41, v2 ? 0x40000000UL : 0, 0x01);
        deselect();
        if (r == 0x00)
            break;
    }
    if (r != 0x00)
        return SD_ERR_INIT;

    if (v2) {                           /* CMD58: CCS */
        select();
        r = cmd(58, 0, 0x01);
        for (i = 0; i < 4; i++)
            ocr[i] = xfer(0xFF);
        deselect();
        if (r != 0x00)
            return SD_ERR_CMD;
        hc = (ocr[0] & 0x40) != 0;
    }
    if (!hc) {                          /* SDSC: bloques de 512 */
        select();
        r = cmd(16, 512, 0x01);
        deselect();
        if (r != 0x00)
            return SD_ERR_CMD;
    }
    spi[R_DIV] = divisor(clk_hz, 25000000UL);
    return hc ? SD_SDHC : SD_SDSC;
}

static uint32_t address(uint32_t block)
{
    return hc ? block : block << 9;
}

int sd_read(uint32_t block, void *buf)
{
    uint8_t r;
    uint16_t i;

    if (!spi)
        return SD_ERR_NOINIT;
    select();
    if (cmd(17, address(block), 0x01) != 0x00) {
        deselect();
        return SD_ERR_CMD;
    }
    for (i = 0; i < 60000U; i++) {      /* token de datos */
        r = xfer(0xFF);
        if (r != 0xFF)
            break;
    }
    if (r != 0xFE) {
        deselect();
        return SD_ERR_TOKEN;
    }
    sd_rx512(spi, buf);
    xfer(0xFF);                         /* CRC16 (no se comprueba) */
    xfer(0xFF);
    deselect();
    return 0;
}

int sd_write(uint32_t block, const void *buf)
{
    uint8_t r;
    uint16_t i;

    if (!spi)
        return SD_ERR_NOINIT;
    select();
    if (cmd(24, address(block), 0x01) != 0x00) {
        deselect();
        return SD_ERR_CMD;
    }
    xfer(0xFF);
    xfer(0xFE);                         /* token de inicio */
    sd_tx512(spi, buf);
    xfer(0xFF);                         /* CRC16 (no se comprueba) */
    xfer(0xFF);
    r = xfer(0xFF) & 0x1F;              /* respuesta de datos: 05 = aceptado */
    if (r != 0x05) {
        deselect();
        return SD_ERR_WRITE;
    }
    for (i = 0; i < 60000U; i++)        /* ocupada mientras escribe: MISO a 0 */
        if (xfer(0xFF) != 0x00)
            break;
    deselect();
    return i < 60000U ? 0 : SD_ERR_WRITE;
}
