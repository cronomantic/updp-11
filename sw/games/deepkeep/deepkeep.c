/* deepkeep.c - Deepkeep: a hero goes down a keep, floor by floor, fighting
 * what lives there (docs/deepkeep.md). A program for cc11 on the text screen
 * every board has (sw/games/common/textgame.h): the same executable on the
 * Xyloni and the Tang Nano 9K and 20K.
 *
 * Step 1: the floors, one after another: first as the hero at the start
 * sees it, then the whole of it.
 */
#include <libsys.h>
#include "game.h"

#define SHOW_FRAMES 300

uint16_t thing_at(int x, int y)
{
    if (x == start_x && y == start_y)
        return CELL_HERO;
    return 0;
}

int main(void)
{
    unsigned frame = 0;
    int depth = 1;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_clear(' ');
    tg_chars(art_chars, ART_CHARS_N);
    tg_centre(0, "DEEPKEEP - THE FLOORS", TG_COLOUR(14, 0));
    floor_make(depth, 0);
    fog_update(start_x, start_y);
    for (;;) {
        unsigned n = tg_frame();
        map_draw();
        while (n--) {
            ++frame;
            if (frame % SHOW_FRAMES == SHOW_FRAMES / 2)
                fog_clear_all(1);
            else if (frame % SHOW_FRAMES == 0) {
                floor_make(++depth, 0);
                fog_update(start_x, start_y);
            }
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
#ifdef DEBUG
        {
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(0, 29, "F", TG_COLOUR(14, 0));
            tg_number(1, 29, (unsigned long)(d < 0 ? 0 : d), 4, TG_COLOUR(14, 0));
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
            map_draw();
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
