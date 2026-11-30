/* frontend.h - The window of the emulator (SDL3): screen, keyboard, sound
 * and the board's LEDs and button. Only with HAVE_SDL. */
#ifndef UPDP11_FRONTEND_H
#define UPDP11_FRONTEND_H

#include "machine.h"

/* Does the machine need a window (a screen, a keyboard or sound)? */
int  fe_wanted(machine_t *m);
int  fe_init(machine_t *m, int scale);   /* 0, or -1 (the message is printed) */
int  fe_poll(machine_t *m);              /* events; 1 = close the emulator, 2 = F11 (debugger) */
void fe_update(machine_t *m);            /* new frame, sound, LEDs */
void fe_close(void);

#endif
