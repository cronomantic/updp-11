/* sfx.c - Stardrift: the sound effects (samples on the audio device's voices,
 * docs/audio.md) and the tune (MML on the square wave, libsys's snd_play).
 *
 * The samples (art.txt) go to the VRAM's strip for them, rows 960 up, one
 * after the other as WRITE puts them; each effect plays once on a voice of
 * its own (the explosions take turns on three), its volume split between
 * left and right by where it happens on the screen.
 */
#include "game.h"
#include <string.h>

#define SND_Y     960           /* the samples' strip in the VRAM */
#define SND_BASE  (SND_Y * 2048UL)

static unsigned rate[ART_SND_N];        /* each sample's RATE, 4.12 */
static unsigned next_boom;

/* The samples to the VRAM: whole rows of 2048 bytes, then the rest */
static void upload(void)
{
    unsigned words = (art_snd_off[ART_SND_N - 1] + art_snd_len[ART_SND_N - 1] + 1) / 2;
    const uint16_t *p = art_snd;
    int y = SND_Y;
    gpu_clip(0, 0, 2047, 1023);
    while (words >= 1024) {
        gpu_write(0, y++, 2048, 1, p);
        p += 1024;
        words -= 1024;
    }
    if (words)
        gpu_write(0, y, 2 * words, 1, p);
}

void sfx_init(void)
{
    upload();
    for (int i = 0; i < ART_SND_N; i++)
        rate[i] = (unsigned)((unsigned long)art_snd_rate[i] * 4096 / 48000);
    AUDIO_ON = 0;
    AUDIO_IE = 0;
    snd_init();
}

/* Sample s on voice v, at volume 0-255, from x of the screen (the pan) */
static void play(int v, int s, int volume, int x)
{
    unsigned long a = SND_BASE + art_snd_off[s];
    unsigned bit = 1u << v;
    if (x < 0)
        x = 0;
    if (x > SCR_W - 1)
        x = SCR_W - 1;
    unsigned right = (unsigned)volume * (96 + x / 2) / 256;     /* 96..255 of it */
    unsigned left = (unsigned)volume * (255 - x / 2) / 256;
    AUDIO_ON &= ~bit;
    AUDIO_VSEL = v;
    AUDIO_ADRL = (uint16_t)a;
    AUDIO_ADRH = (uint16_t)(a >> 16);
    AUDIO_LENL = art_snd_len[s];
    AUDIO_LENH = 0;
    AUDIO_RATE = rate[s];
    AUDIO_VOL = left | right << 8;
    AUDIO_CTL = AUDIO_ONE;
    AUDIO_ON |= bit;
}

void sfx(int what, int x)
{
    switch (what) {
    case SFX_LASER:
        play(0, SND_LASER, 150, x);
        break;
    case SFX_EFIRE:
        play(1, SND_EFIRE, 200, x);
        break;
    case SFX_TICK:
        play(2, SND_TICK, 200, x);
        break;
    case SFX_BOOM:
        play(3 + next_boom, SND_BOOM, 255, x);
        next_boom = (next_boom + 1) % 3;
        break;
    case SFX_BLAST:
        play(6, SND_BLAST, 255, x);
        break;
    case SFX_LEVEL:
        play(7, SND_LEVEL, 230, SCR_W / 2);
        break;
    }
}

/* The tune: two phrases in turn, queued while the queue has room for one */
static const char *const tune[] = {
    "T132 O3 L8 V2 MS E E B E > D < E B > C < E E B E A G F# D",
    "E E B E > D < E B > C < G G > D < G F# E D# < B >",
};
static unsigned phrase;
static int music;

void music_on(int on)
{
    music = on;
    if (!on)
        snd_stop();
}

void music_tick(void)
{
    if (music && snd_left() < 24) {
        const char *s = tune[phrase];
        snd_play(s, strlen(s));
        phrase ^= 1;
    }
}

void sfx_stop(void)
{
    AUDIO_ON = 0;
    music_on(0);
}
