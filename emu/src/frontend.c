/* frontend.c - The window of the emulator (SDL3), see frontend.h
 *
 *   - the VGA screen, drawn from its RAM at every vertical retrace;
 *   - the PC keyboard as a PS/2 keyboard (scan code set 2, make and break
 *     codes, the repeats as the keyboard sends them), by key position;
 *   - the sound at 48 kHz;
 *   - F11 stops the machine and opens the debugger (in the terminal);
 *   - the GPIO: the LEDs in the window title (* lit, - off), F12 is the button(s).
 */
#include <SDL3/SDL.h>
#include <stdio.h>
#include <string.h>

#include "frontend.h"
#include "periph.h"

#define BUTTON_KEY SDL_SCANCODE_F12
#define DEBUG_KEY  SDL_SCANCODE_F11

static SDL_Window *win;
static SDL_Renderer *ren;
static SDL_Texture *tex;
static SDL_AudioStream *audio;
static uint32_t pixels[640 * 480];
static unsigned last_frame = ~0u;
static char last_title[256];

static device_t *vga, *kbd, *snd, *aud;
static struct {
    device_t *d;
    uint16_t led, button;               /* bits with a LED / a button */
} gpio[4];
static int ngpio;

/* SDL scan code (USB HID usage) -> PS/2 set 2: low byte the code, 0x100 = E0 prefix */
static uint16_t set2(SDL_Scancode k)
{
    static const uint8_t LETTERS[26] = {
        0x1C, 0x32, 0x21, 0x23, 0x24, 0x2B, 0x34, 0x33, 0x43, 0x3B, 0x42, 0x4B, 0x3A,
        0x31, 0x44, 0x4D, 0x15, 0x2D, 0x1B, 0x2C, 0x3C, 0x2A, 0x1D, 0x22, 0x35, 0x1A
    };
    static const uint8_t DIGITS[10] = { 0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45 };
    static const uint8_t FKEYS[12] = { 0x05, 0x06, 0x04, 0x0C, 0x03, 0x0B, 0x83, 0x0A, 0x01, 0x09,
                                       0x78, 0x07 };
    static const uint8_t KP[10] = { 0x69, 0x72, 0x7A, 0x6B, 0x73, 0x74, 0x6C, 0x75, 0x7D, 0x70 };
    if (k >= SDL_SCANCODE_A && k <= SDL_SCANCODE_Z)
        return LETTERS[k - SDL_SCANCODE_A];
    if (k >= SDL_SCANCODE_1 && k <= SDL_SCANCODE_0)
        return DIGITS[k - SDL_SCANCODE_1];
    if (k >= SDL_SCANCODE_F1 && k <= SDL_SCANCODE_F12)
        return FKEYS[k - SDL_SCANCODE_F1];
    if (k >= SDL_SCANCODE_KP_1 && k <= SDL_SCANCODE_KP_0)
        return KP[k - SDL_SCANCODE_KP_1];
    switch (k) {
    case SDL_SCANCODE_RETURN: return 0x5A;
    case SDL_SCANCODE_ESCAPE: return 0x76;
    case SDL_SCANCODE_BACKSPACE: return 0x66;
    case SDL_SCANCODE_TAB: return 0x0D;
    case SDL_SCANCODE_SPACE: return 0x29;
    case SDL_SCANCODE_MINUS: return 0x4E;
    case SDL_SCANCODE_EQUALS: return 0x55;
    case SDL_SCANCODE_LEFTBRACKET: return 0x54;
    case SDL_SCANCODE_RIGHTBRACKET: return 0x5B;
    case SDL_SCANCODE_BACKSLASH: return 0x5D;
    case SDL_SCANCODE_NONUSHASH: return 0x5D;
    case SDL_SCANCODE_SEMICOLON: return 0x4C;
    case SDL_SCANCODE_APOSTROPHE: return 0x52;
    case SDL_SCANCODE_GRAVE: return 0x0E;
    case SDL_SCANCODE_COMMA: return 0x41;
    case SDL_SCANCODE_PERIOD: return 0x49;
    case SDL_SCANCODE_SLASH: return 0x4A;
    case SDL_SCANCODE_CAPSLOCK: return 0x58;
    case SDL_SCANCODE_SCROLLLOCK: return 0x7E;
    case SDL_SCANCODE_INSERT: return 0x170;
    case SDL_SCANCODE_HOME: return 0x16C;
    case SDL_SCANCODE_PAGEUP: return 0x17D;
    case SDL_SCANCODE_DELETE: return 0x171;
    case SDL_SCANCODE_END: return 0x169;
    case SDL_SCANCODE_PAGEDOWN: return 0x17A;
    case SDL_SCANCODE_RIGHT: return 0x174;
    case SDL_SCANCODE_LEFT: return 0x16B;
    case SDL_SCANCODE_DOWN: return 0x172;
    case SDL_SCANCODE_UP: return 0x175;
    case SDL_SCANCODE_NUMLOCKCLEAR: return 0x77;
    case SDL_SCANCODE_KP_DIVIDE: return 0x14A;
    case SDL_SCANCODE_KP_MULTIPLY: return 0x7C;
    case SDL_SCANCODE_KP_MINUS: return 0x7B;
    case SDL_SCANCODE_KP_PLUS: return 0x79;
    case SDL_SCANCODE_KP_ENTER: return 0x15A;
    case SDL_SCANCODE_KP_PERIOD: return 0x71;
    case SDL_SCANCODE_NONUSBACKSLASH: return 0x61;
    case SDL_SCANCODE_APPLICATION: return 0x12F;
    case SDL_SCANCODE_LCTRL: return 0x14;
    case SDL_SCANCODE_LSHIFT: return 0x12;
    case SDL_SCANCODE_LALT: return 0x11;
    case SDL_SCANCODE_LGUI: return 0x11F;
    case SDL_SCANCODE_RCTRL: return 0x114;
    case SDL_SCANCODE_RSHIFT: return 0x59;
    case SDL_SCANCODE_RALT: return 0x111;
    case SDL_SCANCODE_RGUI: return 0x127;
    default: return 0;
    }
}

static void key(machine_t *m, SDL_Scancode k, int down)
{
    if (k == BUTTON_KEY) {
        for (int i = 0; i < ngpio; i++) {
            gpio_t *s = gpio[i].d->st;
            uint16_t ext = down ? (s->ext | gpio[i].button) : (s->ext & ~gpio[i].button);
            gpio_set_pins(m, gpio[i].d, ext);
        }
        return;
    }
    uint16_t c = set2(k);
    if (!c || !kbd)
        return;
    if (c & 0x100)
        ps2_send(m, kbd, 0xE0);
    if (!down)
        ps2_send(m, kbd, 0xF0);
    ps2_send(m, kbd, (uint8_t)c);
}

int fe_wanted(machine_t *m)
{
    for (int i = 0; i < m->ndev; i++) {
        const char *t = m->dev[i].type;
        if (!strcmp(t, "vga") || !strcmp(t, "ps2") || !strcmp(t, "sound") || !strcmp(t, "audio"))
            return 1;
    }
    return 0;
}

int fe_init(machine_t *m, int scale)
{
    vga = kbd = snd = aud = NULL;
    ngpio = 0;
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (!strcmp(d->type, "vga") && !vga)
            vga = d;
        else if (!strcmp(d->type, "ps2") && !kbd)
            kbd = d;
        else if (!strcmp(d->type, "sound") && !snd)
            snd = d;
        else if (!strcmp(d->type, "audio") && !aud)
            aud = d;
        else if (!strcmp(d->type, "gpio") && ngpio < 4) {
            const cfg_item_t *it = NULL;
            for (int k = 0; k < m->cfg.nitems; k++)
                if (!strcmp(m->cfg.item[k].name, d->name))
                    it = &m->cfg.item[k];
            gpio[ngpio].d = d;
            gpio[ngpio].led = gpio[ngpio].button = 0;
            char a[16];
            for (int b = 0; it && !cfg_list(it, "attach", b, a, sizeof a); b++) {
                if (!strcmp(a, "led"))
                    gpio[ngpio].led |= (uint16_t)(1u << b);
                else if (!strcmp(a, "button"))
                    gpio[ngpio].button |= (uint16_t)(1u << b);
            }
            ngpio++;
        }
    }
    if (!SDL_Init(SDL_INIT_VIDEO | (snd ? SDL_INIT_AUDIO : 0))) {
        fprintf(stderr, "SDL: %s\n", SDL_GetError());
        return -1;
    }
    const cfg_item_t *soc = cfg_find(&m->cfg, "soc");
    snprintf(last_title, sizeof last_title, "uPDP-11 %s", soc ? soc->name : "");
    if (!SDL_CreateWindowAndRenderer(last_title, 640 * scale, 480 * scale, SDL_WINDOW_RESIZABLE,
                                     &win, &ren)) {
        fprintf(stderr, "SDL: %s\n", SDL_GetError());
        return -1;
    }
    tex = SDL_CreateTexture(ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, 640, 480);
    SDL_SetTextureScaleMode(tex, SDL_SCALEMODE_NEAREST);
    SDL_SetRenderLogicalPresentation(ren, 640, 480, SDL_LOGICAL_PRESENTATION_LETTERBOX);
    if (snd || aud) {
        SDL_AudioSpec spec = { SDL_AUDIO_F32, aud ? 2 : 1, 48000 };
        audio = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, NULL, NULL);
        if (audio)
            SDL_ResumeAudioStreamDevice(audio);
        else
            fprintf(stderr, "[no sound: %s]\n", SDL_GetError());
    }
    memset(pixels, 0, sizeof pixels);
    return 0;
}

int fe_poll(machine_t *m)
{
    SDL_Event e;
    while (SDL_PollEvent(&e)) {
        switch (e.type) {
        case SDL_EVENT_QUIT:
            return 1;
        case SDL_EVENT_KEY_DOWN:
            if (e.key.scancode == DEBUG_KEY)
                return 2;
            key(m, e.key.scancode, 1);
            break;
        case SDL_EVENT_KEY_UP:
            if (e.key.scancode != DEBUG_KEY)
                key(m, e.key.scancode, 0);
            break;
        default:
            break;
        }
    }
    return 0;
}

void fe_update(machine_t *m)
{
    if (aud) {                          /* the stereo mix (with the square wave) */
        static float buf[4096];
        int n;
        while ((n = audio_read(aud, buf, 2048)) > 0)
            if (audio && SDL_GetAudioStreamQueued(audio) < (int)(2 * sizeof(float) * 48000 / 5))
                SDL_PutAudioStreamData(audio, buf, 2 * n * (int)sizeof(float));
    } else if (snd) {
        static float buf[4096];
        sound_catch_up(m, snd);
        int n;
        while ((n = sound_read(snd, buf, 4096)) > 0)
            if (audio && SDL_GetAudioStreamQueued(audio) < (int)(sizeof(float) * 48000 / 5))
                SDL_PutAudioStreamData(audio, buf, n * (int)sizeof(float));
    }
    if (vga && ((vga_t *)vga->st)->shown != last_frame) {
        last_frame = ((vga_t *)vga->st)->shown;
        vga_render(vga, pixels);
        SDL_UpdateTexture(tex, NULL, pixels, 640 * 4);
        SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
        SDL_RenderClear(ren);
        SDL_RenderTexture(ren, tex, NULL, NULL);
        SDL_RenderPresent(ren);
    }
    /* LEDs in the title, in ASCII (a title with other characters came out cut
     * on Windows): a LED is lit when its bit is an output at 1 */
    char t[256];
    const cfg_item_t *soc = cfg_find(&m->cfg, "soc");
    int n = snprintf(t, sizeof t, "uPDP-11 %s", soc ? soc->name : "");
    for (int i = 0; i < ngpio; i++) {
        gpio_t *s = gpio[i].d->st;
        if (!gpio[i].led)
            continue;
        n += snprintf(t + n, sizeof t - (size_t)n, "  LED [");
        for (int b = 0; b < 16; b++)
            if (gpio[i].led & (1u << b))
                n += snprintf(t + n, sizeof t - (size_t)n, "%c",
                              (s->dir & s->out & (1u << b)) ? '*' : '-');
        n += snprintf(t + n, sizeof t - (size_t)n, "]");
    }
    if (strcmp(t, last_title)) {
        strcpy(last_title, t);
        SDL_SetWindowTitle(win, t);
    }
}

void fe_close(void)
{
    if (audio)
        SDL_DestroyAudioStream(audio);
    if (tex)
        SDL_DestroyTexture(tex);
    if (ren)
        SDL_DestroyRenderer(ren);
    if (win)
        SDL_DestroyWindow(win);
    SDL_Quit();
}
