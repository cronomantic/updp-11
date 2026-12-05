/* crosstide.c - Crosstide: a hiker crosses a road and a river, lane by lane
 * (docs/crosstide.md). A program for cc11 on the text screen every board has
 * (sw/games/common/textgame.h): the same executable on the Xyloni and the
 * Tang Nano 9K and 20K.
 *
 * Step 1: the lanes, moving.
 */
#include <libsys.h>
#include "game.h"

int main(void)
{
    unsigned frame = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM;
#endif

    kb_break = 0;
    tg_clear(' ');
    tg_chars(art_chars, ART_CHARS_N);
    lanes_level(0);
    scene_draw();
    tg_centre(ROW_BOARD, "CROSSTIDE - THE LANES", TG_COLOUR(14, 0));
    for (;;) {
        for (unsigned n = tg_frame(); n--; ) {
            ++frame;
#ifdef FRAMES
            if (frame >= FRAMES)
                break;
#endif
        }
        lanes_draw(frame);
#ifdef DEBUG
        {
            int d = (int)(VGA_FRM - frm0 - frame);
            tg_text(0, 29, "F", TG_COLOUR(14, 2));
            tg_number(1, 29, (unsigned long)(d < 0 ? 0 : d), 4, TG_COLOUR(14, 2));
        }
#endif
#ifdef FRAMES
        if (frame >= FRAMES) {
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
