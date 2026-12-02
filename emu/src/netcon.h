/* netcon.h - The DL11 console on a TCP port (main.c, --tcp PORT)
 *
 * The emulator listens on 127.0.0.1:PORT; one program at a time connects (as
 * tools/sdcard.py serial:socket://localhost:PORT, to the firmware's SERVE) and
 * talks to the console as through a serial cable: its bytes are typed as they
 * are, and what the machine sends goes back to it.
 */
#ifndef NETCON_H
#define NETCON_H

#include <stddef.h>

/* Listen on the port; 0 if it works, -1 (with a message in err) otherwise */
int netcon_open(int port, char *err, int errlen);

/* Accept a connection if there is none; the bytes that came (up to cap) into
 * buf: how many (0: none now). Never waits. */
size_t netcon_poll(char *buf, size_t cap);

/* A byte for the program connected (kept until netcon_flush; lost if nobody
 * is connected) */
void netcon_put(unsigned char ch);
void netcon_flush(void);

void netcon_close(void);

#endif
