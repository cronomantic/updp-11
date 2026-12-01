/* board.h - What the board connects to the SoC (the [emulator] section of the
 * description: attach=...), and the test bench of the peripherals */
#ifndef UPDP11_BOARD_H
#define UPDP11_BOARD_H

#include "machine.h"

typedef struct {
    const char *flash;          /* image of the configuration flash, or NULL */
    const char *sd;             /* image of the SD card, or NULL: empty slot */
    int sd_sc;                  /* the card is SDSC (byte addresses) */
} board_opts_t;

int  board_attach(machine_t *m, const board_opts_t *o, char *err, int errlen);
void board_save(machine_t *m);  /* images back to their files */
/* Changes the image of the card or the flash with the machine running (the
 * user's GUI): kind "sd" or "flash"; the one there is saved first. image NULL:
 * the SD slot empty (a flash of FF). Returns 0, or -1 with the message in err */
int  board_swap(machine_t *m, const char *kind, const char *image, int sd_sc,
                char *err, int errlen);
/* Does the machine have that attachment (sd, flash)? */
int  board_has(machine_t *m, const char *kind);
void board_free(machine_t *m);

/* --bench perif: the world of sim/tb/tb_soc_perif.v around sim/socs/full.toml:
 * gpio0 inputs = its outputs, A0 on the inputs; buttons[0] toggles every 3000
 * cycles; SPI MISO = MOSI; an EEPROM at 50 on the I2C; the keyboard sends 5A
 * at 50 us. The overrides it needs (100 MHz...) are in bench_sets. */
extern const char *const bench_sets[];
int  bench_setup(machine_t *m, char *err, int errlen);
int  bench_check(machine_t *m);  /* after HALT: 0 ok (prints the failures) */

#endif
