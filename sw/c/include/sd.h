/* sd.h - Tarjeta SD por el SPI de la biblioteca (modo SPI de la tarjeta)
 *
 * Ver docs/c.md §4. Bloques de 512 bytes; SDHC/SDXC (dirección en bloques) y
 * SDSC (en bytes). Sin interrupciones: la CPU espera a cada byte.
 *
 *     #include <sd.h>
 *     int t = sd_init(&SPI0_CSR, SPI_CS0);    // SD_SDHC, SD_SDSC o un error < 0
 *     if (t > 0 && sd_read(0, buf) == 0) ...
 *
 * sd_init usa UPDP11_CLK_HZ (el reloj de la descripción del SoC) para poner el
 * SPI a 400 kHz durante la inicialización y a 25 MHz como mucho después.
 */
#ifndef SD_H
#define SD_H

#include <stdint.h>
#include <updp11.h>

#define SD_SDSC        1        /* tipos que devuelve sd_init */
#define SD_SDHC        2

#define SD_ERR_NOCARD  (-1)     /* no responde a CMD0 */
#define SD_ERR_VOLT    (-2)     /* CMD8: tensión o patrón incorrectos */
#define SD_ERR_INIT    (-3)     /* ACMD41: no termina de inicializarse */
#define SD_ERR_CMD     (-4)     /* una orden respondió con error */
#define SD_ERR_TOKEN   (-5)     /* lectura: no llega el bloque */
#define SD_ERR_WRITE   (-6)     /* escritura: rechazada o no termina */
#define SD_ERR_NOINIT  (-7)     /* sin sd_init */

/* spi_csr: dirección del CSR del SPI (&SPI0_CSR); cs: bit de la línea CS en
 * el CSR (SPI_CS0...); clk_hz: reloj del SoC */
int sd_init_clk(volatile uint16_t *spi_csr, uint16_t cs, uint32_t clk_hz);
#define sd_init(spi_csr, cs) sd_init_clk((spi_csr), (cs), UPDP11_CLK_HZ)

int sd_read(uint32_t block, void *buf);          /* 0 o un error < 0 */
int sd_write(uint32_t block, const void *buf);

#endif
