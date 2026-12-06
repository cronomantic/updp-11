/* salvo.c - Salvo: two tanks shell each other over hills that the shells
 * dig away (docs/salvo.md). A program for cc11 on the text screen every board
 * has, in the ROM's sextants (sw/games/common/textgame.h): the same executable
 * on the Xyloni and the Tang Nano 9K and 20K.
 *
 * Step 1: the fields, one after another.
 */
#include <libsys.h>
#include "game.h"

#define SHOW_FRAMES 240

int main(void)
{
    unsigned frame = 0, field = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_end();                           /* the ROM's characters: the sextants */
    tg_centre(0, "SALVO - THE FIELDS", TG_COLOUR(14, 0));
    terrain_make(0x51A7u);
    for (;;) {
        unsigned n = tg_frame();
        field_draw();
        while (n--) {
            ++frame;
            if (frame % SHOW_FRAMES == 0)
                terrain_make(0x51A7u + ++field * 0x3D1u);
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(34, 0, "F", TG_COLOUR(14, 0));
            tg_number(35, 0, (unsigned long)(d < 0 ? 0 : d), 4, TG_COLOUR(14, 0));
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
            field_draw();
            tg_quiet();
            while (!kb_break)
                ;
            break;
        }
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    tg_quiet();
    tg_end();
    return 0;
}
