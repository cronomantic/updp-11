/* profile.h - Machine profiles: a machine file and its compiled images
 *
 * A profile is a SoC description (socs/<profile>.toml). tools/socgen.py makes
 * its machine file, emu/socs/<profile>.emu: the hardware, and the paths of the
 * compiled images (tools/images.py: build/<profile>/), relative to the machine
 * file:
 *   soc ... profile=<profile>
 *   rom ... image=rom.bin sym=rom.sym
 *   firmware fw image=firmware.img sym=fw.sym address=0x200000 flash_size=...
 *   vga ... font_image=font.bin
 * The emulator only reads those images. The flash and the SD card change while
 * it runs: they live in the profile's data directory, emu/build/<profile>/
 * (next to the machine files' directory); the firmware image is written into
 * the flash there at every start, as tools/flash.py does on the board.
 */
#ifndef UPDP11_PROFILE_H
#define UPDP11_PROFILE_H

#define PROFILE_PATH 1024

typedef struct {
    char emu[PROFILE_PATH];         /* the machine file */
    char name[64];                  /* soc profile=, else the file's name */
    char rom[PROFILE_PATH];         /* the images; "" when the machine has none */
    char rom_sym[PROFILE_PATH];
    char font[PROFILE_PATH];
    char fw[PROFILE_PATH];
    char fw_sym[PROFILE_PATH];
    unsigned long fw_addr;          /* where the firmware goes on the flash */
    int has_sd;                     /* an SD slot (spi ... attach=sd) */
    int has_flash;                  /* a flash (spi ... attach=flash) */
    char data[PROFILE_PATH];        /* emu/build/<profile>/: flash.img, sd.img */
} profile_t;

/* The directory of the running executable (exe_hint: argv[0], if the system
   cannot say); returns 0 */
int profile_exedir(char *out, int len, const char *exe_hint);

/* The directory with the machine files (emu/socs), seen from exedir
   (emu/build or emu/build/gui), or else from the current directory;
   returns 0, -1 if not found */
int profile_dir(const char *exedir, char *out, int len);

/* A machine file from a name or a path: arg if it is a file, else
   <profile_dir>/<arg>.emu; returns 0, or -1 with the message in err */
int profile_find(const char *exedir, const char *arg, char *out, int len, char *err, int errlen);

/* Reads the machine file's profile: names, image paths (made absolute against
   the machine file's directory), the data directory. Returns 0, or -1 */
int profile_load(profile_t *p, const char *emu, char *err, int errlen);

/* Checks that an image exists: 0, or -1 with "<path>: missing; build it with
   python tools/images.py <profile>" in err */
int profile_check(const profile_t *p, const char *image, char *err, int errlen);

/* Makes the data directory (and its parents); returns 0 */
int profile_mkdata(const profile_t *p);

/* The firmware image into a flash image file (created full of FF if missing,
   16 MB): the 256 KB of the firmware area at fw_addr are erased first.
   Returns 0, or -1 with the message in err */
int profile_flash(const profile_t *p, const char *flash, char *err, int errlen);

#endif
