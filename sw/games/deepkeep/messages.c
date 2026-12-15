/* messages.c - Deepkeep: the last two messages, on the bottom rows */
#include "game.h"

#define ROW_MSG 28              /* their rows */

/* The last two messages: the older on row 28 in grey, the newer on 29 */
static char lines[2][36];

static void msg_show(void)
{
    for (int k = 0; k < 2; k++) {
        tg_fill(0, ROW_MSG + k, 36, 1, ' ');
        tg_text(0, ROW_MSG + k, lines[k], TG_COLOUR(k ? 15 : 8, 0));
    }
}

void msg(const char *s)
{
    int i = 0;
    for (; i < 35 && lines[1][i]; i++)
        lines[0][i] = lines[1][i];
    lines[0][i] = 0;
    for (i = 0; i < 35 && s[i]; i++)
        lines[1][i] = s[i];
    lines[1][i] = 0;
    msg_show();
}

void msg_num(const char *a, int n, const char *b)
{
    char s[36];
    int i = 0;
    while (*a && i < 30)
        s[i++] = *a++;
    char d[6];
    int k = 0;
    do {
        d[k++] = (char)('0' + n % 10);
        n /= 10;
    } while (n && k < 5);
    while (k && i < 34)
        s[i++] = d[--k];
    while (*b && i < 35)
        s[i++] = *b++;
    s[i] = 0;
    msg(s);
}

void msg_clear(void)
{
    lines[0][0] = lines[1][0] = 0;
}
