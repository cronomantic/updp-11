/* sd.h - SD card over the library's SPI (card in SPI mode)
 *
 * See docs/c.md §4. 512-byte blocks; SDHC/SDXC (block addressing) and SDSC
 * (byte addressing). No interrupts: the CPU waits for each byte.
 *
 *     #include <sd.h>
 *     int t = sd_init(&SPI0_CSR, SPI_CS0);    // SD_SDHC, SD_SDSC or an error < 0
 *     if (t > 0 && sd_read(0, buf) == 0) ...
 *
 * sd_init uses UPDP11_CLK_HZ (the clock from the SoC description) to run the
 * SPI at 400 kHz during initialization and at 25 MHz at most afterwards.
 */
#ifndef SD_H
#define SD_H

#include <stdint.h>
#include <updp11.h>

#define SD_SDSC        1        /* types returned by sd_init */
#define SD_SDHC        2

#define SD_ERR_NOCARD  (-1)     /* no answer to CMD0 */
#define SD_ERR_VOLT    (-2)     /* CMD8: wrong voltage or check pattern */
#define SD_ERR_INIT    (-3)     /* ACMD41: initialization does not finish */
#define SD_ERR_CMD     (-4)     /* a command answered with an error */
#define SD_ERR_TOKEN   (-5)     /* read: the data block does not arrive */
#define SD_ERR_WRITE   (-6)     /* write: rejected or does not finish */
#define SD_ERR_NOINIT  (-7)     /* no sd_init */

/* spi_csr: address of the SPI CSR (&SPI0_CSR); cs: bit of the CS line in the
 * CSR (SPI_CS0...); clk_hz: SoC clock */
int sd_init_clk(volatile uint16_t *spi_csr, uint16_t cs, uint32_t clk_hz);
#define sd_init(spi_csr, cs) sd_init_clk((spi_csr), (cs), UPDP11_CLK_HZ)

int sd_read(uint32_t block, void *buf);          /* 0 or an error < 0 */
int sd_write(uint32_t block, const void *buf);

#endif
