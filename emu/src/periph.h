/* periph.h - Our own peripherals (periph.c): state and host interface */
#ifndef UPDP11_PERIPH_H
#define UPDP11_PERIPH_H

#include <stdio.h>

#include "machine.h"
#include "storage.h"

typedef struct {
    uint16_t dir, out, ext, mask;   /* ext: the pins as the board drives them */
    int chg, ie;
} gpio_t;

typedef struct {
    uint16_t csb, ctr;
    int run, rep, ps, out, ie, done, ovf;
    uint64_t pre0;                  /* cycle at which the prescaler was 0 */
    uint64_t last;                  /* counted up to this cycle */
    uint64_t out_changes;           /* toggles of the wave output (test bench) */
} tim_t;

typedef struct {
    uint16_t screen[2048];
    uint8_t uram[512];
    uint8_t font[2048];
    int flag, ie, uch;
    uint16_t frames, uadr;
    uint64_t vbl_at;                /* cycle of the next retrace */
    unsigned shown;                 /* frames, for the host (not reset) */
    /* A frame in system cycles: 800 x 525 pixels x clock_hz / pixel_hz (the
       pixel clock may be its own: pixel_hz), as a quotient and a remainder */
    uint64_t frame_q, frame_r, frame_acc, pixel_hz;
    struct gpu_s *gpu;              /* a GPU mixes its bitmap under the text */
} vga_t;

#define PS2_QUEUE 256
typedef struct {
    int done, ie, ovr, frm;
    uint8_t buf;
    uint8_t q[PS2_QUEUE];           /* bytes the keyboard still has to send */
    int qh, qt;
    uint64_t byte_cycles, free_at;
} ps2_t;

#define SND_RING 16384
typedef struct {
    uint16_t frq, vol;
    int wave;
    unsigned pre;                   /* clock cycles per step (updp11_sound PRE) */
    uint64_t toggle;                /* cycle of the next toggle */
    int rate;                       /* samples per second */
    uint64_t origin, sample_t, nsamples;
    float dc;
    float ring[SND_RING];
    int oh, ot;
    /* The pin, cycle by cycle (test bench only: it is slow) */
    int track_pin, pw;
    uint64_t pt, ptoggle, high;     /* up to pt; next toggle; cycles high with VOL > 0 */
} sound_t;

/* The 2D GPU (updp11_gpu and its blitter, periph.c) */
#define GPU_FIFO 65536              /* (the hardware's: 1024; see gpu_wr) */
typedef struct gpu_s {
    uint16_t dctl, dispx, dispy, dispx_a, dispy_a, palidx;
    uint16_t pal[256];
    uint8_t *v;                     /* the VRAM: 2048 x 1024 */
    int clip[4];                    /* x0, y0, x1, y1 */
    uint16_t fence_l;
    int fdone, ie, waiting;         /* waiting: a WAITVBL holds the FIFO */
    uint16_t *fifo;
    unsigned fh, ft;
    uint64_t frame_at, frame_acc;   /* the next frame start (line 524) */
    device_t *vga;                  /* its text and its timing */
} gpu_t;

/* Sound by samples (updp11_audio, periph.c): 8 voices from the GPU's VRAM,
 * mixed with the square wave of the sound into stereo 48 kHz */
#define AUD_RING 16384
typedef struct {
    uint8_t flags, on, ie, st_p, vsel, one;
    uint32_t n_adr[8], n_len[8], c_adr[8], c_len[8];
    uint64_t pos[8];                /* sample x 4096 + fraction */
    uint16_t rate[8], vol[8];
    uint64_t div, mix_at;           /* cycles per output sample; the next mix */
    gpu_t *gpu;                     /* the VRAM */
    device_t *sq;                   /* the square wave (a sound), or NULL */
    int16_t ring[AUD_RING][2];
    int oh, ot;
} audio_t;

typedef struct {
    int ncs, cs, cpha, cpol, lsb, ie, done;
    uint8_t div, sr, rx;
    spi_slave_t *slave[4];          /* what each chip select has */
    int loop;                       /* MISO tied to MOSI (test bench) */
    int cs_seen;                    /* chip selects that were ever active */
} spi_t;

typedef struct {
    int ie, done, nak, rxnak;
    uint8_t div, sr;
    int addr_phase, selected, rw, first;
    int eeprom;                     /* an EEPROM on the bus, at ee_addr */
    uint8_t ee_addr, ee_ptr;
    uint8_t ee[256];
} i2c_t;

int periph_setup(machine_t *m, device_t *d, const cfg_item_t *it, char *err, int errlen);
int serial_setup(machine_t *m, device_t *d, const cfg_item_t *it);    /* serial.c */
void i2c_eeprom(device_t *d, uint8_t addr);

void gpio_set_pins(machine_t *m, device_t *d, uint16_t ext);
void vga_render(device_t *d, uint32_t *px);        /* 640 x 480, ARGB */
int  vga_load_font(device_t *d, const char *path); /* 2048 bytes: code x 8 + row */
int  ps2_send(machine_t *m, device_t *d, uint8_t byte);
void sound_catch_up(machine_t *m, device_t *d);    /* samples up to the current cycle */
int  sound_read(device_t *d, float *out, int max);
/* PWM pulses on the pin up to cycle t (with track_pin) */
uint64_t sound_pin_pulses(device_t *d, uint64_t t);
/* audio's output samples so far: frames of left and right, -1 to 1 */
int  audio_read(device_t *d, float *out, int max_frames);

#endif
