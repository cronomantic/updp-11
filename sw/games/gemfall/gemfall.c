/* gemfall.c - Gemfall: dig through caves for gems, under falling rocks
 * (docs/gemfall.md). A program for cc11 on the text screen every board has
 * (sw/games/common/textgame.h): the same executable on the Xyloni and the
 * Tang Nano 9K and 20K.
 *
 * Step 1: the caves, one after another, as the generator makes them.
 */
#include <libsys.h>
#include "game.h"

#define SHOW_FRAMES 240         /* each cave, 4 s */

static const unsigned char *gem_rows[4] = {
    art_chars + (CH_GEM - 0300) * 8, art_chars + (CH_GEM2 - 0300) * 8,
    art_chars + (CH_GEM3 - 0300) * 8, art_chars + (CH_GEM4 - 0300) * 8
};

static void board(int level)
{
    tg_fill(0, 0, TG_COLS, 1, ' ');
    tg_text(0, 0, "\304", TG_COLOUR(11, 0));            /* (the gem) */
    tg_number(1, 0, (unsigned long)info.need, 2, TG_COLOUR(15, 0));
    tg_text(4, 0, "/", TG_COLOUR(7, 0));
    tg_number(5, 0, (unsigned long)info.gems, 3, TG_COLOUR(15, 0));
    tg_text(12, 0, "CAVE", TG_COLOUR(7, 0));
    tg_number(17, 0, (unsigned long)level + 1, 2, TG_COLOUR(15, 0));
    tg_text(24, 0, "TIME", TG_COLOUR(7, 0));
    tg_number(29, 0, (unsigned long)info.time, 3, TG_COLOUR(15, 0));
}

int main(void)
{
    unsigned frame = 0, tick = 0;
    int level = 0;

    kb_break = 0;
    tg_clear(' ');
    tg_chars(art_chars, ART_CHARS_N);
    tg_centre(29, "GEMFALL - THE CAVES", TG_COLOUR(14, 0));
    cave_make(level);
    board(level);
    for (;;) {
        frame += tg_frame();
        if (frame % 8 == 0) {
            tg_char(CH_GEM, gem_rows[frame / 8 % 4]);
            tick++;
            cave_draw(tick);
        }
        if (frame >= SHOW_FRAMES) {
            frame = 0;
            level++;
            cave_make(level);
            board(level);
            exit_open = level & 1;
        }
#ifdef FRAMES
        if (level * SHOW_FRAMES + frame > FRAMES)
            break;
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    tg_end();
    return 0;
}
