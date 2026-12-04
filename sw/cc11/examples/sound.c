/* sound.c - Sound from C (cc11, docs/cc11.md): libsys's snd_ entries, MML
 * as the BASIC's PLAY (docs/basic.md) and single tones.
 */
#include <libsys.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
    static const char tune[] = "T150 O4 L8 C D E F G A B O5 C4";
    snd_init();
    printf("Playing a scale\n");
    snd_play(tune, strlen(tune));
    while (snd_left())                  /* the queue plays on its own */
        ;
    printf("A tone of half a second\n");
    snd_tone(440, 12, 30);
    printf("Press Enter\n");
    getchar();
    return 0;
}
